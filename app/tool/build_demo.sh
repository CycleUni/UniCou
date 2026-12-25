#!/usr/bin/env bash
# Builds the help centre's "立刻體驗" demo (lib/main_demo.dart) into build/demo: the real App against an in-memory
# course (lib/demo/), served by the site Worker at unicou.app/demo/ (scripts/build-site.sh copies it to build/site/demo/).
# It runs on made-up data in the page itself: no API, sign-in, analytics, push or service worker, so no defines are
# passed (but the help centre's public address, opened in a new tab) and those scripts are removed from index.html.
#   tool/build_demo.sh [--base-href /demo/]
set -euo pipefail

BASE=/demo/
while [[ $# -gt 0 ]]; do
  case "$1" in
    --base-href) BASE="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 64 ;;
  esac
done

OUT=build/demo-web
flutter build web --release --wasm --no-web-resources-cdn --base-href "$BASE" \
  --dart-define=ENV=production --dart-define=UC_DEMO=true --dart-define=API_BASE= --dart-define=ABOUT_BASE=https://unicou.app/about \
  -t lib/main_demo.dart --output "$OUT"

# As tool/build_web.sh: files no browser fetches.
find "$OUT/canvaskit" \( -name '*.js.symbols' -o -name 'wimp.*' \) -delete
rm -rf "$OUT/canvaskit/webparagraph" "$OUT/flutter.js" "$OUT/flutter.js.map" "$OUT/.last_build_id"
sed -i.bak '/^\/\/# sourceMappingURL=flutter\.js\.map$/d' "$OUT/flutter_bootstrap.js"
# The fonts the first frame does not need load after it, as in tool/build_web.sh.
dart run tool/split_font_manifest.dart "$OUT/assets"
# The real App's extras the demo never uses.
rm -rf "$OUT/firebase" "$OUT/sw.js" "$OUT/sw-register.js" "$OUT/analytics.js" "$OUT/app-banner.js" "$OUT/manifest.json" \
  "$OUT/slides_pdf.mjs" "$OUT/flutter_service_worker.js" "$OUT/robots.txt" "$OUT"/*.bak
sed -i.bak -e '/<script src="analytics.js"><\/script>/d' -e '/<script src="sw-register.js"><\/script>/d' \
  -e '/<script src="app-banner.js"><\/script>/d' \
  -e '/<link rel="manifest"/d' -e 's#<head>#<head>\n  <meta name="robots" content="noindex, nofollow">#' "$OUT/index.html"
rm -f "$OUT/index.html.bak"
grep -q 'name="robots"' "$OUT/index.html" || { echo "noindex tag missing from $OUT/index.html" >&2; exit 1; }
! grep -q 'sw-register.js\|analytics.js\|app-banner.js' "$OUT/index.html" || { echo "App scripts left in $OUT/index.html" >&2; exit 1; }

# The question-import templates it offers: the demo loads nothing from outside its own folder.
mkdir -p "$OUT/templates"
cp ../site/templates/question-import-template* "$OUT/templates/"

rm -rf build/demo
cp -R "$OUT" build/demo
echo "built the demo (base $BASE) into build/demo ($(du -sh build/demo | cut -f1))"
