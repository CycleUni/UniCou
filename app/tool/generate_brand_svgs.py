#!/usr/bin/env python3
"""Regenerates assets/brand/*.svg (the UniCou logo set; the lockup wordmark is outlined, no font needed).

Rerun (fontTools required, e.g. in a throwaway venv):
  python3 -m venv /tmp/venv && /tmp/venv/bin/pip install fonttools
  /tmp/venv/bin/python tool/generate_brand_svgs.py

Single source of the geometry is lib/shared/brand/unicou_mark.dart; keep the U path in sync.
"""
from pathlib import Path
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets" / "brand"
U = ("M28 34 A8 8 0 0 1 36 26 H42 A8 8 0 0 1 50 34 V62 A10 10 0 0 0 70 62 V34 "
     "A8 8 0 0 1 78 26 H84 A8 8 0 0 1 92 34 V62 A32 32 0 0 1 28 62 Z")
BLUE, PAPER, BRICK_L, BRICK_D, INK, DARK, DARK_U = "#264A7A", "#F7F5F0", "#E08A5F", "#C9693E", "#1F2933", "#181716", "#EDE8DE"


def mark(body, spine, cid, tx=""):
    g = (f'<defs><clipPath id="{cid}"><path d="{U}"/></clipPath></defs>'
         f'<path d="{U}" fill="{body}"/>'
         f'<g clip-path="url(#{cid})"><rect x="20" y="20" width="19" height="90" fill="{spine}"/></g>')
    return f'<g transform="{tx}">{g}</g>' if tx else g


def svg(w, h, inner):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}">{inner}</svg>\n'


def rect(fill, rx=0, stroke=""):
    return f'<rect width="120" height="120" rx="{rx}" fill="{fill}"{stroke}/>'


def wordmark(text, font_size, x, center_y):
    font = TTFont(ROOT / "assets/fonts/NotoSerifTC-Bold.otf")
    gs, cmap, upm = font.getGlyphSet(), font.getBestCmap(), font["head"].unitsPerEm
    s = font_size / upm
    cap = font["OS/2"].sCapHeight * s
    base = center_y + cap / 2
    parts, pen_x = [], x
    for ch in text:
        name = cmap[ord(ch)]
        pen = SVGPathPen(gs, ntos=lambda v: f"{v:.2f}".rstrip("0").rstrip("."))
        gs[name].draw(TransformPen(pen, (s, 0, 0, -s, pen_x, base)))
        parts.append(pen.getCommands())
        pen_x += gs[name].width * s
    return " ".join(parts), pen_x


OUT.mkdir(parents=True, exist_ok=True)
(OUT / "app_icon.svg").write_text(svg(120, 120, rect(BLUE, 26) + mark(PAPER, BRICK_L, "u")))
(OUT / "icon_light.svg").write_text(svg(120, 120, f'<rect x="1.5" y="1.5" width="117" height="117" rx="24.5" fill="{PAPER}" stroke="#D9D4CB" stroke-width="3"/>' + mark(BLUE, BRICK_D, "u")))
(OUT / "mark_mono.svg").write_text(svg(120, 120, rect("#FFFFFF") + mark("#111111", "#8A8A8A", "u")))
(OUT / "mark_mono_inverse.svg").write_text(svg(120, 120, rect("#000000") + mark("#FFFFFF", "#8A8A8A", "u")))
(OUT / "mark_on_dark.svg").write_text(svg(120, 120, rect(DARK, 26) + mark(DARK_U, BRICK_L, "u")))

# Horizontal lockup: icon (120) + gap 0.2 + wordmark at 0.5333 of the icon size (ratios mirrored in UniCouLogo).
d, end = wordmark("UniCou", 64, 144, 60)
(OUT / "lockup_horizontal.svg").write_text(svg(round(end + 8), 120, rect(BLUE, 26) + mark(PAPER, BRICK_L, "u") + f'<path d="{d}" fill="{INK}"/>'))
print("ok", end)
