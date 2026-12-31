#!/usr/bin/env bash
# Builds the Static Assets the Worker serves (api/wrangler.jsonc assets.directory = build/site):
#   /         Flutter Web App (app/, root mode, <base href="/">)
#   /admin/   Astro admin console (admin/)
#   /status/  Public service status page (Astro, site/)
#   /.well-known/  The files that let links open the installed App (site/well-known/; not in app/web/, so not in the demo)
#   /demo/    The help centre's "立刻體驗" demo (app/lib/main_demo.dart, app/tool/build_demo.sh): the App on a made-up
#             course in the page, no API
#   _redirects  /@username answers with the App instead of a redirect to /%40username
#   _headers  App rules for /*; Admin rules for /admin/* and demo rules for /demo/* replace them (detach, then set)
#
#   scripts/build-site.sh local|production    # config: api/wrangler.jsonc vars (+ api/.dev.vars for local)
#   scripts/build-site.sh staging             # a production build with the vars of api/wrangler.staging.json (docs/staging.md)
#   SKIP_DEMO=1 scripts/build-site.sh local   # without /demo/ (saves a second Flutter build when working locally)
set -euo pipefail

ENV="${1:?usage: scripts/build-site.sh local|production|staging}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/site"
# The Worker configuration the build reads its public vars from, in api/ (app/tool/defines.dart).
export UNICOU_WRANGLER_CONFIG=wrangler.jsonc
if [[ "$ENV" == staging ]]; then
  UNICOU_WRANGLER_CONFIG=wrangler.staging.json
  ENV=production
fi

# A missing package would stop the script after the long Flutter build, with nothing in build/site. Cloudflare's build command
# is set in its dashboard and may not install every project either.
for project in api admin site; do
  [[ -d "$ROOT/$project/node_modules" ]] || (cd "$ROOT/$project" && npm ci)
done

(cd "$ROOT/app" && tool/build_web.sh --mode root --env "$ENV")
if [[ "${SKIP_DEMO:-}" != 1 ]]; then
  # The demo's policy names its origin (a path needs one): the deployed site's, or `wrangler dev`'s.
  if [[ "$ENV" == production ]]; then
    ORIGINS=(--origin "$(sed -n 's/^ *"SITE_ORIGIN": *"\([^"]*\)".*/\1/p' "$ROOT/api/$UNICOU_WRANGLER_CONFIG")")
  else
    ORIGINS=(--origin http://localhost:8787 --origin http://127.0.0.1:8787)
  fi
  # The SEB settings files hold the site's address too (the first origin).
  (cd "$ROOT/app" && tool/build_demo.sh --base-href /demo/ && dart run tool/gen_demo_seb.dart --out build/demo "${ORIGINS[@]}" \
    && dart run tool/gen_headers.dart --demo --out build/demo_headers "${ORIGINS[@]}")
fi
# Same origin in every deployed env; an explicit value also wins over a developer's admin/.env.
(cd "$ROOT/admin" && PUBLIC_API_BASE=/api/v1 npm run build)
(cd "$ROOT/site" && npm run build)

rm -rf "$OUT"
mkdir -p "$OUT"
cp -R "$ROOT/app/build/site/." "$OUT/"
rm -f "$OUT/_headers"
cp -R "$ROOT/admin/dist/admin" "$OUT/admin"
cp -R "$ROOT/site/dist/status" "$OUT/status"
if [[ "${SKIP_DEMO:-}" != 1 ]]; then
  cp -R "$ROOT/app/build/demo" "$OUT/demo"
  for lang in zh en; do
    [ -s "$OUT/demo/seb/exam-$lang.seb" ] || { echo "demo SEB settings file ($lang) was not built" >&2; exit 1; }
  done
fi
# Question-import templates: plain files, so a download does not run the Worker (site/templates/README.md says how they are made).
cp -R "$ROOT/site/templates" "$OUT/templates"
# iOS reads this to open links in the App (app/tool/gen_headers.dart sends it as JSON).
cp -R "$ROOT/site/well-known" "$OUT/.well-known"
# pdf.js for turning slide PDFs into images in the teacher's browser (SDD §22.51.3): served from this origin because the
# CSP allows nothing else, and fetched only when someone uploads one.
PDFJS="$ROOT/api/node_modules/pdfjs-dist"
mkdir -p "$OUT/pdfjs/wasm"
cp "$PDFJS/legacy/build/pdf.min.mjs" "$PDFJS/legacy/build/pdf.worker.min.mjs" "$PDFJS/LICENSE" "$OUT/pdfjs/"
cp -R "$PDFJS/cmaps" "$PDFJS/standard_fonts" "$OUT/pdfjs/"
# Image decoders and colour conversion only: not the scripting sandbox (quickjs).
cp "$PDFJS"/wasm/{jbig2,openjpeg,qcms}* "$PDFJS"/wasm/LICENSE_* "$OUT/pdfjs/wasm/"
# QR decoder for the check-in camera in browsers without their own (SDD §22.78, e.g. iOS Safari): the scanner package's
# default is a CDN, which the CSP blocks. The added line makes the script fetch its .wasm from here too.
ZXING="$ROOT/api/node_modules/zxing-wasm"
mkdir -p "$OUT/zxing"
cp "$ZXING/dist/reader/zxing_reader.wasm" "$ZXING/LICENSE" "$OUT/zxing/"
{
  cat "$ZXING/dist/iife/reader/index.js"
  echo
  echo 'ZXingWASM.prepareZXingModule({ overrides: { locateFile: (path) => `/zxing/${path}` } });'
} > "$OUT/zxing/reader.js"

# Roster file converter (SDD §22.87): the API's own source, run in the teacher's browser so that a school report never
# leaves the computer whole. The App loads it when a roster file is picked.
mkdir -p "$OUT/roster"
"$ROOT/api/node_modules/.bin/esbuild" "$ROOT/api/src/services/roster/convert/browser.ts" \
  --bundle --minify --format=iife --target=es2022 --outfile="$OUT/roster/convert.js"
[ -s "$OUT/roster/convert.js" ] || { echo "roster converter was not built" >&2; exit 1; }

{
  cat "$ROOT/app/build/site/_headers"
  echo
  # Both rules match /admin/*; detach the App's headers there so the Admin's own policy is the only one sent.
  echo '/admin/*'
  for h in Content-Security-Policy X-Frame-Options X-Content-Type-Options Referrer-Policy Permissions-Policy Strict-Transport-Security Cross-Origin-Opener-Policy; do
    echo "  ! $h"
  done
  # Inline <script> hashes replace 'unsafe-inline' in the admin script-src (computed from this build).
  HASHES="$(cd "$ROOT/admin" && node scripts/csp-script-hashes.mjs)"
  sed -n '/^\/admin\/\*/,$p' "$ROOT/admin/edge/_headers" | tail -n +2 | sed "s|__INLINE_SCRIPT_HASHES__|$HASHES|"
  echo
  # The demo may load its own files only (app/tool/gen_headers.dart, SDD §22.79).
  [[ "${SKIP_DEMO:-}" == 1 ]] || cat "$ROOT/app/build/demo_headers"
} > "$OUT/_headers"

# A share link is /@username. Static Assets answers it with a redirect to /%40username, so the address changed twice on every
# load; serving the App under the address asked for keeps it still (SDD §22.85).
echo '/@* / 200' > "$OUT/_redirects"

echo "built site for $ENV into $OUT"
