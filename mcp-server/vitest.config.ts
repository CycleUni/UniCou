import { readFileSync } from 'node:fs';
import { cloudflareTest } from '@cloudflare/vitest-plugin';
import { defineConfig } from 'vitest/config';

const compatibilityDate = '2026-11-01';

// The MCP server alone, inside workerd, with a stand-in for the API (test/helpers/unicou-stub.mjs). How the `unicou` Worker calls it
// is tested in api/test/mcp/.
export default defineConfig({
  plugins: [
    cloudflareTest({
      main: './test/helpers/worker.ts',
      miniflare: {
        compatibilityDate,
        // As in api/wrangler.jsonc: without the second flag the OAuth library switches client metadata documents off.
        compatibilityFlags: ['nodejs_compat', 'global_fetch_strictly_public'],
        durableObjects: { OAUTH_STORE: { className: 'OAuthStore', useSQLite: true } },
        ratelimits: {
          AUTHORIZE_LIMIT: { namespace_id: '1', simple: { limit: 30, period: 60 } },
          TOKEN_LIMIT: { namespace_id: '2', simple: { limit: 300, period: 60 } },
          MCP_USER_LIMIT: { namespace_id: '3', simple: { limit: 60, period: 60 } },
        },
        serviceBindings: { API: { name: 'unicou', entrypoint: 'McpGateway' } },
        bindings: {
          PUBLIC_ORIGIN: 'https://unicou.app',
          RESOURCE_URL: 'https://unicou.app/mcp',
          ACCOUNT_AUTHORIZE_URL: 'https://cycleuni.com/account/authorize',
          UNIAUTH_CLIENT_ID: 'unicou',
          SIGN_IN_CALLBACK_URL: 'https://unicou.app/auth/callback',
          GUIDE_URL: 'https://unicou.app/about/guide/mcp',
          DCR_ENABLED: '0',
        },
        workers: [
          {
            name: 'unicou',
            modules: true,
            compatibilityDate,
            script: readFileSync(`${import.meta.dirname}/test/helpers/unicou-stub.mjs`, 'utf8'),
          },
        ],
      },
    }),
  ],
  // css: otherwise a style sheet reads as empty, even with ?raw (test/pages.test.ts).
  test: { include: ['test/**/*.test.ts'], restoreMocks: true, css: true },
});
