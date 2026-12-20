#!/usr/bin/env bash
# Shrinks assets/fonts/NotoSansTC-Regular.otf (5.7 MB, the full TC set) to the same character set as the Bold subset
# (~5.4k common characters, 1.4 MB), plus ASCII/Latin and CJK punctuation. Needs fonttools:  pip install fonttools
# Run from app/, then `flutter test test/architecture/bundled_font_coverage_test.dart` and add any lacking character
# to EXTRA below. Commit the regenerated .otf.
set -euo pipefail
cd "$(dirname "$0")/.."
EXTRA="U+0020-007E,U+00A0-00FF,U+2000-206F,U+3000-303F,U+FF00-FFEF"
python3 - <<'PY' > build/bold_unicodes.txt
from fontTools.ttLib import TTFont
f = TTFont("assets/fonts/NotoSansTC-Bold.otf")
print(",".join("U+%04X" % c for c in sorted(f.getBestCmap())))
PY
pyftsubset assets/fonts/NotoSansTC-Regular.otf \
  --unicodes-file=build/bold_unicodes.txt --unicodes="$EXTRA" \
  --layout-features='*' --no-hinting --desubroutinize \
  --output-file=assets/fonts/NotoSansTC-Regular.subset.otf
mv assets/fonts/NotoSansTC-Regular.subset.otf assets/fonts/NotoSansTC-Regular.otf
ls -l assets/fonts/NotoSansTC-Regular.otf
