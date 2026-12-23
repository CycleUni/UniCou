#!/usr/bin/env python3
"""Puts the screenshots of screens.mjs side by side, so a person can look through all pages quickly (needs Pillow).

python3 scripts/e2e/contact-sheets.py <out>/screens/zh-light/390 [columns] [per sheet]   ->  <out>/sheets/zh-light-390-1.png …
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw

src = Path(sys.argv[1])
cols = int(sys.argv[2]) if len(sys.argv) > 2 else 6
per = int(sys.argv[3]) if len(sys.argv) > 3 else cols * 2
files = sorted(src.glob("*.png"))
out = src.parents[2] / "sheets"
out.mkdir(exist_ok=True)
LABEL = 18
for n, start in enumerate(range(0, len(files), per), 1):
    images = [Image.open(f) for f in files[start : start + per]]
    w, h = images[0].size
    scale = min(1, 330 / w) if w < 700 else min(1, 640 / w)
    tw, th = int(w * scale), int(h * scale)
    rows = -(-len(images) // cols)
    sheet = Image.new("RGB", (cols * (tw + 8), rows * (th + LABEL + 8)), "#888")
    draw = ImageDraw.Draw(sheet)
    for i, (f, im) in enumerate(zip(files[start : start + per], images)):
        x, y = i % cols * (tw + 8), i // cols * (th + LABEL + 8)
        draw.text((x + 4, y + 3), f.stem, fill="white")
        sheet.paste(im.resize((tw, th), Image.LANCZOS), (x, y + LABEL))
    path = out / f"{src.parent.name}-{src.name}-{n:02d}.png"
    sheet.save(path)
    print(path)
