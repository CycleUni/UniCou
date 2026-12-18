import { defineConfig } from 'vitest/config';

// The console's browser code (src/lib) runs in jsdom; the pages themselves are Astro and are covered by `astro check` + the build.
export default defineConfig({
  test: { environment: 'jsdom', include: ['test/**/*.test.ts'], restoreMocks: true, setupFiles: ['test/setup.ts'] },
});
