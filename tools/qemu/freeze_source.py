#!/usr/bin/env python3
"""Bounded pre/copy/post checks; fail closed, not an atomic filesystem snapshot."""
import hashlib
import pathlib
import shutil
import sys


def inventory(root):
    result = {}
    for path in sorted(root.rglob('*')):
        if path.is_symlink():
            raise ValueError(f'symlink input not supported: {path}')
        if path.is_dir():
            continue
        if not path.is_file():
            raise ValueError(f'non-regular input: {path}')
        before = path.stat()
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        after = path.stat()
        stamp = lambda s: (s.st_size, s.st_mtime_ns, s.st_ctime_ns, s.st_ino, s.st_mode)
        if stamp(before) != stamp(after):
            raise ValueError(f'input changed while hashing: {path}')
        name = path.relative_to(root).as_posix()
        if '\n' in name or '\r' in name or '\\' in name:
            raise ValueError(f'unrepresentable manifest path: {name!r}')
        result[name] = (digest, stamp(after))
    if not result:
        raise ValueError('empty source tree')
    return result


def freeze(source, target, manifest, copy=shutil.copytree):
    source, target, manifest = map(lambda p: pathlib.Path(p).resolve(), (source, target, manifest))
    if source == target or source in target.parents or target in source.parents:
        raise ValueError('source and frozen input must be disjoint')
    if target == manifest or target in manifest.parents or source in manifest.parents:
        raise ValueError('manifest must be outside source and frozen input')
    before = inventory(source)
    copy(source, target)
    frozen = inventory(target)
    after = inventory(source)
    hashes = lambda rows: {k: v[0] for k, v in rows.items()}
    if before != after or hashes(before) != hashes(frozen):
        raise ValueError('source changed during copy or copied bytes differ; discard this build')
    manifest.write_text(''.join(f'{digest}  ./{name}\n' for name, (digest, _) in frozen.items()), encoding='utf-8')


if __name__ == '__main__':
    freeze(*sys.argv[1:])
