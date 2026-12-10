// @ts-check
import { defineConfig } from 'astro/config';

// Served at <origin>/admin (docs/04-admin.md §5.1). Pure static output, written to dist/admin so the Worker's asset paths
// (it matches the request path, no prefix stripping) line up with the /admin route; all data comes from the API in the browser.
export default defineConfig({
  base: '/admin',
  output: 'static',
  trailingSlash: 'always',
  outDir: './dist/admin',
  // 'never': every stylesheet is a file, so the CSP style-src needs no 'unsafe-inline'.
  build: { format: 'directory', inlineStylesheets: 'never' },
  devToolbar: { enabled: false },
});
