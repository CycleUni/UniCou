#!/usr/bin/env bash
# Builds the Static Assets the Worker serves (api/wrangler.jsonc assets.directory = build/site):
#   /         Flutter Web App (app/, root mode, <base href="/">)
#   /admin/   Astro admin console (admin/)
#   /welcome/ Public page for people without an account (site/welcome/)
#   /status/  Public service status page (site/status/)
#   /demo/    The help centre's "立刻體驗" demo (app/lib/main_demo.dart, app/tool/build_demo.sh): the App on a made-up
#             course in the page, no API
#   _headers  App rules for /*; Admin rules for /admin/* and demo rules for /demo/* replace them (detach, then set)
#
#   scripts/build-site.sh local|production    # config: api/wrangler.jsonc vars (+ api/.dev.vars for local)
#   SKIP_DEMO=1 scripts/build-site.sh local   # without /demo/ (saves a second Flutter build when working locally)
set -euo pipefail

ENV="${1:?usage: scripts/build-site.sh local|production}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/site"

(cd "$ROOT/app" && tool/build_web.sh --mode root --env "$ENV")
if [[ "${SKIP_DEMO:-}" != 1 ]]; then
  # The demo's policy names its origin (a path needs one): the deployed site's, or `wrangler dev`'s.
  if [[ "$ENV" == production ]]; then
    ORIGINS=(--origin "$(sed -n 's/^ *"SITE_ORIGIN": *"\([^"]*\)".*/\1/p' "$ROOT/api/wrangler.jsonc")")
  else
    ORIGINS=(--origin http://localhost:8787 --origin http://127.0.0.1:8787)
  fi
  (cd "$ROOT/app" && tool/build_demo.sh --base-href /demo/ && dart run tool/gen_headers.dart --demo --out build/demo_headers "${ORIGINS[@]}")
fi
# Same origin in every deployed env; an explicit value also wins over a developer's admin/.env.
(cd "$ROOT/admin" && PUBLIC_API_BASE=/api/v1 npm run build)

rm -rf "$OUT"
mkdir -p "$OUT"
cp -R "$ROOT/app/build/site/." "$OUT/"
rm -f "$OUT/_headers"
cp -R "$ROOT/admin/dist/admin" "$OUT/admin"
node "$ROOT/scripts/build-welcome.mjs" "$ENV" "$OUT"
cp -R "$ROOT/site/status" "$OUT/status"
[[ "${SKIP_DEMO:-}" == 1 ]] || cp -R "$ROOT/app/build/demo" "$OUT/demo"
# Question-import templates: plain files, so a download does not run the Worker (site/templates/README.md says how they are made).
cp -R "$ROOT/site/templates" "$OUT/templates"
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
  # The MCP server's sign-in and consent pages have a host of their own (docs/11-mcp-server.md §2), but static files answer on every
  # host of the Worker. There they must stay dead text: a page of the App that ran on that host could read and press those pages.
  # A second Content-Security-Policy only ever adds restrictions, so the App's own may stay.
  MCP_ORIGIN="$(sed -n 's/^ *"MCP_ORIGIN": *"\([^"]*\)".*/\1/p' "$ROOT/api/wrangler.jsonc")"
  if [[ "$MCP_ORIGIN" == https://* ]]; then
    printf "\n%s/*\n  Content-Security-Policy: default-src 'none'; sandbox; frame-ancestors 'none'\n  X-Robots-Tag: noindex, nofollow\n" "$MCP_ORIGIN"
  fi
} > "$OUT/_headers"

echo "built site for $ENV into $OUT"
