#!/usr/bin/env python3
"""Verify legacy or BL evidence against explicitly selected source/harness snapshots."""
import argparse
import hashlib
import importlib.util
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
HERE = pathlib.Path(__file__).resolve().parent


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def require(ok, message):
    if not ok:
        raise ValueError(message)


def text(path):
    return path.read_text(encoding='utf-8')


def check_source(manifest, source, legacy=False):
    seen = set()
    for line in text(manifest).splitlines():
        digest, name = line.split('  ', 1)
        path = pathlib.PurePosixPath(name)
        require(re.fullmatch('[0-9a-f]{64}', digest) and not path.is_absolute() and
                '..' not in path.parts and name not in seen, f'invalid source manifest: {name}')
        seen.add(name)
        actual = source / path
        require(actual.is_file() and sha(actual) == digest,
                f'source mismatch: {actual}; select the matching frozen snapshot with --source-root')
    require(bool(seen), 'empty source manifest')
    expected = {pathlib.PurePosixPath(n).as_posix() for n in seen}
    actual = {p.relative_to(source).as_posix() for p in source.rglob('*')
              if p.is_file() and (not legacy or p.suffix not in ('.o', '.ko'))}
    require(expected == actual, 'source file-set mismatch (added/missing inputs)')


def check_harness(meta, harness, schema):
    fields = [('init_source', 'init.c'), ('runner', 'run.sh'), ('verifier', 'verify_log.py')]
    if schema == 'bl-v1':
        fields.append(('guest_header', 'bl_guest.h'))
    for key, filename in fields:
        require(sha(harness / filename) == meta[key]['sha256'], f'harness mismatch: {key}')


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--evidence', type=pathlib.Path, default=ROOT/'docs/qemu-133')
    p.add_argument('--schema', choices=['legacy-v1', 'bl-v1'])
    p.add_argument('--source-root', type=pathlib.Path, default=ROOT/'source/upstream-lkm/kernel')
    p.add_argument('--harness-dir', type=pathlib.Path)
    p.add_argument('--module-root', type=pathlib.Path, default=ROOT/'module')
    p.add_argument('--provenance', type=pathlib.Path, default=ROOT/'provenance.json')
    a = p.parse_args(argv)
    schema = a.schema or ('bl-v1' if a.evidence.name == 'qemu-133-bl' else 'legacy-v1')
    harness = a.harness_dir or (HERE/'bl' if schema == 'bl-v1' else HERE)
    # The verifier implementation is trusted local code, never executable archive input.
    verifier = HERE/'bl/verify_log.py' if schema == 'bl-v1' else HERE/'verify_log.py'
    spec = importlib.util.spec_from_file_location('evidence_verifier', verifier)
    v = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(v)
    provenance = json.loads(text(a.provenance))
    rows = json.loads(text(a.evidence/'matrix.json'))
    fork = next(c for c in provenance['components'] if c['name'].startswith('SUSFS fork build'))
    require(len(rows) == len(provenance['supported_kmis']) and
            {r['kmi'] for r in rows} == set(provenance['supported_kmis']), 'KMI matrix mismatch')
    for row in rows:
        kmi = row['kmi']
        require(re.fullmatch(r'android[0-9]+-[0-9]+\.[0-9]+', kmi), 'invalid KMI')
        directory = a.evidence/kmi
        meta = json.loads(text(directory/'inputs.json'))
        if schema == 'bl-v1':
            require(meta.get('schema') == schema, 'missing/wrong BL schema')
        name = f'lib/fork/susfs_guard_lkm-{kmi}.ko'
        require(sha(a.module_root/name) == row['module_sha256'] == meta['module']['sha256'] ==
                fork['assets_sha256'][name], f'{kmi}: module/provenance mismatch')
        require(row['result'] == 'PASS' and row['assertions'] == len(v.REQUIRED), f'{kmi}: verdict/count mismatch')
        require(row['image_sha256'] == meta['image']['sha256'], f'{kmi}: image mismatch')
        check_source(directory/'source.sha256', a.source_root, schema == 'legacy-v1')
        check_harness(meta, harness, schema)
        error = v.validate(text(directory/'serial.log'), int(text(directory/'qemu.exit')))
        require(error is None, f'{kmi}: {error}')
        print(f'PASS {kmi}: artifact, provenance, source, harness, full log ({schema})')
    for name in ('original515', 'invalid'):
        directory = a.evidence/f'negative-{name}'
        log = text(directory/'serial.log')
        require(v.validate(log, int(text(directory/'qemu.exit'))) is not None and
                'QEMU_TEST FAIL loader' in log and 'QEMU_TEST RESULT=FAIL' in log,
                f'negative control not rejected: {name}')
        print(f'PASS negative control: {name} rejected')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, KeyError, OSError, StopIteration) as error:
        print(f'FAIL: {error}', file=sys.stderr)
        sys.exit(1)
