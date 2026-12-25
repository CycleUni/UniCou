import { html, raw } from 'hono/html';
import type { ConsentDescription } from '@cloudflare/workers-oauth-provider';
import { MCP_SCOPES, type McpKind, type McpScope } from '../../api/src/mcp/contract';
import { CONSENT, errorText, LINKS, ROLES, SCOPES, type Locale, type PageError } from './i18n';

const UNICOU_URL = 'https://unicou.app';

// The "Handout" look of the App (app/lib/core/theme/tokens.dart): paper, ink, 1px lines instead of shadows.
const CSS = `
:root{color-scheme:light dark;--paper:#F7F5F0;--card:#FFFFFF;--ink:#1F2933;--soft:#4A555F;--muted:#5C6770;--line:#D9D4CB;--strong:#948A76;--accent:#264A7A;--accent-ink:#1B3659;--accent-soft:#E6ECF4;--on-accent:#FFFFFF;--brick-soft:#FBEFE4;--on-brick:#7E3519}
@media (prefers-color-scheme:dark){:root{--paper:#181716;--card:#262421;--ink:#EDE8DE;--soft:#C4BDB0;--muted:#9B9488;--line:#3B382E;--strong:#787262;--accent:#8FB0E8;--accent-ink:#B5CBF0;--accent-soft:#1D2735;--on-accent:#181716;--brick-soft:#2E211A;--on-brick:#E8B79C}}
*{box-sizing:border-box}
body{margin:0;background:var(--paper);color:var(--ink);font:16px/1.6 system-ui,-apple-system,"PingFang TC","Microsoft JhengHei","Noto Sans TC",sans-serif;overflow-wrap:anywhere}
main{max-width:560px;margin:0 auto;padding:32px 16px 48px}
.brand{margin:0 0 24px;font-weight:600;color:var(--accent-ink)}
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
        <main>
          <p class="brand">UniCou</p>
          ${body}
        </main>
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
