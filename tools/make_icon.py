#!/usr/bin/env python3
"""Draws assets/opentabs.ico (Windows) and, on a Mac, assets/OpenTabs.icns:
a blue rounded square holding a browser window with three tabs. Standard library only; run it again after changing the design."""
import struct
import zlib
from pathlib import Path

SIZES = [16, 20, 24, 32, 40, 48, 64, 256]
SS = 4  # supersampling per axis

BLUE = (37, 99, 235)
WHITE = (255, 255, 255)


def in_rrect(x, y, x0, y0, x1, y1, r):
    if x < x0 or x > x1 or y < y0 or y > y1:
        return False
    cx = min(max(x, x0 + r), x1 - r)
    cy = min(max(y, y0 + r), y1 - r)
    return (x - cx) ** 2 + (y - cy) ** 2 <= r * r


# (shape, colour, opacity) painted in order over a transparent canvas;
# coordinates are fractions of the icon size
LAYERS = [
    ((0.04, 0.04, 0.96, 0.96, 0.22), BLUE, 1.0),       # background
    ((0.62, 0.26, 0.80, 0.37, 0.04), WHITE, 0.45),     # inactive tab
    ((0.41, 0.26, 0.59, 0.37, 0.04), WHITE, 0.65),     # inactive tab
    ((0.17, 0.26, 0.38, 0.48, 0.04), WHITE, 1.0),      # active tab
    ((0.17, 0.40, 0.83, 0.79, 0.06), WHITE, 1.0),      # window body
    ((0.25, 0.52, 0.75, 0.57, 0.025), BLUE, 0.9),      # address bar
    ((0.25, 0.63, 0.58, 0.67, 0.02), BLUE, 0.35),      # text lines
    ((0.25, 0.71, 0.66, 0.75, 0.02), BLUE, 0.35),
]


def render(n):
    rows = []
    for py in range(n):
        row = bytearray([0])  # PNG filter type: none
        for px in range(n):
            acc = [0.0, 0.0, 0.0, 0.0]  # premultiplied RGBA
            for sy in range(SS):
                for sx in range(SS):
                    x = (px + (sx + 0.5) / SS) / n
                    y = (py + (sy + 0.5) / SS) / n
                    r = g = b = a = 0.0
                    for (x0, y0, x1, y1, rad), col, op in LAYERS:
                        if in_rrect(x, y, x0, y0, x1, y1, rad):
                            r = r * (1 - op) + col[0] * op
                            g = g * (1 - op) + col[1] * op
                            b = b * (1 - op) + col[2] * op
                            a = a * (1 - op) + op
                    acc[0] += r
                    acc[1] += g
                    acc[2] += b
                    acc[3] += a
            k = SS * SS
            a = acc[3] / k
            if a > 0:
                row += bytes([round(acc[0] / k / a), round(acc[1] / k / a),
                              round(acc[2] / k / a), round(a * 255)])
            else:
                row += bytes(4)
        rows.append(bytes(row))
    return b"".join(rows)


def png(n):
    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data +
                struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))
    ihdr = struct.pack(">IIBBBBB", n, n, 8, 6, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) +
            chunk(b"IDAT", zlib.compress(render(n), 9)) + chunk(b"IEND", b""))


def mac_icns(dest):
    """macOS icon: same artwork inset to Apple's icon grid, packed with
    iconutil (render once at 1024 px, let sips downscale)."""
    import subprocess, tempfile
    global LAYERS
    inset = 0.09  # Big Sur+ icons leave ~9% transparent margin
    flat = LAYERS
    LAYERS = [((inset + x0 * (1 - 2 * inset), inset + y0 * (1 - 2 * inset),
                inset + x1 * (1 - 2 * inset), inset + y1 * (1 - 2 * inset),
                r * (1 - 2 * inset)), c, o) for (x0, y0, x1, y1, r), c, o in flat]
    global SS
    SS = 2
    with tempfile.TemporaryDirectory() as tmp:
        big = Path(tmp) / "1024.png"
        big.write_bytes(png(1024))
        iconset = Path(tmp) / "OpenTabs.iconset"
        iconset.mkdir()
        for n in (16, 32, 128, 256, 512):
            for scale, suffix in ((1, ""), (2, "@2x")):
                out = iconset / f"icon_{n}x{n}{suffix}.png"
                subprocess.run(["sips", "-z", str(n * scale), str(n * scale),
                                str(big), "--out", str(out)],
                               check=True, capture_output=True)
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(dest)],
                       check=True)
    LAYERS = flat
    print(f"wrote {dest}")


def main():
    images = [png(n) for n in SIZES]
    out = bytearray(struct.pack("<HHH", 0, 1, len(images)))
    offset = 6 + 16 * len(images)
    for n, img in zip(SIZES, images):
        out += struct.pack("<BBBBHHII", n % 256, n % 256, 0, 0, 1, 32,
                           len(img), offset)
        offset += len(img)
    for img in images:
        out += img
    dest = Path(__file__).resolve().parent.parent / "assets" / "opentabs.ico"
    dest.write_bytes(out)
    print(f"wrote {dest} ({len(out)} bytes)")
    import sys
    if sys.platform == "darwin":
        mac_icns(dest.with_name("OpenTabs.icns"))


if __name__ == "__main__":
    main()
