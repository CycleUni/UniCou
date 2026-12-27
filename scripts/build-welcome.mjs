// Writes the public page /welcome/ (site/welcome/, SDD §22.44) into the built site, filling in the settings that are
// not code: SUPPORT_EMAIL and PRICING_NOTE from api/wrangler.jsonc vars (+ api/.dev.vars for a local build). An empty
// SUPPORT_EMAIL shows up on the page as plainly unfilled; with an empty PRICING_NOTE the page does not mention a price.
//
//   node scripts/build-welcome.mjs local|production <site dir>
import { cpSync, existsSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const [env, out] = process.argv.slice(2);
if (!['local', 'production'].includes(env) || !out) {
  console.error('usage: node scripts/build-welcome.mjs local|production <site dir>');
  process.exit(64);
}
const root = fileURLToPath(new URL('..', import.meta.url));

/** The string value of one var in wrangler.jsonc (its vars are all flat strings, one per line). */
function wranglerVar(name) {
  const text = readFileSync(join(root, 'api', process.env.UNICOU_WRANGLER_CONFIG || 'wrangler.jsonc'), 'utf8');
  const m = new RegExp(`^\\s*"${name}":\\s*("(?:[^"\\\\]|\\\\.)*")`, 'm').exec(text);
  return m ? JSON.parse(m[1]) : '';
}

function devVar(name) {
  const file = ['api/.dev.vars', 'api/.dev.vars.example'].map((f) => join(root, f)).find(existsSync);
  const m = file && new RegExp(`^\\s*${name}\\s*=\\s*(.*?)\\s*$`, 'm').exec(readFileSync(file, 'utf8'));
  return m ? m[1].replace(/^(['"])(.*)\1$/, '$2') : undefined;
}

const setting = (name) => ((env === 'local' ? devVar(name) : undefined) ?? wranglerVar(name)).trim();
const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

const email = setting('SUPPORT_EMAIL');
const pricing = setting('PRICING_NOTE');
const pages = {
  'index.html': { contact: '聯絡信箱', noContact: '【聯絡信箱待填】', price: '價格' },
  'en/index.html': { contact: 'E-mail', noContact: '[Contact address not filled in yet]', price: 'Price' },
};

const dest = join(out, 'welcome');
cpSync(join(root, 'site/welcome'), dest, { recursive: true });
for (const [file, text] of Object.entries(pages)) {
  const contact = email
    ? `${text.contact}: <a href="mailto:${esc(email)}">${esc(email)}</a>`
    : `<span class="todo">${text.noContact}</span>`;
  const price = pricing ? `  <h2>${text.price}</h2>\n  <p>${esc(pricing)}</p>\n\n` : '';
  const path = join(dest, file);
  writeFileSync(path, readFileSync(path, 'utf8').replace('{{CONTACT}}', () => contact).replace('{{PRICING}}', () => price));
}
console.log(`wrote ${dest}`);
