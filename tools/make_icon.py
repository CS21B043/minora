#!/usr/bin/env python3
"""Draws assets/minora.ico (Windows) and, on a Mac, assets/Minora.icns
(with --msix: the Microsoft Store package images in windows/msix/Assets):
a dusk sky over hills, a rising sun and a firefly sparkle (Minora). Standard library only; run it again after changing the design."""
import math
import struct
import zlib
from pathlib import Path

SIZES = [16, 20, 24, 32, 40, 48, 64, 256]
SS = 4  # supersampling per axis
INSET = 0.0  # transparent margin (the Mac icon grid wants ~9%)

# Minora's dusk: the same colours as the app's evening sky
SKY = [(0.0, (30, 38, 80)), (0.55, (109, 79, 156)), (1.0, (242, 157, 90))]
SUN = (255, 210, 122)
HILL_BACK = (74, 76, 134)
HILL_FRONT = (44, 49, 102)
SPARK = (255, 243, 200)


def mix(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def sky(y):
    for (t0, c0), (t1, c1) in zip(SKY, SKY[1:]):
        if y <= t1:
            return mix(c0, c1, (y - t0) / (t1 - t0))
    return SKY[-1][1]


def in_rrect(x, y, x0, y0, x1, y1, r):
    if x < x0 or x > x1 or y < y0 or y > y1:
        return False
    cx = min(max(x, x0 + r), x1 - r)
    cy = min(max(y, y0 + r), y1 - r)
    return (x - cx) ** 2 + (y - cy) ** 2 <= r * r


def star(x, y, cx, cy, r):
    """a four-pointed sparkle: |dx|^p + |dy|^p <= r^p with p < 1"""
    dx, dy = abs(x - cx) / r, abs(y - cy) / r
    return dx ** 0.55 + dy ** 0.55 <= 1.0


def shade(x, y):
    """colour and coverage of the icon at (x, y), both 0..1, y down"""
    if not in_rrect(x, y, 0.04, 0.04, 0.96, 0.96, 0.21):
        return None
    c = sky(y)
    # glow around the sun, the sun, then the hills in front of it
    d = math.hypot(x - 0.70, y - 0.74)
    c = mix(c, SUN, 0.45 * math.exp(-((d / 0.26) ** 2)))
    if d <= 0.15:
        c = SUN
    if y >= 0.72 + 0.035 * math.sin(2 * math.pi * (x * 1.1 + 0.15)):
        c = HILL_BACK
    if y >= 0.82 + 0.03 * math.sin(2 * math.pi * (x * 0.9 + 0.55)):
        c = HILL_FRONT
    # the firefly: a soft glow, a sparkle, and two small friends
    g = math.hypot(x - 0.37, y - 0.38)
    c = mix(c, SPARK, 0.55 * math.exp(-((g / 0.17) ** 2)))
    if star(x, y, 0.37, 0.38, 0.22):
        c = SPARK
    for fx, fy, fr in ((0.66, 0.24, 0.035), (0.56, 0.50, 0.024)):
        e = math.hypot(x - fx, y - fy)
        c = mix(c, SPARK, 0.5 * math.exp(-((e / (fr * 2.2)) ** 2)))
        if e <= fr:
            c = SPARK
    return c


def render(n):
    rows = []
    scale = 1 - 2 * INSET
    for py in range(n):
        row = bytearray([0])  # PNG filter type: none
        for px in range(n):
            r = g = b = a = 0.0
            for sy in range(SS):
                for sx in range(SS):
                    x = ((px + (sx + 0.5) / SS) / n - INSET) / scale
                    y = ((py + (sy + 0.5) / SS) / n - INSET) / scale
                    c = shade(x, y)
                    if c:
                        r += c[0]
                        g += c[1]
                        b += c[2]
                        a += 1
            if a:
                row += bytes([round(r / a), round(g / a), round(b / a),
                              round(a / (SS * SS) * 255)])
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
    global INSET, SS
    INSET, SS = 0.09, 2  # Big Sur+ icons leave ~9% transparent margin
    with tempfile.TemporaryDirectory() as tmp:
        big = Path(tmp) / "1024.png"
        big.write_bytes(png(1024))
        iconset = Path(tmp) / "Minora.iconset"
        iconset.mkdir()
        for n in (16, 32, 128, 256, 512):
            for scale, suffix in ((1, ""), (2, "@2x")):
                out = iconset / f"icon_{n}x{n}{suffix}.png"
                subprocess.run(["sips", "-z", str(n * scale), str(n * scale),
                                str(big), "--out", str(out)],
                               check=True, capture_output=True)
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(dest)],
                       check=True)
    INSET, SS = 0.0, 4
    print(f"wrote {dest}")


