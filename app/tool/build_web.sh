#!/usr/bin/env bash
# Builds the Flutter Web bundle into build/site for the App Worker (SDD §16.1).
#   tool/build_web.sh --mode root  --env staging                      # assets at /,      <base href="/">
#   tool/build_web.sh --mode route --prefix /app --env staging-domain # assets at /app/,  <base href="/app/">, index.html also at /
set -euo pipefail

MODE=root
PREFIX=/app
ENV=local
while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE="$2"; shift 2 ;;
    --prefix) PREFIX="$2"; shift 2 ;;
    --env) ENV="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 64 ;;
  esac
done
[[ "$MODE" == root || "$MODE" == route ]] || { echo "--mode must be root or route" >&2; exit 64; }
[[ -f "env/$ENV.json" ]] || { echo "env/$ENV.json not found" >&2; exit 64; }

PREFIX="/${PREFIX#/}"
PREFIX="${PREFIX%/}"
BASE="/"
[[ "$MODE" == route ]] && BASE="$PREFIX/"

flutter build web --release --wasm --no-web-resources-cdn --base-href "$BASE" --dart-define-from-file="env/$ENV.json"

rm -rf build/site
if [[ "$MODE" == root ]]; then
  mkdir -p build/site
  cp -R build/web/. build/site/
else
  # Workers Routes do not rewrite paths: <domain>/app/main.dart.js arrives as /app/main.dart.js, so the
  # assets live under the prefix and Static Assets serve them directly (no Worker script).
  mkdir -p "build/site$PREFIX"
  cp -R build/web/. "build/site$PREFIX/"
  # SPA fallback serves /index.html for unknown paths; this copy carries <base href="/app/">.
  cp "build/site$PREFIX/index.html" build/site/index.html
fi

dart run tool/gen_headers.dart --env "$ENV" --out build/site/_headers
echo "built $MODE mode (base $BASE) for $ENV into build/site"
