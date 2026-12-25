import { html, raw } from 'hono/html';
import type { ConsentDescription } from '@cloudflare/workers-oauth-provider';
import { MCP_SCOPES, type McpKind, type McpScope } from '../../api/src/mcp/contract';
import { CONSENT, errorText, LINKS, ROLES, SCOPES, type Locale, type PageError } from './i18n';

const UNICOU_URL = 'https://unicou.app';

// The "Handout" look of the App (app/lib/core/theme/tokens.dart): paper, ink, 1px lines instead of shadows.
const CSS = `
:root{color-scheme:light dark;--paper:#F7F5F0;--card:#FFFFFF;--ink:#1F2933;--soft:#4A555F;--muted:#5C6770;--line:#D9D4CB;--strong:#948A76;--accent:#264A7A;--accent-soft:#E6ECF4;--on-accent:#FFFFFF;--brick-soft:#FBEFE4;--on-brick:#7E3519;--mark:#264A7A;--spine:#C9693E}
@media (prefers-color-scheme:dark){:root{--paper:#181716;--card:#262421;--ink:#EDE8DE;--soft:#C4BDB0;--muted:#9B9488;--line:#3B382E;--strong:#787262;--accent:#8FB0E8;--accent-soft:#1D2735;--on-accent:#181716;--brick-soft:#2E211A;--on-brick:#E8B79C;--mark:#EDE8DE;--spine:#E08A5F}}
*{box-sizing:border-box}
body{margin:0;background:var(--paper);color:var(--ink);font:16px/1.6 system-ui,-apple-system,"PingFang TC","Microsoft JhengHei","Noto Sans TC",sans-serif;overflow-wrap:anywhere}
main{max-width:560px;margin:0 auto;padding:32px 16px 48px}
.brand{display:block;height:25px;width:auto;margin:0 0 24px}
.brand .mark{fill:var(--mark)}
.brand .spine{fill:var(--spine)}
.brand .word{fill:var(--ink)}
h1{margin:0 0 20px;font-size:24px;line-height:1.35}
h2,legend{margin:0;padding:0;font-size:16px;font-weight:600}
h2{margin:0 0 12px}
p{margin:0 0 16px}
dl,fieldset{margin:0 0 20px;padding:0;border:1px solid var(--line);border-radius:8px;background:var(--card)}
dl>div{padding:12px 16px}
dl>div+div,.scope{border-top:1px solid var(--line)}
dt{font-size:14px;color:var(--muted)}
dd{margin:0}
fieldset{min-width:0}
legend{float:left;width:100%;padding:12px 16px}
.scope{clear:both;display:flex;gap:12px;padding:12px 16px;cursor:pointer}
.scope input{flex:none;width:20px;height:20px;margin:3px 0 0;accent-color:var(--accent)}
.scope span{display:block}
.name{font-weight:600}
.scope .name .hint{display:inline;font-weight:400}
.note{clear:both;margin:0;padding:0 16px 12px;font-size:14px;color:var(--soft)}
.detail{font-size:14px;color:var(--soft)}
.tag{font-size:14px;color:var(--on-brick)}
.hint{font-size:14px;color:var(--muted)}
.warn{padding:12px 16px;border-radius:8px;background:var(--brick-soft);color:var(--on-brick)}
.actions{display:flex;flex-wrap:wrap;gap:12px}
button,.button{display:inline-flex;align-items:center;justify-content:center;min-height:48px;padding:8px 20px;border:1px solid var(--strong);border-radius:8px;background:transparent;color:var(--ink);font:inherit;font-weight:600;text-decoration:none;cursor:pointer}
.primary{border-color:var(--accent);background:var(--accent);color:var(--on-accent)}
:focus-visible{outline:3px solid var(--accent);outline-offset:2px}
`;

// The App's UniCouLogo (app/lib/shared/brand/unicou_mark.dart). Inline, so the policy below needs no image or font source. The word is
// the outlined one of app/assets/brand/lockup_horizontal.svg; the box is cropped to the art, so the mark lines up with the text.
// The public pages have the same logo and colours in site/shared/; test/pages.test.ts compares them.
const MARK =
  'M28 34 A8 8 0 0 1 36 26 H42 A8 8 0 0 1 50 34 V62 A10 10 0 0 0 70 62 V34 A8 8 0 0 1 78 26 H84 A8 8 0 0 1 92 34 V62 A32 32 0 0 1 28 62 Z';
