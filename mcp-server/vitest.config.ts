import { readFileSync } from 'node:fs';
import { cloudflareTest } from '@cloudflare/vitest-plugin';
import { defineConfig } from 'vitest/config';

// The tests run inside workerd, with the production configuration and a stand-in for the API behind the service binding.
export default defineConfig({
  plugins: [
    cloudflareTest({
      wrangler: { configPath: './wrangler.jsonc' },
      miniflare: {
        workers: [
          {
            name: 'unicou',
            modules: true,
            compatibilityDate: '2026-11-01',
            script: readFileSync(`${import.meta.dirname}/test/helpers/unicou-stub.mjs`, 'utf8'),
          },
        ],
      },
    }),
  ],
  test: { include: ['test/**/*.test.ts'], restoreMocks: true },
});
