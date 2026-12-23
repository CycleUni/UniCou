#!/usr/bin/env bash
# The local site for the browser tests: its own port, database and state; no remote bindings, no shared dev registry.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PORT="${E2E_PORT:-8791}"
STATE="$ROOT/scripts/e2e/.state"
export WRANGLER_REGISTRY_PATH="$STATE/registry" WRANGLER_SEND_METRICS=false
export CLOUDFLARE_HYPERDRIVE_LOCAL_CONNECTION_STRING_UNICOU_DB="${E2E_DATABASE_URL:-postgres://dev:dev@127.0.0.1:5432/unicou_dev_qa}"
cd "$ROOT/api"
exec npx wrangler dev --local --port "$PORT" --host "localhost:$PORT" --local-upstream "localhost:$PORT" --inspector-port "$((PORT + 1000))" \
  --persist-to "$STATE/wrangler" --test-scheduled --show-interactive-dev-session=false