const WORD =
  'M177.34 38.02 184.83 38.91 184.96 63.36C185.09 75.14 180.86 79.87 172.99 79.87C165.57 79.87 161.47 75.58 161.47 63.81V57.66C161.47 51.26 161.47 44.93 161.54 38.59L167.94 38.02V35.9H146.5V38.02L152.19 38.53C152.38 44.93 152.38 51.33 152.38 57.66V64.77C152.38 79.3 159.68 84.54 170.37 84.54C181.44 84.54 187.52 78.02 187.65 63.87L187.84 38.91L194.3 38.02V35.9H177.34Z M225.15 83.33H238.34V81.41L234.11 81.02C233.98 77.38 233.92 72 233.92 68.29V60.22C233.92 51.78 230.08 48 224.19 48C219.97 48 216.19 49.66 211.9 54.53L211.52 48.64L210.69 48.13L198.14 51.65V53.18L203.14 53.63C203.33 56.77 203.39 59.26 203.39 63.49V68.29C203.39 71.81 203.33 77.31 203.26 80.96L198.66 81.41V83.33H216.26V81.41L212.16 81.02L212.03 68.29V56.64C215.23 53.63 218.24 52.35 220.42 52.35C223.68 52.35 225.34 54.27 225.34 59.65V68.29L225.22 80.96L220.74 81.41V83.33Z M251.39 41.41C254.08 41.41 256.26 39.49 256.26 36.67C256.26 34.05 254.08 32.06 251.39 32.06C248.7 32.06 246.53 34.05 246.53 36.67C246.53 39.49 248.7 41.41 251.39 41.41ZM247.23 83.33H260.42V81.41L256.13 81.02C256.06 77.31 256 71.81 256 68.29V58.5L256.26 48.64L255.42 48.13L242.18 51.52V53.06L247.23 53.5C247.36 56.58 247.42 59.33 247.42 63.62V68.29L247.3 80.96L242.69 81.41V83.33Z M290.37 84.54C296.06 84.54 300.61 83.2 304.64 80.83L304.51 69.76H300.99L298.11 80.96C296.13 81.79 294.14 82.11 291.9 82.11C282.3 82.11 275.14 74.94 275.14 59.65C275.14 44.48 282.3 37.12 291.84 37.12C293.95 37.12 295.81 37.44 297.6 38.08L300.54 49.54H304L304.13 38.34C300.03 35.97 296.13 34.75 290.37 34.75C276.54 34.75 265.6 43.52 265.6 59.97C265.6 76.22 276.22 84.54 290.37 84.54Z M327.36 84.35C337.47 84.35 344.77 77.57 344.77 66.05C344.77 54.59 336.83 48 327.36 48C317.95 48 310.02 54.66 310.02 66.05C310.02 77.44 317.18 84.35 327.36 84.35ZM327.36 82.24C322.18 82.24 319.17 76.93 319.17 66.18C319.17 55.36 322.18 50.18 327.36 50.18C332.54 50.18 335.55 55.36 335.55 66.18C335.55 76.93 332.54 82.24 327.36 82.24Z M376 84.1 388.67 83.39V81.54L384.32 81.09V58.43L384.58 49.09L383.87 48.45L371.26 50.24V51.78L375.87 52.48L375.62 75.65C373.38 78.02 370.75 79.49 367.94 79.49C364.42 79.49 362.37 77.63 362.37 71.94V58.43L362.69 49.09L361.92 48.45L349.12 50.05V51.71L353.86 52.54L353.66 71.3C353.6 80.96 357.38 84.35 363.71 84.35C368.64 84.35 372.61 81.73 375.68 77.82Z';
const LOGO = `<svg class="brand" viewBox="28 26 364 68" role="img" aria-label="UniCou"><clipPath id="u"><path d="${MARK}"/></clipPath><path class="mark" d="${MARK}"/><rect class="spine" x="20" y="20" width="19" height="90" clip-path="url(#u)"/><path class="word" d="${WORD}"/></svg>`;

/**
 * A page. `headers` are the OAuth library's (cookies, no-store): the Headers object itself, because a plain object would merge
 * two Set-Cookie headers into one.
 */
async function page(
  locale: Locale,
  title: string,
  body: ReturnType<typeof html>,
  status: number,
  headers = new Headers(),
): Promise<Response> {
  const nonce = crypto.randomUUID();
  headers.set('Content-Type', 'text/html; charset=utf-8');
  headers.set('Cache-Control', 'no-store');
  headers.set('X-Frame-Options', 'DENY');
  // No form-action: browsers apply it to the redirects after a post too, and those go to CycleUni or to wherever the AI app takes
  // its answer (a custom scheme, a loopback port, a page that redirects again). The form only ever posts to this page.
  headers.set('Content-Security-Policy', `default-src 'none'; style-src 'nonce-${nonce}'; base-uri 'none'; frame-ancestors 'none'`);
  const document = html`<!doctype html>
    <html lang="${locale}">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="robots" content="noindex" />
        <title>${title} - UniCou</title>
        <style nonce="${nonce}">
          ${raw(CSS)}
        </style>
      </head>
      <body>
        <main>${raw(LOGO)} ${body}</main>
      </body>
    </html>`;
  return new Response((await document).toString(), { status, headers });
}

