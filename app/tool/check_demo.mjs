// Opens every page of the built demo (build/demo, tool/build_demo.sh) in Chrome, served as the site serves it, and fails
// when it asks for anything outside /demo/, opens a socket or a window by itself, breaks its Content-Security-Policy,
// logs an error, or touches this origin's localStorage (the real App's, SDD §22.79).
//
//   PLAYWRIGHT=/path/to/folder-with-node_modules node tool/check_demo.mjs [--shots <dir>]
//
// Each language and side is walked twice: once with the site's headers, once without the policy, so that a request the
// policy would have stopped is seen as a request.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import { createRequire } from 'node:module';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const app = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const { chromium } = createRequire(path.join(process.env.PLAYWRIGHT ?? app, '/'))('playwright');
const pages = JSON.parse(fs.readFileSync(path.join(app, 'test/demo/pages.json'), 'utf8'));
const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json', '.png': 'image/png', '.csv': 'text/csv' };
const shots = process.argv.includes('--shots') ? process.argv[process.argv.indexOf('--shots') + 1] : null;

let rules = [];
/** Cloudflare's _headers: every matching rule applies in order; `! Name` removes, a repeated name is joined. */
function headersOf(url) {
  const out = {};
  for (const { pattern, lines } of rules) {
    if (!pattern.test(url)) continue;
    for (const l of lines) {
      if (l.startsWith('! ')) delete out[l.slice(2).toLowerCase()];
      else {
        const at = l.indexOf(':');
        const name = l.slice(0, at).toLowerCase();
        out[name] = out[name] ? `${out[name]}, ${l.slice(at + 1).trim()}` : l.slice(at + 1).trim();
      }
    }
  }
  return out;
}
function parse(text) {
  rules = [];
  for (const raw of text.split('\n')) {
    if (!raw.trim()) continue;
    if (!raw.startsWith(' ')) rules.push({ pattern: new RegExp(`^${raw.trim().replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '.*')}$`), lines: [] });
    else rules.at(-1).lines.push(raw.trim());
  }
}

const problems = [];
const served = new Map();
const server = http.createServer((q, r) => {
  const url = new URL(q.url, 'http://x').pathname;
  let file = path.join(app, 'build', decodeURIComponent(url));
  if (url.endsWith('/')) file = path.join(file, 'index.html');
  if (!url.startsWith('/demo/') || !fs.existsSync(file)) {
    // The site answers an unknown path with the App's page: a missing file would go unnoticed there.
    problems.push(`the server was asked for ${q.url}`);
    r.writeHead(404);
    return r.end();
  }
  const body = fs.readFileSync(file);
  served.set(url, body.length);
  r.writeHead(200, { 'content-type': types[path.extname(file)] ?? 'application/octet-stream', ...headersOf(url) });
  r.end(body);
});
await new Promise((done) => server.listen(0, '127.0.0.1', done));
const origin = `http://127.0.0.1:${server.address().port}`;
const tmp = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'demo-headers-')), 'h');
execFileSync('dart', ['run', 'tool/gen_headers.dart', '--demo', '--out', tmp, '--origin', origin], { cwd: app });
parse(fs.readFileSync(tmp, 'utf8'));

