#!/usr/bin/env python3
"""Generate the 1024x1024 app icon (crimson gradient + white circle/moon)
using only the Python standard library, so CI needs no extra packages."""
import struct
import zlib
import os

W = H = 1024
rows = []
for y in range(H):
    row = bytearray()
    row.append(0)  # filter type: none
    for x in range(W):
        t = (x + y) / (W + H)
        r = int(120 + 110 * t)      # burgundy -> crimson
        g = int(10 + 25 * t)
        b = int(35 + 30 * (1 - t))
        # white moon circle, upper right
        dx, dy = x - 700, y - 320
        if dx * dx + dy * dy < 150 * 150:
            r, g, b = 245, 240, 235
        # dark mountain silhouette, bottom
        ridge = 760 - abs(x - 512) // 3
        if y > ridge:
            r, g, b = 25, 8, 18
        row += bytes((r, g, b))
    rows.append(bytes(row))

raw = b"".join(rows)

def chunk(tag, data):
    c = struct.pack(">I", len(data)) + tag + data
    c += struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    return c

png = b"\x89PNG\r\n\x1a\n"
png += chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress(raw, 6))
png += chunk(b"IEND", b"")

out = os.path.join(os.path.dirname(__file__), "..",
                   "WallsDaily/Assets.xcassets/AppIcon.appiconset/icon-1024.png")
out = os.path.normpath(out)
os.makedirs(os.path.dirname(out), exist_ok=True)
with open(out, "wb") as f:
    f.write(png)
print("Wrote", out, len(png), "bytes")
