import { defineConfig } from 'vitest/config';

// test/dist.test.ts reads what `astro build` wrote: `npm run check` builds first.
export default defineConfig({ test: { include: ['test/**/*.test.ts'], restoreMocks: true, unstubGlobals: true } });
