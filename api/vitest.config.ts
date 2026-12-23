import { cloudflareTest } from '@cloudflare/vitest-plugin';
import { defineConfig } from 'vitest/config';
import { TEST_DATABASE_URL } from './test/pg-url.ts';

// SDD §17.1: tests run inside workerd via Miniflare with ENVIRONMENT=test and a test-only SECRET_KEY.
export default defineConfig({
  plugins: [
    cloudflareTest({
      wrangler: { configPath: './wrangler.jsonc' },
      miniflare: {
        // A local Postgres (test/global-setup.ts creates it), reached through the same Hyperdrive binding as production.
        hyperdrives: { UNICOU_DB: TEST_DATABASE_URL },
        // The UNICOU_AUTH service binding needs a worker named "uniauth"; tests get a stub that only answers ping.
        workers: [
          {
            name: 'uniauth',
            modules: true,
            script: `import { WorkerEntrypoint } from 'cloudflare:workers';
              export class UniCouClient extends WorkerEntrypoint { ping() { return { ok: true, data: { client: 'unicou', env: 'test' } }; } }
              export default { fetch() { return new Response(null, { status: 404 }); } };`,
          },
        ],
        bindings: {
          // wrangler.jsonc's top-level vars are production values; tests pin their own.
          ENVIRONMENT: 'test',
          SECRET_KEY: 'test-secret-key-0123456789abcdef-0123456789abcdef',
          APP_ORIGINS: 'http://localhost:8080',
          WEB_AUTH_MODE: 'cookie',
          // Production signs in through UniAuth; the tests exercise the local accounts (the uniauth tests set their own).
          AUTH_BACKEND: 'local',
          TEACHER_REVIEW: '1',
          ACCOUNT_CENTER_URL: '',
          SMOKE_ENABLED: '0',
          // Two-step verification has its own tests (passkeys.test.ts, uniauthCutover.test.ts); other admin tests sign in without it.
          ADMIN_PASSKEY_REQUIRED: '0',
          // Off in production; on here so the permission matrix sees the routes (slides.test.ts covers "0").
          SLIDES_ENABLED: '1',
          ORDERING_ENABLED: '1',
          DECISION_CARD_ENABLED: '1',
          MCP_ENABLED: '1',
          APPLE_CLIENT_IDS: 'com.cycleuni.unicou,app.unicou.web',
          TURNSTILE_SITE_KEY: '1x00000000000000000000AA',
          TURNSTILE_SECRET: 'test-turnstile-secret',
        },
      },
    }),
  ],
  test: {
    include: ['test/**/*.test.ts'],
    globalSetup: ['test/global-setup.ts'],
    setupFiles: ['test/helpers/setup.ts'],
    // One database for every file: files run one at a time.
    fileParallelism: false,
    testTimeout: 30_000,
    // postgres.js' Workers socket shim reports a socket it closed itself as an error after the client stopped listening: noise, never a failed query.
    onUnhandledError: (error) => !socketShimNoise(error),
  },
});

function socketShimNoise(error: { message?: unknown; stack?: unknown }): boolean {
  const message = typeof error.message === 'string' ? error.message : '';
  const stack = typeof error.stack === 'string' ? error.stack : '';
  return ['This socket has been closed.', 'Stream was cancelled.'].includes(message) && stack.includes('postgres/cf/polyfills.js');
}
