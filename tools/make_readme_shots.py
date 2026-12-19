#!/usr/bin/env python3
"""Frames pictures of the real app for the README (needs Pillow).

  make_readme_shots.py MAC_SHOTS_DIR WINDOWS_CAPTURE.png

MAC_SHOTS_DIR holds Mac `Minora --shot` pictures (2x): home-8.png,
home-14.png, home-19.png, home-23.png and edit.png (made with the
first-run moments, so no one's own websites show). WINDOWS_CAPTURE.png is
screenshot-1-start.png from the Windows smoke test on GitHub: a real
Windows screen with Minora's window on it.

Writes assets/readme/mac.png, mac-edit.png, skies.png and windows.png.
"""
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

OUT = Path(__file__).resolve().parent.parent / "assets" / "readme"


def rounded(im, r):
    mask = Image.new("L", im.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, im.width - 1, im.height - 1), r, fill=255)
    out = im.convert("RGBA")
    out.putalpha(ImageChops.multiply(out.getchannel("A"), mask))
    return out


def with_shadow(win, pad, blur, dy, alpha):
    """win (RGBA) on a transparent canvas with a soft shadow below it."""
    w, h = win.width + 2 * pad, win.height + 2 * pad
    shadow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    a = win.getchannel("A").point(lambda v: v * alpha // 255)
    blk = Image.new("RGBA", win.size, (11, 8, 32, 255))
    blk.putalpha(a)
    shadow.paste(blk, (pad, pad + dy), blk)
    shadow = shadow.filter(ImageFilter.GaussianBlur(blur))
    shadow.alpha_composite(win, (pad, pad))
    return shadow


def mac_window(shot):
    """A Mac --shot as the window looks: rounded corners, traffic lights
    over the sky (its title bar is see-through), a thin edge."""
    im = Image.open(shot).convert("RGBA")
    d = ImageDraw.Draw(im)
    for i, c in enumerate(((255, 95, 87), (254, 188, 46), (40, 200, 64))):
        cx, cy, r = 40 + i * 40, 36, 12
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=c)
        d.ellipse((cx - r, cy - r, cx + r, cy + r), outline=(0, 0, 0, 40), width=1)
    win = rounded(im, 24)
    edge = Image.new("RGBA", win.size, (0, 0, 0, 0))
    ImageDraw.Draw(edge).rounded_rectangle((0, 0, win.width - 1, win.height - 1), 24,
                                           outline=(0, 0, 0, 60), width=2)
    win.alpha_composite(edge)
    return with_shadow(win, 90, 36, 30, 120)


def skies(d):
    """The header at four times of day, two by two."""
    tiles = []
    for h in (8, 14, 19, 23):
        im = Image.open(d / f"home-{h}.png").convert("RGBA").crop((0, 0, 1280, 320))
        tiles.append(rounded(im.resize((960, 240), Image.LANCZOS), 22))
    gap = 24
    out = Image.new("RGBA", (2 * 960 + gap, 2 * 240 + gap), (0, 0, 0, 0))
    for i, t in enumerate(tiles):
        out.alpha_composite(t, ((i % 2) * (960 + gap), (i // 2) * (240 + gap)))
    return out


def windows_window(capture):
    """Cut Minora's window out of the Windows screen capture: find the
    sky-coloured title bar (#1E2650), take everything inside the window's
    1-pixel frame, and draw a clean frame of our own."""
    im = Image.open(capture).convert("RGB")
    px = im.load()
    top = left = None
    for y in range(im.height):
        row = [x for x in range(0, im.width) if px[x, y] == (30, 38, 80)]
        if len(row) > 400:
            top, left = y, row[0]
            break
    if top is None:
        sys.exit("no Minora window found in " + str(capture))
    right = left
    while px[right, top + 200] != (54, 54, 54):
        right += 1
    bottom = top
    while px[left + 300, bottom] != (54, 54, 54):
        bottom += 1
    win = rounded(im.crop((left, top, right, bottom)), 8)
    edge = Image.new("RGBA", win.size, (0, 0, 0, 0))
    ImageDraw.Draw(edge).rounded_rectangle((0, 0, win.width - 1, win.height - 1), 8,
                                           outline=(0, 0, 0, 70), width=1)
    win.alpha_composite(edge)
    return with_shadow(win, 50, 22, 16, 110)


if __name__ == "__main__":
    mac_dir, win_capture = Path(sys.argv[1]), Path(sys.argv[2])
    OUT.mkdir(parents=True, exist_ok=True)
    mac_window(mac_dir / "home-8.png").save(OUT / "mac.png", optimize=True)
    mac_window(mac_dir / "edit.png").save(OUT / "mac-edit.png", optimize=True)
    skies(mac_dir).save(OUT / "skies.png", optimize=True)
    windows_window(win_capture).save(OUT / "windows.png", optimize=True)
    print("wrote", OUT)
