#!/usr/bin/env bash
# Builds the help centre's "立刻體驗" demo (lib/main_demo.dart) into build/demo, for CycleUni/UniCou-About to serve
# at /about/demo/app/. The demo runs on made-up data in the page itself: no API, sign-in, analytics, push or
# service worker, so none of those defines are passed and their scripts are removed from index.html.
#   tool/build_demo.sh [--base-href /about/demo/app/]
set -euo pipefail

BASE=/about/demo/app/
while [[ $# -gt 0 ]]; do
  case "$1" in
    --base-href) BASE="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 64 ;;
  esac
done

flutter build web --release --wasm --no-web-resources-cdn --base-href "$BASE" -t lib/main_demo.dart --output build/demo-web

# As tool/build_web.sh: files no browser fetches.
find build/demo-web/canvaskit \( -name '*.js.symbols' -o -name 'wimp.*' \) -delete
rm -rf build/demo-web/canvaskit/webparagraph build/demo-web/flutter.js build/demo-web/flutter.js.map build/demo-web/.last_build_id
sed -i.bak '/^\/\/# sourceMappingURL=flutter\.js\.map$/d' build/demo-web/flutter_bootstrap.js
# The real App's extras the demo never uses.
rm -rf build/demo-web/firebase build/demo-web/sw.js build/demo-web/sw-register.js build/demo-web/analytics.js \
  build/demo-web/manifest.json build/demo-web/slides_pdf.mjs build/demo-web/*.bak \
  build/demo-web/flutter_service_worker.js build/demo-web/robots.txt
sed -i.bak -e '/<script src="analytics.js"><\/script>/d' -e '/<script src="sw-register.js"><\/script>/d' \
  -e '/<link rel="manifest"/d' -e 's#<head>#<head>\n  <meta name="robots" content="noindex">#' build/demo-web/index.html
rm -f build/demo-web/index.html.bak

rm -rf build/demo
cp -R build/demo-web build/demo
echo "built the demo (base $BASE) into build/demo ($(du -sh build/demo | cut -f1))"
