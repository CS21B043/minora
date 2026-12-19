#!/usr/bin/env python3
"""Draws the README's artwork into assets/readme/ from Minora's own design.

  hero.svg       animated banner: the sky moves through morning, afternoon,
                 evening and night, with stars and fireflies (minmini)
  features.svg   what Minora does, with the app's own icons
  numbers.svg    a few measured facts
  social.svg     1280 x 640 link preview (render it to PNG, see below)

Pictures of the app itself come from the app: `Minora --shot file.png` on
the Mac (MINORA_HOUR picks the sky) and the Windows smoke test's captures.
tools/make_readme_shots.py turns those into the README's PNGs.

Standard library only.
"""
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "assets" / "readme"
FONT = "-apple-system, BlinkMacSystemFont, 'Segoe UI', 'Helvetica Neue', Arial, sans-serif"

# the app's four skies: gradient top/middle/bottom, back hill, front hill,
# sun or moon, and where it sits in a 1280 x 400 banner
SKIES = [
    # morning
    dict(c=("#1E2650", "#6D4F9C", "#F29D5A"), h=("#4A4C86", "#2C3166"),
         orb="#FFD27A", x=1010, y=250, r=56, stars=0.7, flies=1),
    # afternoon
    dict(c=("#2F6FD6", "#5E9BEA", "#BFE0FF"), h=("#6FA36B", "#3F7A4A"),
         orb="#FFF4C2", x=900, y=96, r=40, stars=0.0, flies=0),
    # evening
    dict(c=("#241B4D", "#8A3E7A", "#F08A5D"), h=("#5A3D7A", "#2E2150"),
         orb="#FFB36B", x=1060, y=246, r=52, stars=0.8, flies=1),
    # night
    dict(c=("#070B24", "#141A45", "#2E3470"), h=("#262B5C", "#151838"),
         orb="#F5E6B8", x=1080, y=92, r=32, stars=1.0, flies=1),
]
GREETINGS = ["Good morning", "Good afternoon", "Good evening", "Good night"]
DUR = 24  # seconds for a whole day

SPARKLE = ("M10 5C10.8 10.5 12.5 12.2 18 13C12.5 13.8 10.8 15.5 10 21"
           "C9.2 15.5 7.5 13.8 2 13C7.5 12.2 9.2 10.5 10 5Z"
           "M18.5 1.5C18.9 4.3 19.7 5.1 22.5 5.5C19.7 5.9 18.9 6.7 18.5 9.5"
           "C18.1 6.7 17.3 5.9 14.5 5.5C17.3 5.1 18.1 4.3 18.5 1.5Z")

STARS = [(90, 40, 1.6), (210, 96, 1.2), (330, 30, 1.4), (470, 70, 1.1),
         (600, 24, 1.5), (720, 84, 1.2), (790, 36, 1.0), (960, 30, 1.6),
         (1150, 50, 1.3), (1220, 130, 1.1), (60, 170, 1.0), (1180, 210, 1.2),
         (150, 250, 1.0), (1240, 20, 1.0), (40, 90, 1.2), (380, 150, 0.9)]
FLIES = [(240, 220), (300, 300), (420, 260), (860, 250), (930, 300),
         (1000, 200), (170, 300), (1120, 290)]


def phase_values(vals):
    """values/keyTimes holding each phase, with a short blend between."""
    v, k = [], []
    for i, val in enumerate(vals):
        start, end = i / 4, (i + 1) / 4 - 0.03
        v += [val, val]
        k += [start, end]
    v.append(vals[0])
    k.append(1)
    return ";".join(str(x) for x in v), ";".join(f"{x:.3f}" for x in k)


def anim(attr, vals, extra=""):
    v, k = phase_values(vals)
    return (f'<animate attributeName="{attr}" values="{v}" keyTimes="{k}" '
            f'dur="{DUR}s" repeatCount="indefinite" calcMode="linear"{extra}/>')


