#!/usr/bin/env bash
# Store screenshots from a booted iOS simulator (docs/store-listing.md). Run from app/, after
#   flutter build ios --simulator --debug -t tool/store_shots/main.dart --dart-define=UC_DEMO=true
# and `xcrun simctl install <udid> build/ios/iphonesimulator/Runner.app`:
#   tool/store_shots/shoot_ios.sh <udid> <out dir> "<name>|<page>" ...
# iPhone Duo: DISPLAY_ID names the lit screen, 1 = outer (closed), 3 = inner (open).
set -euo pipefail
UDID="$1"; OUT="$2"; shift 2
mkdir -p "$OUT"
DATA="$(xcrun simctl get_app_container "$UDID" com.cycleuni.unicou data)"
mkdir -p "$DATA/tmp"
for shot in "$@"; do
  printf '%s' "${shot#*|}" >"$DATA/tmp/uc_shot"
  xcrun simctl launch --terminate-running-process "$UDID" com.cycleuni.unicou >/dev/null
  sleep "${SETTLE:-9}"
  xcrun simctl io "$UDID" screenshot ${DISPLAY_ID:+--display="$DISPLAY_ID"} "$OUT/${shot%%|*}.png" >/dev/null 2>&1
done
