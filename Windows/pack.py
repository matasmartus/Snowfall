"""Packs the shared artwork and icon for the Windows program: pack.py art.raw iconset-dir out-dir"""
import struct, sys, os
raw, icons, out = sys.argv[1:4]
px = memoryview(open(raw, 'rb').read()).cast('I'); n = len(px); buf = bytearray(); i = 0; lit = []
def flush():
    global lit
    if lit: buf.extend(struct.pack('<H', len(lit))); buf.extend(struct.pack(f'<{len(lit)}I', *lit)); lit = []
while i < n:
    j = i + 1; v = px[i]
    while j < n and px[j] == v and j - i < 0x7fff: j += 1
    if j - i >= 3: flush(); buf.extend(struct.pack('<HI', 0x8000 | (j - i), v)); i = j
    else:
        lit.append(v); i += 1
        if len(lit) == 0x7fff: flush()
flush(); open(os.path.join(out, 'art.bin'), 'wb').write(buf)
files = [(16, 'icon_16x16'), (32, 'icon_32x32'), (64, 'icon_32x32@2x'), (128, 'icon_128x128'), (256, 'icon_256x256')]
data = [(s, open(f'{icons}/{f}.png', 'rb').read()) for s, f in files]; off = 6 + 16 * len(data); head = struct.pack('<3H', 0, 1, len(data))
for s, d in data: head += struct.pack('<4B2H2I', s % 256, s % 256, 0, 0, 1, 32, len(d), off); off += len(d)
open(os.path.join(out, 'app.ico'), 'wb').write(head + b''.join(d for _, d in data))