const browser = await chromium.launch({ channel: 'chrome' });
let visits = 0;
let requests = 0;
for (const policy of [true, false]) {
  for (const [lang, as] of [['zh', 'teacher'], ['en', 'teacher'], ['zh', 'student'], ['en', 'student']]) {
    const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, bypassCSP: !policy });
    // What the real App keeps on this origin.
    await context.addInitScript(() => {
      if (!localStorage.length) localStorage.setItem('flutter.uc_language', '"en"');
      document.addEventListener('securitypolicyviolation', (e) => console.error(`CSP ${e.violatedDirective} ${e.blockedURI}`));
    });
    const page = await context.newPage();
    let at = 'start';
    const bad = (what) => problems.push(`${policy ? '' : 'no policy, '}${lang} ${as} ${at}: ${what}`);
    context.on('request', (q) => {
      requests++;
      const u = q.url();
      if (!u.startsWith(`${origin}/demo/`) && !u.startsWith('blob:') && !u.startsWith('data:')) bad(`request ${q.method()} ${u}`);
    });
    page.on('websocket', (w) => bad(`socket ${w.url()}`));
    page.on('popup', (w) => bad(`window ${w.url()}`));
    page.on('pageerror', (e) => bad(`uncaught ${e.message}`));
    page.on('console', (m) => m.type() === 'error' && bad(`console ${m.text().slice(0, 300)}`));
    await page.goto(`${origin}/demo/?lang=${lang}${as === 'student' ? '&as=student' : ''}#/home`);
    await page.waitForSelector('#splash', { state: 'detached', timeout: 60000 });
    for (const p of [...pages.both, ...pages[as]]) {
      // By way of Home, as the Dart walk: two pages of one route in a row keep the first one's state.
      await page.evaluate(() => (location.hash = '#/home'));
      await page.waitForTimeout(350);
      at = p;
      await page.evaluate((h) => (location.hash = h), `#${p}`);
      await page.waitForTimeout(policy ? 500 : 350);
      visits++;
      if (shots && policy) await page.screenshot({ path: path.join(shots, `${lang}-${as}-${p.replace(/[^\w-]+/g, '_').replace(/01a28bda-6bdf-7366-b486-75cb911f5b38/, 'C')}.png`) });
    }
    const kept = await page.evaluate(() => JSON.stringify({ ...localStorage }));
    if (kept !== '{"flutter.uc_language":"\\"en\\""}') bad(`localStorage became ${kept.slice(0, 300)}`);
    const dbs = await page.evaluate(async () => [(await indexedDB.databases()).length, (await caches.keys()).length, (await navigator.serviceWorker.getRegistrations()).length, document.cookie]);
    if (String(dbs) !== '0,0,0,') bad(`left something behind: ${dbs}`);
    await context.close();
  }
}
// Opened by address, the way the help centre links to it: no page may still be waiting after three seconds (a spinner
// keeps drawing, so two pictures differ), with and without the strip.
const course = '/courses/01a28bda-6bdf-7366-b486-75cb911f5b38';
const exam = '01a28bef-33bb-759e-929c-4b9f9fd7b804';
for (const [name, query, to] of [
  // The welcome page stands alone; a side in the address goes past it to Home.
  ['welcome', '', ''],
  ['as-teacher', '&as=teacher', ''],
  ['as-student', '&as=student', ''],
  ['home', '', '/home'],
  ['attendance', '', `${course}/attendance`],
  ['live', '', `${course}/live`],
  ['grading', '', `${course}/activities/${exam}/grading?item=01a28bef-33bc-7099-9c65-c5adf0b14468`],
  ['enrolment', '', `${course}/roster/enrolment`],
  ['nobanner', '&banner=0', `${course}/live`],
  ['exam', '&as=student', `${course}/exam/${exam}`],
  // The three exams with their own security, by the address alone (the demo goes to the page itself).
  ['try-fullscreen', '&exam=fullscreen', ''],
  ['try-tat', '&exam=tat', ''],
  ['try-seb', '&exam=seb', ''],
]) {
  for (const lang of ['zh', 'en']) {
    const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
    const bad = (what) => problems.push(`opened ${lang} ${name}: ${what}`);
    page.on('request', (q) => !/^(blob|data):/.test(q.url()) && !q.url().startsWith(`${origin}/demo/`) && bad(`request ${q.url()}`));
    page.on('pageerror', (e) => bad(`uncaught ${e.message}`));
    page.on('console', (m) => m.type() === 'error' && bad(`console ${m.text().slice(0, 300)}`));
    await page.goto(`${origin}/demo/?lang=${lang}${query}${to && `#${to}`}`);
    await page.waitForSelector('#splash', { state: 'detached', timeout: 60000 });
    await page.waitForTimeout(3000);
    const landed = await page.evaluate(() => location.hash);
    if (name.startsWith('try-') && !landed.endsWith(`/exam/demo-exam-${name.slice(4)}`)) bad(`landed on ${landed}`);
    if (name === 'welcome' && !['', '#/'].includes(landed)) bad(`landed on ${landed}`);
    if (name.startsWith('as-') && landed !== '#/home') bad(`landed on ${landed}`);
    const first = await page.screenshot();
    await page.waitForTimeout(250);
    if (!first.equals(await page.screenshot())) bad('still moving after three seconds');
    if (shots) fs.writeFileSync(path.join(shots, `opened-${lang}-${name}.png`), first);
    visits++;
    await page.close();
  }
}
await browser.close();
server.close();
const mb = (n) => (n / 1048576).toFixed(1);
console.log(`${visits} page visits, ${requests} requests, ${served.size} different files of ${mb([...served.values()].reduce((a, b) => a + b, 0))} MB`);
if (problems.length) {
  console.error(`${problems.length} problems:\n${[...new Set(problems)].join('\n')}`);
  process.exit(1);
}
console.log('nothing left /demo/');
