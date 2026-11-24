#!/usr/bin/env bash
# Regenerate all platform icons. Run from the repo root. Needs flutter and python3 with Pillow.
set -euo pipefail
flutter test tool/brand_icons/generate_brand_icons_test.dart
python3 - <<'PY'
import glob
from PIL import Image
for p in glob.glob('ios/Runner/Assets.xcassets/AppIcon.appiconset/*.png'):
    Image.open(p).convert('RGB').save(p)  # drop alpha: App Store rejects icons with transparency
PY
