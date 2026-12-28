#!/usr/bin/env python3
"""Regenerates assets/brand/*.svg and site/shared/logo.svg (the UniCou logo set; the word is drawn, no font needed).

Rerun: python3 tool/generate_brand_svgs.py

Single source of the geometry is lib/shared/brand/unicou_mark.dart; keep the U path and the word in sync.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets" / "brand"
SHARED = ROOT.parent / "site" / "shared" / "logo.svg"
WORD_H = 61.2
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


def n(v):
    return f"{v:.2f}".rstrip("0").rstrip(".")


def wordmark(x):
    """The drawn word (UniCouWordPainter: a 272 x 71 box, 12-unit round strokes) as one path to be stroked, centred on y = 60."""
    k = WORD_H / 71
    X = lambda v: n(x + v * k)
    Y = lambda v: n(60 - WORD_H / 2 + v * k)
    r = lambda v: n(v * k)
    d = (f"M{X(6)} {Y(6)} V{Y(47)} A{r(18)} {r(18)} 0 0 0 {X(42)} {Y(47)} V{Y(6)} "
         f"M{X(62)} {Y(65)} V{Y(42)} A{r(13)} {r(13)} 0 0 1 {X(88)} {Y(42)} V{Y(65)} "
         f"M{X(108)} {Y(29)} V{Y(65)} "
         f"M{X(170)} {Y(13.6)} A{r(25)} {r(29.5)} 0 1 0 {X(170)} {Y(57.4)} "
         f"M{X(204)} {Y(29)} A{r(16)} {r(18)} 0 1 0 {X(204)} {Y(65)} A{r(16)} {r(18)} 0 1 0 {X(204)} {Y(29)} Z "
         f"M{X(240)} {Y(29)} V{Y(52)} A{r(13)} {r(13)} 0 0 0 {X(266)} {Y(52)} V{Y(29)} "
         # the dot: a tiny circle whose stroke makes a 7.2-unit disc
         f"M{X(106.8)} {Y(8)} A{r(1.2)} {r(1.2)} 0 1 0 {X(109.2)} {Y(8)} A{r(1.2)} {r(1.2)} 0 1 0 {X(106.8)} {Y(8)} Z")
    return d, n(12 * k), x + 272 * k


OUT.mkdir(parents=True, exist_ok=True)
(OUT / "app_icon.svg").write_text(svg(120, 120, rect(BLUE, 26) + mark(PAPER, BRICK_L, "u")))
(OUT / "icon_light.svg").write_text(svg(120, 120, f'<rect x="1.5" y="1.5" width="117" height="117" rx="24.5" fill="{PAPER}" stroke="#D9D4CB" stroke-width="3"/>' + mark(BLUE, BRICK_D, "u")))
(OUT / "mark_mono.svg").write_text(svg(120, 120, rect("#FFFFFF") + mark("#111111", "#8A8A8A", "u")))
(OUT / "mark_mono_inverse.svg").write_text(svg(120, 120, rect("#000000") + mark("#FFFFFF", "#8A8A8A", "u")))
(OUT / "mark_on_dark.svg").write_text(svg(120, 120, rect(DARK, 26) + mark(DARK_U, BRICK_L, "u")))

# Horizontal lockup: icon (120) + gap 0.2 + the drawn word at 0.51 of the icon size (UniCouLogo.wordRatio).
STROKE = 'fill="none" stroke-linecap="round" stroke-linejoin="round"'
d, w, end = wordmark(144)
(OUT / "lockup_horizontal.svg").write_text(svg(round(end + 8), 120, rect(BLUE, 26) + mark(PAPER, BRICK_L, "u") + f'<path d="{d}" {STROKE} stroke="{INK}" stroke-width="{w}"/>'))

# The public pages' logo: no tile, cropped to the art, light and dark. mcp-server/src/pages.ts holds the same paths (its test compares).
d, w, end = wordmark(120)
SHARED.write_text(
    f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="28 26 {round(end - 28)} 68" width="{round(end - 28)}" height="68">'
    f'<style>.mark{{fill:{BLUE}}}.spine{{fill:{BRICK_D}}}.word{{fill:none;stroke:{INK};stroke-width:{w};stroke-linecap:round;stroke-linejoin:round}}'
    f'@media (prefers-color-scheme:dark){{.mark{{fill:{DARK_U}}}.word{{stroke:{DARK_U}}}.spine{{fill:{BRICK_L}}}}}</style>'
    f'<clipPath id="u"><path d="{U}"/></clipPath><path class="mark" d="{U}"/>'
    f'<rect class="spine" x="20" y="20" width="19" height="90" clip-path="url(#u)"/><path class="word" d="{d}"/></svg>\n')
print("ok", d, w, end)
