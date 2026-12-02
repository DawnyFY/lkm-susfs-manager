#!/usr/bin/env python3
"""Apply the existing empty-__versions packaging convention to an ELF64 LE module."""
import pathlib
import struct
import sys

src, dst = map(pathlib.Path, sys.argv[1:])
data = bytearray(src.read_bytes())
if data[:6] != b'\x7fELF\x02\x01':
    raise SystemExit('expected ELF64 little endian')
shoff = struct.unpack_from('<Q', data, 40)[0]
entsize, count, names_index = struct.unpack_from('<HHH', data, 58)
if entsize != 64 or names_index >= count or shoff + count * entsize > len(data):
    raise SystemExit('invalid section headers')
names_header = shoff + names_index * entsize
names_offset, names_size = struct.unpack_from('<QQ', data, names_header + 24)
names = data[names_offset:names_offset + names_size]
found = False
for i in range(count):
    header = shoff + i * entsize
    name_offset = struct.unpack_from('<I', data, header)[0]
    name = names[name_offset:].split(b'\0', 1)[0]
    if name == b'__versions':
        old = struct.unpack_from('<Q', data, header + 32)[0]
        struct.pack_into('<Q', data, header + 32, 0)
        print(f'__versions sh_size {old} -> 0 (section retained)')
        found = True
if not found:
    raise SystemExit('missing __versions section; inspect build configuration')
dst.write_bytes(data)
