// @ts-check
import { defineConfig } from 'astro/config';

// Static pages at the root of the site, next to the App (scripts/build-site.sh copies dist/status). They get the App's headers
// (app/tool/gen_headers.dart).
export default defineConfig({
  output: 'static',
  trailingSlash: 'always',
  build: {
    format: 'directory',
    inlineStylesheets: 'never',
    // Not the default /_astro/: the App's service worker (app/web/sw.js) leaves /status alone, but would answer for that.
    assets: 'status/_astro',
  },
  vite: {
    // Every script is a file: the policy has no 'unsafe-inline' and no hashes, so a small one put into the page would not run.
    build: { assetsInlineLimit: 0 },
    // `npm run dev`: the API of `wrangler dev`.
    server: { proxy: { '/api': 'http://localhost:8787' } },
  },
  devToolbar: { enabled: false },
});