def hero():
    s = []
    s.append(f'<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="400" '
             f'viewBox="0 0 1280 400" role="img" aria-label="Minora: your day, one tap away">')
    s.append('<defs>')
    s.append('<clipPath id="r"><rect width="1280" height="400" rx="28"/></clipPath>')
    s.append('<linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">')
    for i, off in enumerate((0, 0.55, 1)):
        s.append(f'<stop offset="{off}" stop-color="{SKIES[0]["c"][i]}">'
                 + anim("stop-color", [k["c"][i] for k in SKIES]) + '</stop>')
    s.append('</linearGradient>')
    s.append('<radialGradient id="glow"><stop offset="0" stop-color="#fff" stop-opacity=".55"/>'
             '<stop offset="1" stop-color="#fff" stop-opacity="0"/></radialGradient>')
    s.append('<radialGradient id="fly"><stop offset="0" stop-color="#FFF3C4"/>'
             '<stop offset=".25" stop-color="#FFE7A0" stop-opacity=".9"/>'
             '<stop offset="1" stop-color="#FFE7A0" stop-opacity="0"/></radialGradient>')
    s.append('<linearGradient id="word" x1="0" y1="0" x2="0" y2="1">'
             '<stop offset="0" stop-color="#fff"/><stop offset="1" stop-color="#F3E8FF"/></linearGradient>')
    s.append('</defs><g clip-path="url(#r)">')
    s.append('<rect width="1280" height="400" fill="url(#sky)"/>')

    # stars, twinkling, shown when the sky is dark enough
    s.append('<g>' + anim("opacity", [k["stars"] for k in SKIES]))
    for i, (x, y, r) in enumerate(STARS):
        s.append(f'<circle cx="{x}" cy="{y}" r="{r}" fill="#fff">'
                 f'<animate attributeName="opacity" values="1;.25;1" dur="{2.2 + (i % 5) * 0.7:.1f}s" '
                 f'begin="{(i * 0.37) % 2:.2f}s" repeatCount="indefinite"/></circle>')
    s.append('</g>')

    # sun / moon, with its glow, travelling across the day
    xs = [k["x"] for k in SKIES]
    ys = [k["y"] for k in SKIES]
    rs = [k["r"] for k in SKIES]
    cols = [k["orb"] for k in SKIES]
    s.append(f'<circle cx="{xs[0]}" cy="{ys[0]}" r="{rs[0] * 2.2}" fill="url(#glow)" opacity=".5">'
             + anim("cx", xs) + anim("cy", ys) + anim("r", [r * 2.2 for r in rs]) + '</circle>')
    s.append(f'<circle cx="{xs[0]}" cy="{ys[0]}" r="{rs[0]}" fill="{cols[0]}">'
             + anim("cx", xs) + anim("cy", ys) + anim("r", rs) + anim("fill", cols) + '</circle>')

    # hills
    back = "M0 292C180 246 360 318 560 286S960 236 1280 276V400H0Z"
    front = "M0 336C240 298 500 366 760 334S1110 312 1280 326V400H0Z"
    s.append(f'<path d="{back}" fill="{SKIES[0]["h"][0]}">' + anim("fill", [k["h"][0] for k in SKIES]) + '</path>')
    s.append(f'<path d="{front}" fill="{SKIES[0]["h"][1]}">' + anim("fill", [k["h"][1] for k in SKIES]) + '</path>')

    # fireflies: drifting and glowing, after dusk
    s.append('<g>' + anim("opacity", [k["flies"] for k in SKIES]))
    for i, (x, y) in enumerate(FLIES):
        dx, dy = (14 + i * 3) * (-1) ** i, -10 - (i % 3) * 6
        s.append(f'<g><animateTransform attributeName="transform" type="translate" '
                 f'values="0 0;{dx} {dy};{dx // 2} {dy * 2};0 0" dur="{6 + i % 4}s" '
                 f'repeatCount="indefinite"/>'
                 f'<circle cx="{x}" cy="{y}" r="12" fill="url(#fly)">'
                 f'<animate attributeName="opacity" values=".2;1;.4;.9;.2" dur="{2.5 + (i % 3) * 0.8:.1f}s" '
                 f'begin="{i * 0.4:.1f}s" repeatCount="indefinite"/></circle></g>')
    s.append('</g>')

    # the greeting changes with the sky: one fades out, then the next in
    for i, g in enumerate(GREETINGS):
        start, end = i / 4, (i + 1) / 4 - 0.03
        if i == 0:
            k, v = [0, end, end + 0.015, 0.985, 1], [1, 1, 0, 0, 1]
        else:
            k, v = [0, start - 0.015, start, end, end + 0.015, 1], [0, 0, 1, 1, 0, 0]
        s.append(f'<text x="640" y="116" text-anchor="middle" font-family="{FONT}" font-size="22" '
                 f'font-weight="600" letter-spacing="3" fill="#F3E8FF" opacity="{v[0]}">'
                 f'<animate attributeName="opacity" values="{";".join(map(str, v))}" '
                 f'keyTimes="{";".join(f"{x:.3f}" for x in k)}" dur="{DUR}s" repeatCount="indefinite"/>'
                 + g.upper() + '</text>')

    # sparkle + wordmark + tagline
    s.append(f'<g transform="translate(398 140) scale(4.2)"><path d="{SPARKLE}" fill="#FFD27A"/></g>')
    s.append(f'<text x="670" y="226" text-anchor="middle" font-family="{FONT}" font-size="112" '
             f'font-weight="800" letter-spacing="-3" fill="url(#word)">Minora</text>')
    s.append(f'<text x="640" y="276" text-anchor="middle" font-family="{FONT}" font-size="30" '
             f'font-weight="500" fill="#fff" opacity=".92">Your day, one tap away.</text>')
    s.append('</g></svg>')
    return "\n".join(s)


