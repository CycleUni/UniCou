# UniCou public pages

Static files of the site that belong to neither the App nor the admin console. `scripts/build-site.sh` puts them into `build/site`.

| Path | What | Address |
| --- | --- | --- |
| `src/` | The service status page (Astro) | `/status/` |
| `shared/` | Its base styles and logo; the MCP sign-in pages are compared with them (`mcp-server/test/pages.test.ts`) | - |
| `templates/` | Question- and roster-import templates | `/templates/` |
| `well-known/` | Lets links open the installed App | `/.well-known/` |

The page about UniCou is in the help centre (UniCou-About), at `/about/welcome`.

```bash
npm ci
npm run dev      # http://localhost:4322/status/, with the API of `wrangler dev` on 8787
npm run check    # astro check, build, tests
```

The page gets the App's Content-Security-Policy, which allows no inline script or data: file. `astro preview` does not send it; to see the
page with it, build the whole site and run `wrangler dev` in `api/`.
