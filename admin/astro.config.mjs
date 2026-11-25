// @ts-check
import { defineConfig } from 'astro/config';

// Served at <origin>/admin (docs/04-admin.md §5.1). Pure static output; all data comes from the API in the browser.
export default defineConfig({
  base: '/admin',
  output: 'static',
  trailingSlash: 'always',
  build: { format: 'directory' },
  devToolbar: { enabled: false },
});
