# The status page as an Astro project

Design and plan in one file: small, and approved in conversation on 2026-12-27.

**Goal:** `/status/`, the last hand-written public page here, is built by an Astro project in `site/`. Address, copy and look stay the
same. (`/welcome/` moved to the help centre, UniCou-About.)

**Approach:** Astro builds static files; `scripts/build-site.sh` copies `site/dist/status` into `build/site`, and the same Worker serves
it as Static Assets. No SSR.

- Not chosen: moving `/status/` to UniCou-About too. No second toolchain here, and the page would outlive an outage of this Worker; the
  owner prefers to keep it with the product.
- Not part of it: the MCP consent and error pages (`mcp-server/src/pages.ts`) show per-request data under a nonce policy and stay in the
  Worker. `/auth/callback` is a redirect without a body.

## Constraints

- The page gets the App's policy, `script-src 'self'` without hashes: an inlined script would be blocked and the page would say
  "檢查中…" for ever. So `vite.build.assetsInlineLimit: 0` and `build.inlineStylesheets: 'never'`; a test reads the built page.
- Built files go to `/status/_astro/`: `app/web/sw.js` leaves `/status` alone but would intercept `/_astro/`.
- `site/shared/`, `site/templates/` and `site/well-known/` stay where they are; tests of other packages read them.

## Tasks

- [x] The page, its script in TypeScript, and tests: the states and the notice (jsdom), and what the build wrote.
- [x] `build-site.sh`, CI (`site` job, `bundle`), Dependabot, CLAUDE.md, README files, SDD.
- [x] Checks, and the page in a browser with the real headers.