# the app's icons (24 x 24 grid), as SVG
ICONS = {
    "play": '<path d="M7 4.2L20.5 12L7 19.8Z" fill="currentColor"/>',
    "clock": '<circle cx="12" cy="12" r="9" fill="none" stroke="currentColor" stroke-width="2"/>'
             '<path d="M12 7V12L15.5 14.5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>',
    "tabs": '<rect x="8" y="8" width="13" height="13" rx="3" fill="none" stroke="currentColor" stroke-width="1.9"/>'
            '<path d="M5.5 16H5C3.9 16 3 15.1 3 14V5C3 3.9 3.9 3 5 3H14C15.1 3 16 3.9 16 5V5.5" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round"/>',
    "private": '<g fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round">'
               '<circle cx="6" cy="14" r="4"/><circle cx="18" cy="14" r="4"/>'
               '<path d="M10 13.2C11 12.2 13 12.2 14 13.2M2.4 12.5L4.5 7M21.6 12.5L19.5 7"/></g>',
    "window": '<rect x="2.5" y="4" width="19" height="16" rx="3" fill="none" stroke="currentColor" stroke-width="1.9"/>'
              '<path d="M2.5 9H21.5" stroke="currentColor" stroke-width="1.9"/>'
              '<circle cx="5.75" cy="6.55" r=".95" fill="currentColor"/><circle cx="8.55" cy="6.55" r=".95" fill="currentColor"/>',
    "sparkles": f'<path d="{SPARKLE}" fill="currentColor"/>',
    "power": '<path d="M7.1 6.9A7.5 7.5 0 1 0 16.9 6.9M12 3V11" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"/>',
    "sun": '<circle cx="12" cy="12" r="4.5" fill="currentColor"/><path d="M19 12H21.5M17 17L18.7 18.7M12 19V21.5M7 17L5.3 18.7M5 12H2.5M7 7L5.3 5.3M12 5V2.5M17 7L18.7 5.3" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>',
}


def card(x, y, w, h, icon, tile, title, line):
    return (f'<g transform="translate({x} {y})">'
            f'<rect width="{w}" height="{h}" rx="22" fill="#FFFFFF" stroke="#EAE3DA" stroke-width="1.5"/>'
            f'<rect x="24" y="24" width="52" height="52" rx="15" fill="{tile}"/>'
            f'<g transform="translate(36 36) scale(1.1667)" color="#FFFFFF">{ICONS[icon]}</g>'
            f'<text x="24" y="114" font-family="{FONT}" font-size="22" font-weight="700" fill="#1B1F2A">{title}</text>'
            f'<text x="24" y="144" font-family="{FONT}" font-size="16.5" fill="#5B5F6B">{line}</text>'
            f'</g>')


