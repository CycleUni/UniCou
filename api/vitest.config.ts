import { cloudflareTest, readD1Migrations } from '@cloudflare/vitest-plugin';
import { defineConfig } from 'vitest/config';

// SDD §17.1: tests run inside workerd via Miniflare with ENVIRONMENT=test and a test-only SECRET_KEY.
const migrations = await readD1Migrations('src/db/migrations');

export default defineConfig({
  plugins: [
    cloudflareTest({
      wrangler: { configPath: './wrangler.jsonc' },
      miniflare: {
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
          SMOKE_ENABLED: '0',
          // Passkey enforcement has its own test (passkeys.test.ts); other admin tests sign in without one.
          ADMIN_PASSKEY_REQUIRED: '0',
          // Off in production; on here so the permission matrix sees the routes (slides.test.ts covers "0").
          SLIDES_ENABLED: '1',
          ORDERING_ENABLED: '1',
          DECISION_CARD_ENABLED: '1',
          APPLE_CLIENT_IDS: 'com.cycleuni.unicou,app.unicou.web',
          TURNSTILE_SITE_KEY: '1x00000000000000000000AA',
          TURNSTILE_SECRET: 'test-turnstile-secret',
          TEST_MIGRATIONS: migrations,
        },
      },
    }),
  ],
  test: {
    include: ['test/**/*.test.ts'],
    setupFiles: ['test/helpers/setup.ts'],
    testTimeout: 30_000,
  },
});
