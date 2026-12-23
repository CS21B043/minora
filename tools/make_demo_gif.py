#!/usr/bin/env python3
"""The README's demo animation, assets/readme/demo.gif (needs Pillow).

  make_demo_gif.py SHOTS_DIR

SHOTS_DIR holds Mac `Minora --shot` pictures (2x, 1280 x 1040), made with
the first-run moments so no one's own websites show:
  home-8.png, home-14.png, home-18.png, home-22.png (MINORA_HOUR=8 ...)
  edit-8.png   (--shot F edit,  MINORA_HOUR=8)
  toast-8.png  (--shot F toast, MINORA_HOUR=8)

Every frame is the real app; only the pointer and the click ring are drawn
on top. The story: open the Morning moment (its websites and "Open it for
me"), go back, tap play, the websites open, then the sky runs through
afternoon, evening and night, and the loop starts again in the morning.
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw

OUT = Path(__file__).resolve().parent.parent / "assets" / "readme" / "demo.gif"
W = 720                      # output width; frames are 1280 wide
SCALE = W / 1280
RADIUS = 24                  # window corners, in output pixels

# where things are in the 2x frames
PENCIL = (366, 582)          # Morning's edit button
BACK = (82, 382)             # back arrow on the edit screen
PLAY = (350, 766)            # Morning's play button
START = (760, 980)           # the pointer comes in from the bottom bar

ARROW = [(0, 0), (0, 36), (9, 28), (15, 42), (22, 39), (16, 26), (27, 26)]


def load(d, name):
    return Image.open(d / f"{name}.png").convert("RGB")


def pointer(im, at, ring=0.0):
    """Draws the pointer (and a click ring growing with ring 0..1) at `at`."""
    im = im.copy()
    d = ImageDraw.Draw(im, "RGBA")
    x, y = at
    if ring > 0:
        r = 18 + 34 * ring
        a = int(150 * (1 - ring))
        d.ellipse((x - r, y - r, x + r, y + r), outline=(232, 89, 12, a), width=6)
        d.ellipse((x - 18, y - 18, x + 18, y + 18), fill=(232, 89, 12, a // 2))
    s = 1.35
    pts = [(x + px * s, y + py * s) for px, py in ARROW]
    d.polygon([(px + 2, py + 3) for px, py in pts], fill=(0, 0, 0, 60))
    d.polygon(pts, fill=(255, 255, 255), outline=(20, 20, 30), width=3)
    return im


def ease(t):
    return t * t * (3 - 2 * t)


def move(im, a, b, n=9):
    return [pointer(im, (a[0] + (b[0] - a[0]) * ease(i / n), a[1] + (b[1] - a[1]) * ease(i / n)))
            for i in range(1, n + 1)]


def main(d):
    home = {h: load(d, f"home-{h}") for h in (8, 14, 18, 22)}
    edit, toast = load(d, "edit-8"), load(d, "toast-8")
    frames = []  # (image, ms)

    def add(ims, ms):
        frames.extend((im, ms) for im in ims)

    add([pointer(home[8], START)], 900)
    add(move(home[8], START, PENCIL), 35)
    add([pointer(home[8], PENCIL, r) for r in (0.3, 0.6, 0.9)], 45)
    add([pointer(edit, PENCIL)], 1900)
    add(move(edit, PENCIL, BACK), 35)
    add([pointer(edit, BACK, r) for r in (0.3, 0.6, 0.9)], 45)
    add([pointer(home[8], BACK)], 350)
    add(move(home[8], BACK, PLAY), 35)
    add([pointer(home[8], PLAY, r) for r in (0.3, 0.6, 0.9)], 45)
    add([pointer(toast, PLAY)], 1700)
    add([toast], 300)                          # pointer leaves
    for h in (14, 18, 22):                     # the sky follows the day
        frames.append((home[h], 850))

    # one palette for every frame, so colours don't flicker between frames
    size = (W, round(1040 * SCALE))
    small = [(im.resize(size, Image.LANCZOS), ms) for im, ms in frames]
    sheet = Image.new("RGB", (size[0], size[1] * 6))
    for i, key in enumerate((home[8], home[14], home[18], home[22], edit, toast)):
        sheet.paste(key.resize(size, Image.LANCZOS), (0, size[1] * i))
    pal = sheet.quantize(255, method=Image.Quantize.MEDIANCUT)

    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size[0] - 1, size[1] - 1), RADIUS, fill=255)
    out = []
    for im, _ in small:
        q = im.quantize(palette=pal, dither=Image.Dither.NONE)
        q.paste(255, mask=Image.eval(mask, lambda v: 255 - v))  # corners: transparent
        out.append(q)
    out[0].save(OUT, save_all=True, append_images=out[1:], duration=[ms for _, ms in small],
                loop=0, transparency=255, disposal=1, optimize=False)
    print(f"wrote {OUT}: {len(out)} frames, {OUT.stat().st_size // 1024} KB, "
          f"{sum(ms for _, ms in small) / 1000:.1f} s")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
