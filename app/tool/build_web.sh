#!/usr/bin/env bash
# Builds the Flutter Web bundle into build/site (served by the Worker as Static Assets, SDD §16.1).
# --env local|production picks the config: api/wrangler.jsonc vars (+ api/.dev.vars for local), see tool/defines.dart.
#   tool/build_web.sh --mode root  --env production                   # assets at /,      <base href="/">
#   tool/build_web.sh --mode route --prefix /app --env production     # assets at /app/,  <base href="/app/">, index.html also at /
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
[[ "$ENV" == local || "$ENV" == production ]] || { echo "--env must be local or production" >&2; exit 64; }

PREFIX="/${PREFIX#/}"
PREFIX="${PREFIX%/}"
BASE="/"
[[ "$MODE" == route ]] && BASE="$PREFIX/"

# The Web build is always same-origin (API_BASE=""): one Worker serves it on several hosts (workers.dev and the
# Custom Domain), so a pinned API URL would break on the others.
dart run tool/defines.dart --web $([[ "$ENV" == production ]] && echo --production)
flutter build web --release --wasm --no-web-resources-cdn --base-href "$BASE" --dart-define-from-file=build/dart-defines.json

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

dart run tool/gen_headers.dart --out build/site/_headers --defines build/dart-defines.json
echo "built $MODE mode (base $BASE) for $ENV into build/site"