def features():
    items = [
        ("play", "#E8590C", "One tap", "Every website in a moment, at once."),
        ("sun", "#F29D5A", "On its own", "Each day at 8:00, or every 30 minutes."),
        ("power", "#6D4F9C", "When you sign in", "Your morning, ready as you sit down."),
        ("tabs", "#2563EB", "Tabs or a window", "Open together, the way you like."),
        ("private", "#1E2650", "Private too", "Incognito / InPrivate, one click."),
        ("window", "#0D9488", "Your browser", "Chrome, Edge, Firefox, Safari, Brave..."),
    ]
    w, h, gap = 400, 170, 20
    s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="1244" height="{2 * h + gap + 4}" '
         f'viewBox="-2 -2 1244 {2 * h + gap + 4}" role="img" aria-label="What Minora does">']
    for i, (icon, tile, title, line) in enumerate(items):
        s.append(card((i % 3) * (w + gap), (i // 3) * (h + gap), w, h, icon, tile, title, line))
    s.append('</svg>')
    return "\n".join(s)


def numbers():
    items = [
        ("102 KB", "the whole Windows app"),
        ("107 KB", "the whole Mac program"),
        ("0", "lines of C, no frameworks"),
        ("~19 MB", "memory, window open (Mac)"),
    ]
    w, h, gap = 295, 130, 20
    s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{4 * w + 3 * gap}" height="{h}" '
         f'viewBox="0 0 {4 * w + 3 * gap} {h}" role="img" aria-label="Minora by the numbers">',
         '<defs><linearGradient id="n" x1="0" y1="0" x2="1" y2="1">'
         '<stop offset="0" stop-color="#241B4D"/><stop offset=".6" stop-color="#6D4F9C"/>'
         '<stop offset="1" stop-color="#F08A5D"/></linearGradient></defs>']
    for i, (big, small) in enumerate(items):
        x = i * (w + gap)
        s.append(f'<g transform="translate({x} 0)"><rect width="{w}" height="{h}" rx="22" fill="url(#n)"/>'
                 f'<text x="26" y="66" font-family="{FONT}" font-size="44" font-weight="800" '
                 f'letter-spacing="-1" fill="#FFFFFF">{big}</text>'
                 f'<text x="26" y="100" font-family="{FONT}" font-size="17" font-weight="500" '
                 f'fill="#F3E8FF">{small}</text></g>')
    s.append('</svg>')
    return "\n".join(s)


def social(shot_b64):
    """1280 x 640: evening sky, wordmark left, the app on the right."""
    k = SKIES[2]
    s = [f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
         f'width="1280" height="640" viewBox="0 0 1280 640">',
         '<defs><linearGradient id="sky" x1="0" y1="0" x2="0" y2="1">'
         f'<stop offset="0" stop-color="{k["c"][0]}"/><stop offset=".55" stop-color="{k["c"][1]}"/>'
         f'<stop offset="1" stop-color="{k["c"][2]}"/></linearGradient>'
         '<radialGradient id="fly"><stop offset="0" stop-color="#FFF3C4"/>'
         '<stop offset=".25" stop-color="#FFE7A0" stop-opacity=".9"/>'
         '<stop offset="1" stop-color="#FFE7A0" stop-opacity="0"/></radialGradient>'
         '<clipPath id="win"><rect x="676" y="112" width="560" height="455" rx="18"/></clipPath>'
         '<filter id="sh" x="-20%" y="-20%" width="140%" height="140%">'
         '<feDropShadow dx="0" dy="18" stdDeviation="22" flood-color="#0B0820" flood-opacity=".55"/></filter>'
         '</defs>',
         '<rect width="1280" height="640" fill="url(#sky)"/>']
    for x, y, r in STARS:
        s.append(f'<circle cx="{x * 0.55:.0f}" cy="{y * 1.4:.0f}" r="{r}" fill="#fff" opacity=".8"/>')
    s.append(f'<path d="M0 520C200 470 420 540 640 500S1040 450 1280 490V640H0Z" fill="{k["h"][0]}"/>')
    s.append(f'<path d="M0 580C260 540 520 610 780 576S1120 556 1280 566V640H0Z" fill="{k["h"][1]}"/>')
    for x, y in [(120, 430), (210, 470), (330, 420), (560, 450), (90, 520)]:
        s.append(f'<circle cx="{x}" cy="{y}" r="12" fill="url(#fly)"/>')
    s.append(f'<g transform="translate(70 150) scale(3.4)"><path d="{SPARKLE}" fill="#FFD27A"/></g>')
    s.append(f'<text x="70" y="318" font-family="{FONT}" font-size="104" font-weight="800" '
             f'letter-spacing="-3" fill="#FFFFFF">Minora</text>')
    s.append(f'<text x="74" y="372" font-family="{FONT}" font-size="32" font-weight="500" '
             f'fill="#F3E8FF">Your day, one tap away.</text>')
    s.append(f'<text x="74" y="418" font-family="{FONT}" font-size="22" font-weight="500" '
             f'fill="#F3E8FF" opacity=".8">macOS &amp; Windows · ~100 KB · pure assembly</text>')
    s.append('<rect x="676" y="112" width="560" height="455" rx="18" fill="#000" filter="url(#sh)"/>')
    s.append(f'<image x="676" y="112" width="560" height="455" clip-path="url(#win)" '
             f'href="data:image/png;base64,{shot_b64}"/>')
    for i, c in enumerate(("#FF5F57", "#FEBC2E", "#28C840")):
        s.append(f'<circle cx="{700 + i * 20}" cy="134" r="6" fill="{c}"/>')
    s.append('</svg>')
    return "\n".join(s)


if __name__ == "__main__":
    import base64
    import sys
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "hero.svg").write_text(hero())
    (OUT / "features.svg").write_text(features())
    (OUT / "numbers.svg").write_text(numbers())
    if len(sys.argv) > 1:  # a Mac --shot PNG for the link preview
        b64 = base64.b64encode(Path(sys.argv[1]).read_bytes()).decode()
        Path(sys.argv[2] if len(sys.argv) > 2 else OUT / "social.svg").write_text(social(b64))
    print("wrote", OUT)