/** Clients write their own name: no control or text-direction characters, and not a whole paragraph. */
export function plainName(name: string): string {
  const clean = name
    .replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  return clean.length > 80 ? `${clean.slice(0, 79)}…` : clean || '?';
}

/** `https` hosts by name; anything else with its scheme, since cursor://x and https://x are different places. */
function destination(about: ConsentDescription): string {
  const { protocol } = new URL(about.redirectUri);
  return protocol === 'https:' ? about.redirectHost : `${protocol}//${about.redirectHost.replace(/^.*:\/*/, '')}`;
}

/** Ticked beforehand when the tool asks for them: they read what is the person's own, or make drafts nobody else sees. */
const MAY_BE_TICKED: readonly McpScope[] = ['student:records', 'student:plan', 'teacher:students', 'teacher:draft'];

export function consentPage(p: {
  locale: Locale;
  /** The roles of the person: only their scopes are offered. */
  kinds: readonly McpKind[];
  /** The name of the account that signed in. */
  account: string;
  about: ConsentDescription;
  requested: readonly string[];
  handle: string;
  headers: Headers;
}): Promise<Response> {
  const { locale, kinds, about } = p;
  const t = CONSENT[locale];
  const app = plainName(about.clientName);
  const fill = (text: string) => text.split('{app}').join(app);

  const onlyAdmin = kinds.every((kind) => kind === 'me' || kind === 'admin');
  const groups = kinds.map((kind) => {
    const scopes = MCP_SCOPES[kind].map((scope, i) => {
      const { label, detail, students } = SCOPES[scope];
      const asked = p.requested.includes(scope);
      // What a role is good for comes with the role. An administrator who is something else too decides about that part.
      const required = i === 0 && kind !== 'me' && (kind !== 'admin' || onlyAdmin);
      // The others are never ticked for the person, only pointed out.
      const careful = !required && !MAY_BE_TICKED.includes(scope);
      const checked = required || (asked && !careful);
      return html`<label class="scope">
        <input type="checkbox" name="scope" value="${scope}" ${checked ? raw('checked') : ''} ${required ? raw('disabled') : ''} />
        <span>
          <span class="name">${label[locale]}${required ? html` <span class="hint">(${t.required})</span>` : ''}</span>
          <span class="detail">${detail[locale]}</span>
          ${students ? html`<span class="tag">${t.personal}</span>` : ''}
          ${careful && asked ? html`<span class="tag">${t.requested}</span>` : ''}
        </span>
      </label>`;
    });
    return html`<fieldset>
      <legend>${ROLES[kind][locale]}</legend>
      ${kind === 'admin' ? html`<p class="note">${t.admin}</p>` : ''} ${scopes}
    </fieldset>`;
  });

  const body = html`<h1>${fill(t.heading)}</h1>
    <dl>
      <div>
        <dt>${t.app}</dt>
        <dd>${app}</dd>
        <dd class="hint">${about.clientDomain ? `${about.clientDomain} (${t.verified})` : t.unverified}</dd>
      </div>
      <div>
        <dt>${t.account}</dt>
        <dd>${plainName(p.account)}</dd>
      </div>
      <div>
        <dt>${t.returns}</dt>
        <dd>${destination(about)}</dd>
      </div>
    </dl>
    ${about.redirectIsLoopback ? html`<p class="warn">${t.loopback}</p>` : ''}
    <form method="post" action="/mcp/authorize">
      <input type="hidden" name="handle" value="${p.handle}" />
      <h2>${t.scopes}</h2>
      ${groups}
      <p>${fill(t.notice)}</p>
      <div class="actions">
        <button class="primary" type="submit" name="action" value="approve">${t.approve}</button>
        <button type="submit" name="action" value="deny">${t.deny}</button>
      </div>
    </form>`;
  return page(locale, t.title, body, 200, p.headers);
}

/** `back`: where the AI app takes its answer, carrying access_denied, when it is known and safe to go there. */
export function errorPage(
  locale: Locale,
  code: PageError,
  status: number,
  extra: { back?: string; headers?: Headers } = {},
): Promise<Response> {
  const { title, body } = errorText(code, locale);
  const terms = code === 'terms_required';
  const content = html`<h1>${title}</h1>
    <p>${body}</p>
    <div class="actions">
      ${terms ? html`<a class="button primary" href="${UNICOU_URL}">${LINKS.unicou[locale]}</a>` : ''}
      ${extra.back ? html`<a class="button" href="${extra.back}">${LINKS.back[locale]}</a>` : ''}
    </div>`;
  return page(locale, title, content, status, extra.headers);
}
