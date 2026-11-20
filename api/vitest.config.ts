import { cloudflareTest, readD1Migrations } from '@cloudflare/vitest-plugin';
import { defineConfig } from 'vitest/config';

// SDD §17.1: tests run inside workerd via Miniflare with ENVIRONMENT=test and a test-only SECRET_KEY.
const migrations = await readD1Migrations('src/db/migrations');

export default defineConfig({
  plugins: [
    cloudflareTest({
      wrangler: { configPath: './wrangler.jsonc' },
      miniflare: {
        bindings: {
          ENVIRONMENT: 'test',
          SECRET_KEY: 'test-secret-key-0123456789abcdef-0123456789abcdef',
          API_ORIGIN: 'http://localhost:8787',
          APP_ORIGINS: 'http://localhost:8080',
          WEB_AUTH_MODE: 'cookie',
          SMOKE_ENABLED: '0',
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
