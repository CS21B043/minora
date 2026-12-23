#!/usr/bin/env python3
"""Microsoft Store screenshots (needs Pillow).

  make_store_shots.py SHOTS_DIR

SHOTS_DIR holds the Windows smoke test's 2x pictures (MINORA_SCALE=2):
screenshot-store-home-8.png, -home-19.png, -edit.png and -toast.png.
Each becomes docs/store/screenshot-N.png, 2560 x 1440: the window, with a
Windows 11 title bar in the sky's colour (as Minora sets it), on a plain
background. The Store asks for no added logos or marketing text, so there
is none. Also writes docs/store/app-tile-300.png from the app icon.
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs" / "store"
W, H = 2560, 1440
BAR = 64  # Windows 11 title bar, 32 px at 1x

# the top colour of each sky (Minora paints the title bar with it)
SKY_TOP = {"home-8": (30, 38, 80), "home-19": (36, 27, 77),
           "edit": (30, 38, 80), "toast": (47, 111, 214)}
SHOTS = ["home-8", "edit", "toast", "home-19"]


def font(size):
    for f in ("/System/Library/Fonts/SFNS.ttf", "/System/Library/Fonts/HelveticaNeue.ttc",
              "C:/Windows/Fonts/segoeui.ttf"):
        try:
            return ImageFont.truetype(f, size)
        except OSError:
            pass
    return ImageFont.load_default()


def background():
    """A soft, plain wash, like a light Windows 11 desktop."""
    bg = Image.new("RGB", (W, H))
    px = bg.load()
    a, b = (226, 232, 246), (244, 236, 240)
    for y in range(H):
        for x in range(0, W, 4):
            t = (x / W) * 0.6 + (y / H) * 0.4
            c = tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))
            for dx in range(4):
                px[x + dx, y] = c
    return bg


def window(shot, sky):
    app = Image.open(shot).convert("RGB")
    win = Image.new("RGB", (app.width, app.height + BAR), sky)
    win.paste(app, (0, BAR))
    d = ImageDraw.Draw(win)
    icon = Image.open(ROOT / "assets" / "minora.ico").convert("RGBA").resize((32, 32), Image.LANCZOS)
    win.paste(icon, (24, 16), icon)
    d.text((70, BAR // 2), "Minora", font=font(26), fill=(255, 255, 255), anchor="lm")
    # minimise, maximise (greyed: the window keeps its size), close
    cx = app.width - 46 * 2 * 3
    for i in range(3):
        x0 = cx + i * 92 + 46
        y0 = BAR // 2
        col = (255, 255, 255) if i != 1 else (150, 150, 170)
        if i == 0:
            d.line((x0 - 10, y0, x0 + 10, y0), fill=col, width=2)
        elif i == 1:
            d.rectangle((x0 - 10, y0 - 10, x0 + 10, y0 + 10), outline=col, width=2)
        else:
            d.line((x0 - 10, y0 - 10, x0 + 10, y0 + 10), fill=col, width=2)
            d.line((x0 - 10, y0 + 10, x0 + 10, y0 - 10), fill=col, width=2)
    mask = Image.new("L", win.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, win.width - 1, win.height - 1), 16, fill=255)
    out = win.convert("RGBA")
    out.putalpha(mask)
    return out


def compose(win, bg):
    canvas = bg.copy().convert("RGBA")
    x, y = (W - win.width) // 2, (H - win.height) // 2
    shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    blk = Image.new("RGBA", win.size, (20, 20, 40, 90))
    blk.putalpha(win.getchannel("A").point(lambda v: v * 90 // 255))
    shadow.paste(blk, (x, y + 24), blk)
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(40)))
    canvas.alpha_composite(win, (x, y))
    return canvas.convert("RGB")


if __name__ == "__main__":
    src = Path(sys.argv[1])
    OUT.mkdir(parents=True, exist_ok=True)
    bg = background()
    for i, name in enumerate(SHOTS, 1):
        img = compose(window(src / f"screenshot-store-{name}.png", SKY_TOP[name]), bg)
        img.save(OUT / f"screenshot-{i}.png", optimize=True)
        print("wrote", OUT / f"screenshot-{i}.png")
    sys.path.insert(0, str(ROOT / "tools"))
    import make_icon
    make_icon.INSET, make_icon.SS = 0.0, 2
    (OUT / "app-tile-300.png").write_bytes(make_icon.png(300))
    print("wrote", OUT / "app-tile-300.png")
