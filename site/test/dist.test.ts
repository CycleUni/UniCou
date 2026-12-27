// What `astro build` wrote, against the App's policy (app/tool/gen_headers.dart): script-src 'self' without hashes.
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

const DIST = join(import.meta.dirname, '../dist');
const html = readFileSync(join(DIST, 'status/index.html'), 'utf8');
const loaded = [...html.matchAll(/<(?:script|img|link)\b[^>]*?\s(?:src|href)="([^"]*)"/g)].map(([, url = '']) => url);

describe('the built status page', () => {
  it('is all there is: build-site.sh copies dist/status only', () => {
    expect(readdirSync(DIST)).toEqual(['status']);
  });

  it('has nothing inline that the policy would block', () => {
    const scripts = html.match(/<script\b[^>]*>/g) ?? [];
    expect(scripts).toHaveLength(1);
    expect(scripts[0]).toContain(' src="');
    expect(html).not.toMatch(/<style[\s>]|\sstyle="|\son[a-z]+="|"data:/i);
  });

  it('loads files of its own folder, which the service worker leaves alone, and the App icon', () => {
    const own = loaded.filter((url) => url !== '/favicon.png');
    expect(own.length).toBeGreaterThanOrEqual(3); // script, styles, logo
    for (const url of own) {
      expect(url).toMatch(/^\/status\/_astro\//);
      expect(existsSync(join(DIST, url)), url).toBe(true);
    }
  });
});
