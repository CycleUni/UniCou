/**
 * The account page (/me) as a phone user has it: accessibility tree off, touch input, optionally the JavaScript build (the
 * browsers without WasmGC) and the service worker. Opens every item, goes back both ways, and looks at the pixels: a page
 * drawn in one colour is a blank page.
 *
 *   node scripts/e2e/account.mjs [--js] [--sw] [--dark] [--who teacher] [--lang en] [--site <app/build/web of another version>]
 */
import { existsSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { closeBrowser, launch, Person, sleep, until } from './lib/browser.mjs';
import { BASE, OUT } from './lib/env.mjs';

const has = (n) => process.argv.includes(`--${n}`);
const arg = (n, d) => (has(n) ? process.argv[process.argv.indexOf(`--${n}`) + 1] : d);
const js = has('js');
const [who, lang] = [arg('who', 'student'), arg('lang', 'zh')];
const size = { width: 390, height: 844 };
const KEYS = ['profileTitle', 'privacyTitle', 'securityTitle', 'schoolTitle', 'myPeriodsTitle', 'notifyTitle', 'calendarFeedTitle', 'languageTitle', 'appearanceTitle'];
const PATHS = ['profile', 'privacy', 'security', 'school', 'periods', 'notifications', 'calendar', 'language', 'appearance'];

const failures = [];
try {
  // Where the rows are, read once with the accessibility tree on.
  const p = await Person.open(who, { lang, size: [size.width, size.height], dark: has('dark') });
  await p.go('/me');
  const rows = [];
  for (const [i, key] of KEYS.entries()) {
    const b = await p.node(p.t(key)).boundingBox();
    rows.push({ path: PATHS[i], y: Math.min(b.y + b.height / 2, 748) }); // above the navigation bar
  }
  const state = await p.context.storageState();
  await p.close();

  // The same session (the first context is gone, so the rotating refresh token has one holder).
  const context = await (
    await launch()
  ).newContext({
    baseURL: BASE,
    storageState: state,
    viewport: size,
    deviceScaleFactor: 2,
    isMobile: true,
    hasTouch: true,
    locale: lang === 'en' ? 'en-US' : 'zh-TW',
    timezoneId: 'Asia/Taipei',
    colorScheme: has('dark') ? 'dark' : 'light',
    serviceWorkers: has('sw') ? 'allow' : 'block',
    userAgent: 'Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36',
  });
  // No WasmGC → the loader takes main.dart.js, as an older phone does.
  if (js) await context.addInitScript(() => (WebAssembly.validate = () => false));
  // Another build's files in place of the served ones (to compare versions; not together with --sw).
  const site = arg('site');
  if (site)
    await context.route(`${BASE}/**`, (route) => {
      const file = join(site, new URL(route.request().url()).pathname);
      if (/^\/api\//.test(new URL(route.request().url()).pathname)) return route.continue();
      return route.fulfill({ path: existsSync(file) && statSync(file).isFile() ? file : join(site, 'index.html') });
    });
  const page = await context.newPage();
  const errors = [];
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text().slice(0, 400)));
  page.on('pageerror', (e) => errors.push(String(e).slice(0, 400)));
  const scripts = [];
  page.on('request', (r) => /main\.dart|part\.js/.test(r.url()) && scripts.push(new URL(r.url()).pathname));
  const looker = await context.newPage();
  await looker.goto('about:blank');
  /** Number of colours in the part between the title bar and the navigation bar. */
  const colours = async (name) => {
    const png = await page.screenshot({ path: join(OUT, `account/${js ? 'js' : 'wasm'}-${name}.png`) });
    return looker.evaluate(async (b64) => {
      const img = new Image();
      img.src = `data:image/png;base64,${b64}`;
      await img.decode();
      const c = new OffscreenCanvas(img.width, img.height).getContext('2d');
      c.drawImage(img, 0, 0);
      const top = Math.round(img.height * 0.08);
      const d = c.getImageData(0, top, img.width, Math.round(img.height * 0.75)).data;
      const seen = new Set();
      for (let i = 0; i < d.length; i += 4) seen.add((d[i] << 16) | (d[i + 1] << 8) | d[i + 2]);
      return seen.size;
    }, png.toString('base64'));
  };
  const path = () => new URL(page.url()).pathname;
  const check = async (name, want) => {
    const n = await colours(name);
    const ok = n > 20 && path() === want;
    if (!ok) failures.push(`${name}: ${n} colours at ${path()} (expected ${want})`);
    console.log(`${ok ? 'ok   ' : 'BLANK'} ${name} ${path()} ${n} colours`);
  };
  await page.bringToFront();
  await page.goto('/me');
  await until('first frame', async () => !(await page.locator('#splash').count()), { timeout: 60_000 });
  await sleep(2500);
  await check('me', '/me');
  for (const back of ['browser', 'button'])
    for (const r of rows) {
      await page.touchscreen.tap(150, r.y);
      await sleep(1100);
      await check(`${back}-${r.path}`, `/me/${r.path}`);
      if (back === 'browser') await page.goBack();
      else await page.touchscreen.tap(28, 28);
      await sleep(1100);
      await check(`${back}-${r.path}-back`, '/me');
    }
  await page.reload();
  await sleep(6000);
  await check('reload', '/me');
  console.log(`code: ${[...new Set(scripts)].join(' ')}`);
  for (const e of new Set(errors)) console.log(`console: ${e}`);
} finally {
  await closeBrowser();
}
console.log(failures.length ? `${failures.length} blank or wrong pages\n${failures.join('\n')}` : 'no blank page');
process.exitCode = failures.length ? 1 : 0;
