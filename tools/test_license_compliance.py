#!/usr/bin/env python3
"""Synthetic ZIP regressions only; never builds or modifies release artifacts."""
from __future__ import annotations

import contextlib
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import warnings
import zipfile

import check_license_compliance as gate


DATA = b"non-executable synthetic audit fixture"
ELF = b"\x7fELF" + b"synthetic native binary"
DIGEST = gate.sha(DATA)
BASE = {
    "LICENSE": "GNU GENERAL PUBLIC LICENSE Version 3",
    "LICENSE-GPL-2.0": "Version 2",
    "LICENSE-AGPL-3.0": "synthetic fixture",
    "NOTICE": "GPL-3.0-only layered",
    "module.prop": "author=inforcqb sidex15",
}


class ComplianceTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name) / "fixture.zip"

    def archive(self, assets=None, members=None, components=None, raw=None, prov=None):
        if prov is None:
            prov = {"license": "GPL-2.0", "assets_sha256": {"a.ko": DIGEST} if assets is None else assets}
            if components is not None:
                prov["components"] = components
        if members is None:
            members = [("lib/a.ko", DATA)]
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", UserWarning)
            with zipfile.ZipFile(self.path, "w") as z:
                for name, content in BASE.items():
                    z.writestr(name, content)
                z.writestr("provenance.json", json.dumps(prov) if raw is None else raw)
                for name, content in members:
                    if isinstance(name, str) and "\\" in name:
                        # Windows ZipInfo normalizes backslashes on construction.
                        # Preserve the hostile archive spelling for this fixture.
                        info = zipfile.ZipInfo(name)
                        info.filename = name
                        name = info
                    z.writestr(name, content)
        return self.path

    def gaps(self, **kwargs):
        result = gate.check(self.archive(**kwargs))
        self.assertIsInstance(result, list)
        self.assertTrue(all(isinstance(x, str) for x in result))
        return result

    def test_original_controls_and_negatives(self):
        self.assertEqual([], self.gaps(assets={"lib/fork/a.ko": DIGEST}, members=[("lib/fork/a.ko", DATA)]))
        self.assertTrue(self.gaps(assets={}, members=[("lib/fork/rogue.ko", DATA)]))
        gaps = self.gaps(assets={"lib/fork/a.ko": DIGEST}, members=[("other/lib/fork/a.ko", DATA)])
        self.assertTrue(any("不在包内" in x for x in gaps))
        self.assertTrue(any("未登记" in x for x in gaps))
        self.assertTrue(self.gaps(assets={"lib/fork/a.ko": "0" * 64}, members=[("lib/fork/a.ko", DATA)]))

    def test_legacy_and_current_layouts(self):
        fork = b"different fork bytes"
        for official, loader in [("a.ko", "susfs_insmod"), ("lib/a.ko", "bin/susfs_insmod")]:
            with self.subTest(official=official):
                assets = {official: DIGEST, loader: DIGEST, "lib/fork/a.ko": gate.sha(fork)}
                components = [
                    {"files": ["lib/*.ko", "bin/susfs_insmod"], "license": "GPL-2.0", "source_offer": "fixture"},
                    {"files": ["lib/fork/a.ko"], "assets_sha256": {"lib/fork/a.ko": gate.sha(fork).lower()}},
                    {"files": ["bin/ksu_susfs_good"], "sha256": DIGEST.lower()},
                    {"files": ["lib/pid_guard/<kmi>/generic_pid_guard.ko"]},
                ]
                members = [("lib/a.ko", DATA), ("lib/fork/a.ko", fork), ("bin/susfs_insmod", DATA), ("bin/ksu_susfs_good", DATA), ("service.sh", b"#!/bin/sh\necho ok")]
                self.assertEqual([], self.gaps(assets=assets, components=components, members=members))

    def test_component_asset_map_can_register_pid_guard(self):
        self.assertEqual([], self.gaps(components=[{"assets_sha256": {"lib/pid_guard/6.6/generic_pid_guard.ko": DIGEST}}], members=[("lib/a.ko", DATA), ("lib/pid_guard/6.6/generic_pid_guard.ko", DATA)]))

    def test_missing_and_wrong_digest(self):
        self.assertTrue(self.gaps(members=[]))
        self.assertTrue(self.gaps(assets={"a.ko": "0" * 64}))
        self.assertTrue(self.gaps(assets={"a.ko": DIGEST}, members=[("lib/fork/a.ko", DATA)]))
        self.assertTrue(self.gaps(assets={"a.ko": DIGEST}, members=[("a.ko", DATA)]))

    def test_unknown_native_binaries_without_execute_mode(self):
        for name in ["bin/rogue", "assets/rogue", "rogue.sh", "lib/rogue.ko"]:
            with self.subTest(name=name):
                self.assertTrue(self.gaps(members=[("lib/a.ko", DATA), (name, ELF)]))
        self.assertEqual([], self.gaps(assets={"a.ko": DIGEST, "bin/native": gate.sha(ELF)}, members=[("lib/a.ko", DATA), ("bin/native", ELF)]))

    def test_scripts_are_not_native_binaries(self):
        script = zipfile.ZipInfo("bin/helper")
        script.external_attr = 0o100755 << 16
        self.assertEqual([], self.gaps(members=[("lib/a.ko", DATA), (script, b"#!/bin/sh\necho hello")]))

    def test_known_non_elf_tools_require_registration_even_empty(self):
        for name in ["bin/susfs_insmod", "bin/ksu_susfs_good"]:
            for data in [DATA, b""]:
                with self.subTest(name=name, data=data):
                    self.assertTrue(self.gaps(members=[("lib/a.ko", DATA), (name, data)]))

    def test_duplicate_zip_members(self):
        for name, data in [("lib/a.ko", DATA), ("lib/a.ko", b"different"), ("provenance.json", "{}"), ("LICENSE", BASE["LICENSE"])]:
            with self.subTest(name=name, data=data):
                self.assertTrue(any("重复 ZIP" in g for g in self.gaps(members=[("lib/a.ko", DATA), (name, data)])))

    def test_noncanonical_and_misplaced_members(self):
        for name in ["../lib/a.ko", "/lib/a.ko", "lib//a.ko", "lib/./a.ko", "lib/fork/../a.ko", "lib\\a.ko", "C:/lib/a.ko", "other/lib/a.ko"]:
            with self.subTest(name=name):
                self.assertTrue(self.gaps(members=[(name, DATA)]))
                self.assertTrue(self.gaps(assets={name: DIGEST}, members=[(name, DATA)]))

    def test_directory_and_symlink_collisions(self):
        self.assertEqual([], self.gaps(members=[("lib/", b""), ("lib/a.ko", DATA)]))
        self.assertTrue(self.gaps(members=[("lib", DATA), ("lib/a.ko", DATA)]))
        self.assertTrue(self.gaps(members=[("lib/a.ko/", DATA)]))
        link = zipfile.ZipInfo("lib/a.ko")
        link.create_system = 3
        link.external_attr = 0o120777 << 16
        self.assertTrue(self.gaps(members=[(link, DATA)]))

    def test_malformed_json_and_shapes(self):
        for raw in ["{", "", "[]", "null", "1", '"text"', b"\xff", '{"license":"GPL", "assets_sha256":NaN}']:
            with self.subTest(raw=raw):
                self.assertTrue(self.gaps(raw=raw))
        for field, values in {"assets_sha256": [None, [], "", 1, {}], "components": [None, {}, "", 1, [None], [1], [{"assets_sha256": []}], [{"files": None}], [{"files": [1]}]]}.items():
            for value in values:
                with self.subTest(field=field, value=value):
                    prov = {"license": "GPL", "assets_sha256": {"a.ko": DIGEST}}
                    prov[field] = value
                    self.assertTrue(self.gaps(prov=prov))

    def test_missing_manifest_and_asset_map(self):
        self.assertTrue(self.gaps(prov={"license": "GPL"}))
        self.assertTrue(self.gaps(prov={"license": "GPL", "assets_sha256": {}}))
        with zipfile.ZipFile(self.path, "w") as z:
            for name, data in BASE.items():
                z.writestr(name, data)
        self.assertTrue(gate.check(self.path))

    def test_bad_digest_values(self):
        for value in [None, 7, [], {}, "x" * 64, "a" * 63, DIGEST + " "]:
            with self.subTest(value=value):
                self.assertTrue(self.gaps(assets={"a.ko": value}))
                self.assertTrue(self.gaps(components=[{"assets_sha256": {"a.ko": value}}]))

    def test_duplicate_json_and_alias_declarations(self):
        for raw in [
            '{"license":"GPL", "assets_sha256":{"a.ko":"%s","a.ko":"%s"}}' % (DIGEST, DIGEST),
            '{"license":"GPL", "assets_sha256":{},"assets_sha256":{"a.ko":"%s"}}' % DIGEST,
        ]:
            self.assertTrue(any("重复 JSON" in g for g in self.gaps(raw=raw)))
        self.assertTrue(self.gaps(assets={"a.ko": DIGEST, "lib/a.ko": DIGEST}))
        self.assertTrue(self.gaps(components=[{"assets_sha256": {"a.ko": DIGEST, "lib/a.ko": DIGEST}}]))

    def test_component_conflicts_cannot_override_hash_checks(self):
        self.assertEqual([], self.gaps(components=[{"assets_sha256": {"lib/a.ko": DIGEST.lower()}}]))
        self.assertTrue(self.gaps(components=[{"assets_sha256": {"lib/a.ko": "0" * 64}}]))
        self.assertTrue(self.gaps(assets={"a.ko": "0" * 64}, components=[{"assets_sha256": {"lib/a.ko": DIGEST}}]))
        self.assertTrue(self.gaps(assets={}, components=[{"assets_sha256": {"lib/a.ko": DIGEST}}]))
        self.assertTrue(self.gaps(components=[{"assets_sha256": {"lib/missing.ko": DIGEST}}]))

    def test_scalar_component_hash_binding(self):
        members = [("lib/a.ko", DATA), ("bin/ksu_susfs_good", DATA)]
        for component in [
            {"note": DIGEST},
            {"sha256": DIGEST},
            {"files": [], "sha256": DIGEST},
            {"files": ["bin/*"], "sha256": DIGEST},
            {"files": ["ksu_susfs_good"], "sha256": DIGEST},
            {"files": ["bin/ksu_susfs_good", "lib/a.ko"], "sha256": DIGEST},
            {"files": ["other/bin/ksu_susfs_good"], "sha256": DIGEST},
            {"files": ["bin/ksu_susfs_good"], "sha256": "0" * 64},
            {"files": ["bin/ksu_susfs_good"], "sha256": None},
            {"files": "bin/ksu_susfs_good", "sha256": DIGEST},
        ]:
            with self.subTest(component=component):
                self.assertTrue(self.gaps(members=members, components=[component]))
        self.assertTrue(self.gaps(components=[{"files": ["bin/ksu_susfs_good"], "sha256": DIGEST}]))

    def test_explicit_component_files_are_expected_assets(self):
        self.assertTrue(self.gaps(components=[{"files": ["bin/ksu_susfs_good"]}]))
        self.assertTrue(self.gaps(components=[{"files": ["lib/a.ko", "lib/a.ko"]}]))
        self.assertTrue(self.gaps(components=[{"files": ["../lib/a.ko"]}]))
        self.assertEqual([], self.gaps(components=[{"files": ["lib/a.ko"]}]))

    def test_empty_package_registry_and_invalid_zip(self):
        self.assertEqual([], self.gaps(assets={}, members=[]))
        self.path.write_bytes(b"not a zip")
        self.assertTrue(gate.check(self.path))
        self.assertTrue(gate.check(self.path.with_name("missing.zip")))

    def test_cli_exit_status_and_messages(self):
        checker = str(Path(gate.__file__).resolve())
        for bad in [False, True]:
            path = self.archive(assets={} if bad else {"a.ko": DIGEST})
            run = subprocess.run([sys.executable, "-X", "utf8", "-B", checker, str(path)], capture_output=True, text=True, encoding="utf-8")
            self.assertEqual(int(bad), run.returncode, run.stderr)
            self.assertIn("GAP:" if bad else "RESULT: OK", run.stdout)
            self.assertEqual("", run.stderr)

    def test_default_cli_selects_latest_numerically(self):
        self.assertGreater(gate._version_key(Path("susfs_allinone-1.10.zip")), gate._version_key(Path("susfs_allinone-1.9.zip")))
        with contextlib.redirect_stdout(io.StringIO()) as output:
            from unittest.mock import patch
            with patch.object(sys, "argv", ["check", str(self.archive())]):
                self.assertEqual(0, gate.main())
        self.assertIn("RESULT: OK", output.getvalue())


if __name__ == "__main__":
    unittest.main(verbosity=2)
