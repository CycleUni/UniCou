#!/usr/bin/env bash
# Builds the Static Assets the Worker serves (api/wrangler.jsonc assets.directory = build/site):
#   /         Flutter Web App (app/, root mode, <base href="/">)
#   /admin/   Astro admin console (admin/)
#   _headers  App rules for /*; Admin rules for /admin/* replace them (detach, then set)
#
#   scripts/build-site.sh <app env>    # app env = a file in app/env/: local, staging, staging-domain, production, production-domain
set -euo pipefail

ENV="${1:?usage: scripts/build-site.sh <app env (app/env/<env>.json)>}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/site"

(cd "$ROOT/app" && tool/build_web.sh --mode root --env "$ENV")
# Same origin in every deployed env; an explicit value also wins over a developer's admin/.env.
(cd "$ROOT/admin" && PUBLIC_API_BASE=/api/v1 npm run build)

rm -rf "$OUT"
mkdir -p "$OUT"
cp -R "$ROOT/app/build/site/." "$OUT/"
rm -f "$OUT/_headers"
cp -R "$ROOT/admin/dist/admin" "$OUT/admin"

{
  cat "$ROOT/app/build/site/_headers"
  echo
  # Both rules match /admin/*; detach the App's headers there so the Admin's own policy is the only one sent.
  echo '/admin/*'
  for h in Content-Security-Policy X-Frame-Options X-Content-Type-Options Referrer-Policy Permissions-Policy; do
    echo "  ! $h"
  done
  sed -n '/^\/admin\/\*/,$p' "$ROOT/admin/edge/_headers" | tail -n +2
} > "$OUT/_headers"

echo "built site for $ENV into $OUT"
