#!/usr/bin/env bash
# Store screenshots from a running Android emulator (docs/store-listing.md). Run from app/, after
#   flutter build apk --debug --target-platform android-arm64 -t tool/store_shots/main.dart --dart-define=UC_DEMO=true
# and `adb install -r build/app/outputs/flutter-apk/app-debug.apk`:
#   tool/store_shots/shoot_android.sh <width>x<height> <dpi> <out dir> "<name>|<page>" ...
# Play takes 9:16 or 16:9 only, so the screen is given that shape for the pictures and put back after.
set -euo pipefail
ADB="${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}"
SIZE="$1"; DPI="$2"; OUT="$3"; shift 3
mkdir -p "$OUT"
demo() { "$ADB" shell am broadcast -a com.android.systemui.demo "$@" >/dev/null; }
restore() { demo -e command exit; "$ADB" shell "wm size reset; wm density reset"; }
trap restore EXIT
"$ADB" shell "wm size $SIZE; wm density $DPI; settings put global sysui_demo_allowed 1; settings put system accelerometer_rotation 0; settings put system user_rotation 0"
demo -e command enter
demo -e command clock -e hhmm 0941
demo -e command notifications -e visible false
demo -e command battery -e level 100 -e plugged false
for shot in "$@"; do
  "$ADB" shell "am start -S -n com.cycleuni.unicou/.MainActivity --es route '${shot#*|}'" >/dev/null
  sleep "${SETTLE:-10}"
  # Through a file: on a foldable, screencap prints a warning about its two displays into the picture.
  "$ADB" shell "screencap -p /data/local/tmp/uc_shot.png" >/dev/null 2>&1
  "$ADB" pull /data/local/tmp/uc_shot.png "$OUT/${shot%%|*}.png" >/dev/null
done