def msix_assets(dest):
    """The Microsoft Store package's images (windows/msix/Assets): taskbar
    and Start icons at each size Windows asks for, the Start tiles, and the
    Store logo. Rendered once per margin at 1024 px; sips scales and pads.
    No 400% versions: Windows scales the 200% ones up on those rare screens,
    and they would double the package. With Pillow installed, every image is
    then recompressed (losslessly)."""
    import subprocess, tempfile
    global INSET, SS
    dest.mkdir(parents=True, exist_ok=True)

    def sips(src, out, w, h=None):
        h = h or w
        side = min(w, h)
        subprocess.run(["sips", "-z", str(side), str(side), str(src), "--out", str(out)],
                       check=True, capture_output=True)
        if (w, h) != (side, side):  # a wide tile: the icon in the middle
            subprocess.run(["sips", "-p", str(h), str(w), str(out)],
                           check=True, capture_output=True)

    with tempfile.TemporaryDirectory() as tmp:
        icon, tile = Path(tmp) / "icon.png", Path(tmp) / "tile.png"
        INSET, SS = 0.04, 2   # icons: almost edge to edge
        icon.write_bytes(png(1024))
        INSET = 0.2           # tiles: the icon with room around it
        tile.write_bytes(png(1024))
        INSET, SS = 0.0, 4
        for s in (100, 200):
            sips(icon, dest / f"Square44x44Logo.scale-{s}.png", 44 * s // 100)
            sips(tile, dest / f"Square150x150Logo.scale-{s}.png", 150 * s // 100)
            sips(tile, dest / f"Wide310x150Logo.scale-{s}.png", 310 * s // 100, 150 * s // 100)
            sips(icon, dest / f"StoreLogo.scale-{s}.png", 50 * s // 100)
        for n in (16, 24, 32, 48, 256):
            sips(icon, dest / f"Square44x44Logo.targetsize-{n}.png", n)
            sips(icon, dest / f"Square44x44Logo.targetsize-{n}_altform-unplated.png", n)
    try:
        from PIL import Image
        for f in sorted(dest.glob("*.png")):
            Image.open(f).save(f, optimize=True)
    except ImportError:
        print("(Pillow not installed: images left as sips wrote them)")
    print(f"wrote {dest}")


def main():
    import sys
    if "--msix" in sys.argv:
        msix_assets(Path(__file__).resolve().parent.parent / "windows" / "msix" / "Assets")
        return
    images = [png(n) for n in SIZES]
    out = bytearray(struct.pack("<HHH", 0, 1, len(images)))
    offset = 6 + 16 * len(images)
    for n, img in zip(SIZES, images):
        out += struct.pack("<BBBBHHII", n % 256, n % 256, 0, 0, 1, 32,
                           len(img), offset)
        offset += len(img)
    for img in images:
        out += img
    dest = Path(__file__).resolve().parent.parent / "assets" / "minora.ico"
    dest.write_bytes(out)
    print(f"wrote {dest} ({len(out)} bytes)")
    import sys
    if sys.platform == "darwin":
        mac_icns(dest.with_name("Minora.icns"))


if __name__ == "__main__":
    main()
