#!/usr/bin/env python3
import importlib.util
import json
import pathlib
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch
from freeze_source import freeze
from check_evidence import check_harness, check_source, sha, main

HERE = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('bl_verifier', HERE/'bl/verify_log.py')
bl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bl)


class BLVerifierTests(unittest.TestCase):
    def setUp(self):
        self.log = ''.join(f'QEMU_TEST PASS {n}\n' for n in sorted(bl.REQUIRED)) + 'QEMU_TEST RESULT=PASS\n'

    def test_positive(self):
        self.assertEqual(len(bl.REQUIRED), 34)
        self.assertIsNone(bl.validate(self.log, 0))

    def test_missing_duplicate_unknown(self):
        for name in bl.REQUIRED:
            line = f'QEMU_TEST PASS {name}\n'
            self.assertIsNotNone(bl.validate(self.log.replace(line, ''), 0), name)
            self.assertIsNotNone(bl.validate(line + self.log, 0), name)
        self.assertIsNotNone(bl.validate('QEMU_TEST PASS unexpected\n' + self.log, 0))

    def test_fail_panic_exit(self):
        for bad in ['QEMU_TEST FAIL loader', 'QEMU_TEST RESULT=FAIL', 'Kernel panic',
                    'Oops:', 'BUG:', 'KASAN:', 'Unable to handle kernel', 'BPF: Invalid']:
            self.assertIsNotNone(bl.validate(bad+'\n'+self.log, 0))
        for code in (1, 61, 124, 137):
            self.assertIsNotNone(bl.validate(self.log, code))

    def test_final_record(self):
        final = 'QEMU_TEST RESULT=PASS\n'
        self.assertIsNotNone(bl.validate(self.log.replace(final, ''), 0))
        self.assertIsNotNone(bl.validate(self.log+final, 0))


class InputTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(dir=HERE)
        self.addCleanup(self.tmp.cleanup)
        self.root = pathlib.Path(self.tmp.name)
        self.src = self.root/'live'
        self.src.mkdir()
        (self.src/'input.c').write_text('before', encoding='utf-8')
        self.target, self.manifest = self.root/'input', self.root/'source.sha256'

    def test_frozen_not_live_and_metadata_excluded(self):
        freeze(self.src, self.target, self.manifest)
        saved = self.manifest.read_bytes()
        (self.src/'input.c').write_text('after', encoding='utf-8')
        check_source(self.manifest, self.target)
        self.assertEqual(saved, self.manifest.read_bytes())
        self.assertNotIn('source.sha256', saved.decode())
        with self.assertRaisesRegex(ValueError, 'source mismatch'):
            check_source(self.manifest, self.src)

    def test_mid_copy_mutation_rejected(self):
        def copy(src, dst):
            shutil.copytree(src, dst)
            (src/'input.c').write_text('changed', encoding='utf-8')
        with self.assertRaisesRegex(ValueError, 'changed during copy'):
            freeze(self.src, self.target, self.manifest, copy)
        self.assertFalse(self.manifest.exists())

    def test_corrupt_copy_rejected(self):
        def copy(src, dst):
            shutil.copytree(src, dst)
            (dst/'input.c').write_text('wrong', encoding='utf-8')
        with self.assertRaises(ValueError):
            freeze(self.src, self.target, self.manifest, copy)

    def test_missing_source_and_empty_manifest(self):
        with self.assertRaises(ValueError):
            freeze(self.root/'absent', self.target, self.manifest)
        self.manifest.write_text('', encoding='utf-8')
        with self.assertRaises(ValueError):
            check_source(self.manifest, self.src)

    def test_header_required_hash(self):
        fields = dict(init_source='init.c', runner='run.sh', verifier='verify_log.py', guest_header='bl_guest.h')
        harness = self.root/'harness'
        shutil.copytree(HERE/'bl', harness)
        meta = {k: {'sha256': sha(harness/v)} for k, v in fields.items()}
        check_harness(meta, harness, 'bl-v1')
        with self.assertRaises(KeyError):
            check_harness({k:v for k,v in meta.items() if k != 'guest_header'}, harness, 'bl-v1')
        (harness/'bl_guest.h').write_text('changed', encoding='utf-8')
        with self.assertRaisesRegex(ValueError, 'guest_header'):
            check_harness(meta, harness, 'bl-v1')

    def test_missing_runner_inputs(self):
        # Linux host only; stop before compilation or emulator invocation.
        if not shutil.which('bash'):
            self.skipTest('bash unavailable')
        harness = self.root/'runner'
        shutil.copytree(HERE/'bl', harness)
        image = self.root/'arch/arm64/boot/Image'
        image.parent.mkdir(parents=True)
        files = [image, self.root/'module.ko', self.root/'loader', self.root/'bootconfig',
                 harness/'init.c', harness/'bl_guest.h', harness/'verify_log.py']
        for file in files[:4]:
            file.write_text('input fixture', encoding='utf-8')
        env = {'PATH': '/usr/bin:/bin', 'KDIR': str(self.root), 'MODULE_KO': str(files[1]),
               'LOADER': str(files[2]), 'BOOTCONFIG_TOOL': str(files[3])}
        for file in files:
            original = file.read_bytes()
            file.unlink()
            try:
                result = subprocess.run(['bash', str(harness/'run.sh')], env=env, capture_output=True)
                self.assertNotEqual(result.returncode, 0, str(file))
                self.assertNotIn(b'Evidence:', result.stdout)
            finally:
                file.write_bytes(original)

    def test_full_bl_checker_and_required_gates(self):
        evidence = self.root/'qemu-133-bl'
        directory = evidence/'android12-5.10'
        directory.mkdir(parents=True)
        freeze(self.src, self.target, self.manifest)
        shutil.copyfile(self.manifest, directory/'source.sha256')
        modules = self.root/'module'
        artifact = modules/'lib/fork/susfs_guard_lkm-android12-5.10.ko'
        artifact.parent.mkdir(parents=True)
        artifact.write_bytes(b'fixture module, not executable')
        digest = sha(artifact)
        fields = dict(init_source='init.c', runner='run.sh', verifier='verify_log.py', guest_header='bl_guest.h')
        meta = {k: {'sha256': sha(HERE/'bl'/v)} for k, v in fields.items()}
        meta.update(schema='bl-v1', module={'sha256': digest}, image={'sha256': 'a'*64})
        def save_meta():
            (directory/'inputs.json').write_text(json.dumps(meta), encoding='utf-8')
        save_meta()
        rows = [dict(kmi='android12-5.10', module_sha256=digest, image_sha256='a'*64,
                     result='PASS', assertions=34)]
        (evidence/'matrix.json').write_text(json.dumps(rows), encoding='utf-8')
        log = ''.join(f'QEMU_TEST PASS {n}\n' for n in sorted(bl.REQUIRED))+'QEMU_TEST RESULT=PASS\n'
        (directory/'serial.log').write_text(log, encoding='utf-8')
        (directory/'qemu.exit').write_text('0', encoding='utf-8')
        for name in ('original515', 'invalid'):
            negative = evidence/f'negative-{name}'
            negative.mkdir()
            (negative/'serial.log').write_text('QEMU_TEST FAIL loader\nQEMU_TEST RESULT=FAIL\n', encoding='utf-8')
            (negative/'qemu.exit').write_text('0', encoding='utf-8')
        provenance = self.root/'provenance.json'
        provenance.write_text(json.dumps(dict(supported_kmis=['android12-5.10'], components=[
            dict(name='SUSFS fork build fixture', assets_sha256={
                'lib/fork/susfs_guard_lkm-android12-5.10.ko': digest})])), encoding='utf-8')
        args = ['--evidence', str(evidence), '--source-root', str(self.target),
                '--module-root', str(modules), '--provenance', str(provenance)]
        with patch('builtins.print'):
            main(args)
            # Header hashing is mandatory even when schema is selected by archive path.
            meta['guest_header']['sha256'] = '0'*64
            save_meta()
            with self.assertRaisesRegex(ValueError, 'guest_header'):
                main(args)
            meta['guest_header']['sha256'] = sha(HERE/'bl/bl_guest.h')
            save_meta()
            (directory/'serial.log').write_text(log.replace('QEMU_TEST PASS bl_enable\n', ''), encoding='utf-8')
            with self.assertRaisesRegex(ValueError, 'missing assertions'):
                main(args)
            (directory/'serial.log').write_text(log, encoding='utf-8')
            (directory/'source.sha256').write_text('', encoding='utf-8')
            with self.assertRaisesRegex(ValueError, 'empty source'):
                main(args)

    def test_legacy_archive_logs(self):
        from verify_log import validate
        archive = HERE.parents[1]/'docs/qemu-133'
        rows = json.loads((archive/'matrix.json').read_text(encoding='utf-8'))
        self.assertEqual(len(rows), 8)
        for row in rows:
            directory = archive/row['kmi']
            self.assertIsNone(validate((directory/'serial.log').read_text(encoding='utf-8'),
                                      int((directory/'qemu.exit').read_text(encoding='utf-8'))))
            meta = json.loads((directory/'inputs.json').read_text(encoding='utf-8'))
            check_harness(meta, HERE, 'legacy-v1')


if __name__ == '__main__':
    unittest.main()
