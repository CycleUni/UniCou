#!/usr/bin/env python3
"""Builds assets/fonts/NotoSansTC-Regular-Common.otf, the part of the web's Chinese font that loads before the
first frame (lib/core/theme/web_fonts.dart). It holds the characters the Bold file has (Big5 common set,
punctuation, app strings) plus every character in lib/ (arb and dart), so the app's own text never waits for the
full font, which loads after the first frame.

    python3 -m pip install fonttools
    python3 tool/subset_cjk_font.py      # run in app/ after changing the Bold file or adding new strings
"""
import pathlib
import subprocess
import sys

from fontTools.ttLib import TTFont

FONTS = pathlib.Path('assets/fonts')
chars = set(TTFont(FONTS / 'NotoSansTC-Bold.otf').getBestCmap())
for path in pathlib.Path('lib').rglob('*'):
    if path.suffix in ('.arb', '.dart'):
        chars |= {ord(c) for c in path.read_text(encoding='utf-8')}
chars |= set(range(0x20, 0x7F))
unicodes = ','.join(f'U+{c:04X}' for c in sorted(c for c in chars if c >= 0x20))
subprocess.run(
    [sys.executable, '-m', 'fontTools.subset', str(FONTS / 'NotoSansTC-Regular.otf'), f'--unicodes={unicodes}',
     '--no-hinting', f'--output-file={FONTS / "NotoSansTC-Regular-Common.otf"}'],
    check=True,
)
