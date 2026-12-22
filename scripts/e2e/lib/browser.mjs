/** One signed-in person = one long-lived browser context (the refresh token rotates, so a session is never copied). */
import { mkdirSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { ACCOUNTS_FILE, BASE, E2E, OUT, ROOT } from './env.mjs';

// Playwright is no dependency of the App: `npm i --prefix <dir> playwright`, then E2E_PLAYWRIGHT_DIR=<dir>.
const playwright = createRequire(join(process.env.E2E_PLAYWRIGHT_DIR ?? E2E, 'package.json'))('playwright');

const arb = {
  zh: JSON.parse(readFileSync(join(ROOT, 'app/lib/l10n/app_zh.arb'), 'utf8')),
  en: JSON.parse(readFileSync(join(ROOT, 'app/lib/l10n/app_en.arb'), 'utf8')),
};
const { password, accounts } = JSON.parse(readFileSync(ACCOUNTS_FILE, 'utf8'));
const LOCAL = new URL(BASE).host;
/** Cloudflare's published always-pass test key needs no script of theirs: this stub answers with the dummy token. */
const TURNSTILE_STUB = `window.turnstile={render:(el,o)=>{setTimeout(()=>o.callback('XXXX.DUMMY.TOKEN.XXXX'),0);return 'w'},remove(){},reset(){}}`;

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
export async function until(what, fn, { timeout = 15_000, every = 150 } = {}) {
  const end = Date.now() + timeout;
  let last;
  for (;;) {
    try {
      const v = await fn();
      if (v) return v;
    } catch (e) {
      last = e;
    }
    if (Date.now() > end) throw new Error(`timed out waiting for ${what}${last ? ` (${last.message.split('\n')[0]})` : ''}`);
    await sleep(every);
  }
}

let browser;
export async function launch() {
  browser ??= await playwright.chromium.launch({ channel: 'chrome', headless: process.env.E2E_HEADED !== '1' });
  return browser;
}
export const closeBrowser = () => browser?.close();

const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

export class Person {
  static async open(who, { lang = 'zh', size = [1280, 900], dark = false, signIn = true } = {}) {
    const p = new Person();
    Object.assign(p, { who, lang, requests: [], problems: [], external: [], fault: null });
    const context = await (
      await launch()
    ).newContext({
      baseURL: BASE,
      viewport: { width: size[0], height: size[1] },
      locale: lang === 'en' ? 'en-US' : 'zh-TW',
      timezoneId: 'Asia/Taipei',
      colorScheme: dark ? 'dark' : 'light',
      serviceWorkers: 'block',
      permissions: ['clipboard-read', 'clipboard-write'],
    });
    p.context = context;
    await context.addInitScript((pref) => {
      if (localStorage.getItem('flutter.uc_language') === null) localStorage.setItem('flutter.uc_language', JSON.stringify(pref));
    }, lang === 'en' ? 'en' : 'zhTw');
    // Nothing leaves this machine.
    await context.route('**/*', async (route) => {
      const url = new URL(route.request().url());
      if (url.protocol === 'blob:' || url.protocol === 'data:') return route.continue();
      if (url.host === 'challenges.cloudflare.com') return route.fulfill({ contentType: 'text/javascript', body: TURNSTILE_STUB });
      if (url.host !== LOCAL) {
        p.external.push(url.href);
        return route.abort();
      }
      if (p.fault && url.pathname.startsWith('/api/v1/') && p.fault.match(route.request().method(), url.pathname)) {
        if (p.fault.kind === 'abort') return route.abort('connectionfailed');
        return route.fulfill({
          status: p.fault.status ?? 500,
          contentType: 'application/json',
          body: JSON.stringify({ error: { code: 'common.errInternal', message: 'injected' } }),
        });
      }
      return route.continue();
    });
    p.page = await context.newPage();
    p.page.on('request', (r) => {
      const u = new URL(r.url());
      if (u.pathname.startsWith('/api/')) p.requests.push({ t: Date.now(), key: `${r.method()} ${u.pathname}`, q: u.search });
    });
    p.page.on('websocket', (ws) => {
      if (!/\/courses\//.test(ws.url())) return;
      ws.on('framereceived', ({ payload }) => {
        if (p.recorded && typeof payload === 'string' && payload.includes('"snapshot"')) p.recorded.snapshot = JSON.parse(payload).data;
      });
    });
    p.page.on('response', (r) => {
      const path = new URL(r.url()).pathname;
      if (p.recorded && r.request().method() === 'GET' && r.status() === 200 && path.startsWith('/api/v1/'))
        r.json().then(
          (j) => (p.recorded.routes[`GET ${path.slice(7)}`] ??= j),
          () => {},
        );
      if (r.status() >= 400 && !p.fault) p.problems.push(`HTTP ${r.status()} ${r.request().method()} ${new URL(r.url()).pathname}`);
    });
    p.page.on('console', (m) => {
      if (m.type() !== 'error' || p.fault || /Failed to load resource/.test(m.text())) return;
      // Flutter engine: the page gets the browser's focus before its first layout (FocusTraversalPolicy._findInitialFocus
      // reads a size that is not there yet). Once per page load, before anything is shown, and without effect.
      if (p.loading && /RenderBox was not laid out|^at M /.test(m.text())) return;
      p.problems.push(`console: ${m.text().slice(0, 300)}`);
    });
    p.page.on('pageerror', (e) => p.problems.push(`pageerror: ${String(e).slice(0, 300)}`));
    await p.load('/');
    if (signIn) await p.signIn();
    return p;
  }

  // ── text ──
  /** The App's own string for an ARB key, in this person's language, with {placeholders} filled in. */
  t(key, args = {}) {
    const s = arb[this.lang][key];
    if (s === undefined) throw new Error(`no ARB key ${key}`);
    return s.replace(/\{(\w+)\}/g, (m, k) => (k in args ? String(args[k]) : m));
  }

  // ── pages ──
  async load(path) {
    this.loading = true;
    await this.page.goto(path, { waitUntil: 'domcontentloaded' });
    await this.semantics();
    this.loading = false;
  }

  /** Flutter draws on a canvas; its accessibility tree (flt-semantics) is what the tests read and click. */
  async semantics() {
    await until('Flutter semantics', () =>
      this.page.evaluate(() => {
        if (document.querySelector('flt-semantics-host flt-semantics')) return true;
        document.querySelector('flt-semantics-placeholder')?.click();
        return false;
      }),
      { timeout: 60_000 },
    );
  }

  /** In-app navigation: no reload, so it costs what a person's tap costs. */
  async go(path) {
    await this.page.evaluate((p) => {
      history.pushState(null, '', p);
      dispatchEvent(new PopStateEvent('popstate', { state: null }));
    }, path);
    await until(`path ${path}`, () => this.path() === new URL(path, BASE).pathname, { timeout: 8000 });
    await this.settle();
  }
  path() {
    return new URL(this.page.url()).pathname;
  }

  /** Until the semantics tree stops changing and shows no spinner. */
  async settle(quiet = 500, timeout = 8000) {
    const end = Date.now() + timeout;
    let last = '';
    let since = Date.now();
    while (Date.now() < end) {
      const now = await this.text();
      if (now !== last) {
        last = now;
        since = Date.now();
      } else if (Date.now() - since >= quiet) return;
      await sleep(100);
    }
  }

  /** Everything the page says, one semantics node a line. */
  text() {
    return this.page.evaluate(() => {
      const out = [];
      for (const e of document.querySelectorAll('flt-semantics-host *')) {
        const s = e.getAttribute('aria-label') || e.value || (e.children.length === 0 ? e.textContent : '');
        if (s) out.push(s);
      }
      return out.join('\n');
    });
  }

  // ── locators ──
  /** [what]: text or RegExp; a string matches the whole label or one line of it. */
  node(what, { role, nth = 0, exact = true } = {}) {
    const re = what instanceof RegExp ? what : exact ? new RegExp(`(^|\\n)\\s*${esc(what)}\\s*(\\n|$)`) : new RegExp(esc(what));
    const host = this.page.locator('flt-semantics-host');
    if (role) return host.getByRole(role, { name: re }).nth(nth);
    return host.getByLabel(re).or(host.getByRole('button', { name: re })).or(host.getByText(re)).nth(nth);
  }
  async see(what, opts = {}) {
    await until(`"${what}" on ${this.path()} (${this.who})`, () => this.node(what, opts).count(), { timeout: opts.timeout ?? 15_000 });
    return this.node(what, opts);
  }
  async gone(what, opts = {}) {
    await until(`"${what}" to go (${this.who})`, async () => (await this.node(what, opts).count()) === 0, { timeout: opts.timeout ?? 15_000 });
  }

  /** Scrolls until the node exists and is on screen: lazy lists have no semantics for what is far below. */
  async reveal(what, opts = {}) {
    const { width, height } = this.page.viewportSize();
    const inView = async () => {
      const n = this.node(what, opts);
      if (!(await n.count())) return false;
      const b = await n.boundingBox();
      return b && b.height > 0 && b.y + b.height / 2 > 8 && b.y + Math.min(b.height / 2, 40) < height - 8 ? b : false;
    };
    const first = await until(`"${what}" in view`, inView, { timeout: opts.wait ?? 4000 }).catch(() => null);
    if (first) return first;
    const [x, y] = opts.at ?? [width / 2, height / 2];
    await this.page.mouse.move(x, y);
    for (const dy of [1, -1]) {
      let same = 0;
      let before = '';
      for (let i = 0; i < 40 && same < 3; i++) {
        await this.page.mouse.wheel(0, dy * height * 0.45);
        await sleep(200);
        const b = await inView();
        if (b) {
          await sleep(200);
          return (await inView()) || b;
        }
        const now = await this.text();
        same = now === before ? same + 1 : 0;
        before = now;
      }
    }
    throw new Error(`"${what}" not found on ${this.path()} (${this.who})`);
  }

  /** A real pointer click in the middle of the node, as a person does it. */
  async tap(what, opts = {}) {
    const b = await this.reveal(what, opts);
    await this.page.mouse.click(b.x + b.width / 2, b.y + b.height / 2);
    await sleep(opts.after ?? 250);
  }
  button(what, opts = {}) {
    return this.tap(what, { role: 'button', ...opts });
  }

  /** Types into the field with this label (or the nth field); asserts that the App's input element took it. */
  async type(label, value, { nth = 0, clear = true } = {}) {
    const host = this.page.locator('flt-semantics-host');
    const field =
      label === null
        ? host.locator('input, textarea').nth(nth)
        : host.getByRole('textbox', { name: label instanceof RegExp ? label : new RegExp(esc(label)) }).nth(nth);
    await until(`field ${label ?? `#${nth}`} on ${this.path()}`, () => field.count());
    await field.scrollIntoViewIfNeeded().catch(() => {});
    const b = await field.boundingBox();
    await this.page.mouse.click(b.x + Math.min(b.width / 2, 60), b.y + b.height / 2);
    await sleep(150);
    if (clear) {
      await this.page.keyboard.press('ControlOrMeta+a');
      await this.page.keyboard.press('Delete');
    }
    await this.page.keyboard.type(String(value), { delay: 5 });
    await until(`field ${label ?? `#${nth}`} = ${value}`, async () => (await field.inputValue()) === String(value), { timeout: 4000 });
  }

  // ── session ──
  async signIn() {
    await this.see(this.t('loginTitle'), { timeout: 30_000 });
    await this.type(null, accounts[this.who], { nth: 0 });
    await this.type(null, password, { nth: 1 });
    await this.page.keyboard.press('Enter');
    await until(`${this.who} signed in`, () => this.path() === '/home', { timeout: 20_000 });
    await this.settle();
  }

  /** The API as this person: fixtures only (the journeys go through the UI). */
  async api(method, path, body, headers = {}, tries = 4) {
    const r = await this.page.evaluate(
      async ([m, p, b, h]) => {
        const csrf = {};
        const res = await fetch(`/api/v1${p}`, {
          method: m,
          headers: { ...(b === undefined ? {} : { 'Content-Type': 'application/json' }), ...csrf, ...h },
          body: b === undefined ? undefined : JSON.stringify(b),
        });
        const text = await res.text();
        let json = null;
        try {
          json = JSON.parse(text);
        } catch {
          // not JSON
        }
        return { status: res.status, json, text: text.slice(0, 500) };
      },
      [method, path, body, headers],
    );
    // A busy machine: Postgres did not answer in time and nothing was written.
    if (r.status === 503 && tries > 1) {
      await sleep(3000);
      return this.api(method, path, body, headers, tries - 1);
    }
    if (r.status >= 400) throw new Error(`${method} ${path} → ${r.status} ${r.text}`);
    return r.json;
  }

  async shot(name) {
    const file = join(OUT, `${name}.png`);
    mkdirSync(join(file, '..'), { recursive: true });
    await this.page.screenshot({ path: file });
    return file;
  }

  /** Method + path called more than [max] times within [windowMs]. */
  repeats(since = 0, max = 3, windowMs = 10_000) {
    const by = new Map();
    for (const r of this.requests) if (r.t >= since) by.set(r.key, [...(by.get(r.key) ?? []), r.t]);
    const out = [];
    for (const [key, ts] of by) {
      let most = 0;
      for (let i = 0, j = 0; i < ts.length; i++) {
        while (ts[i] - ts[j] > windowMs) j++;
        most = Math.max(most, i - j + 1);
      }
      if (most > max) out.push({ key, most, total: ts.length });
    }
    return out;
  }
  close() {
    return this.context.close();
  }
}
