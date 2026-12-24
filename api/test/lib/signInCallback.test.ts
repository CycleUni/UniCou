/** /auth/callback: one address for every sign-in at CycleUni, passed on by who asked. */
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import consoleSource from '../../../admin/src/lib/accountCenter.ts?raw';
import appSource from '../../../app/lib/shared/account_center/account_center_web.dart?raw';
import serviceWorker from '../../../app/web/sw.js?raw';
import mcpSource from '../../../mcp-server/src/authorize.ts?raw';
import wrangler from '../../wrangler.jsonc?raw';
import worker from '../../src/index';
import { SIGN_IN_CALLBACK } from '../../src/lib/signInCallback';
import { testEnv } from '../helpers/app';

const SITE = 'https://unicou.app';

async function back(query: Record<string, string> | string, init: RequestInit = {}): Promise<Response> {
  const ctx = createExecutionContext();
  const url = `${SITE}${SIGN_IN_CALLBACK}?${new URLSearchParams(query).toString()}`;
  const request = new Request(url, { redirect: 'manual', ...init }) as Parameters<typeof worker.fetch>[0];
  const res = await worker.fetch(request, testEnv({ SITE_ORIGIN: SITE }), ctx);
  await waitOnExecutionContext(ctx);
  return res;
}
const to = async (query: Record<string, string> | string) => (await back(query)).headers.get('Location');

describe('the shared sign-in callback', () => {
  it.each([
    ['app.r4nd-om_', '/login'],
    ['app.window.r4nd-om_', '/login'],
    ['admin.r4nd-om_', '/admin/login/'],
    ['mcp.r4nd-om_', '/mcp/callback'],
  ])('%s goes on to %s, with the code or the refusal and the state as it was', async (state, target) => {
    expect(await to({ code: 'one-time', state })).toBe(`${target}?code=one-time&state=${state}`);
    expect(await to({ error: 'access_denied', state })).toBe(`${target}?error=access_denied&state=${state}`);
  });

  it('keeps the code out of caches and referrers', async () => {
    const res = await back({ code: 'one-time', state: 'app.x' });
    expect(res.status).toBe(302);
    expect(res.headers.get('Cache-Control')).toBe('no-store');
    expect(res.headers.get('Referrer-Policy')).toBe('no-referrer');
  });

  it('a state that is nobody’s: the sign-in page, without the code', async () => {
    for (const state of ['', 'r4ndom', 'app', 'APP.x', 'xapp.x', 'https://evil.example/', '//evil.example', 'constructor.x'])
      expect(await to({ code: 'one-time', state }), state).toBe('/login');
    expect(await to({ code: 'one-time' })).toBe('/login');
  });

  it('never leaves this site and adds nothing of the request’s own', async () => {
    for (const rest of ['//evil.example', '\\evil.example', '@evil.example/', '../../x', '\r\nSet-Cookie: a=b']) {
      const location = (await to({ code: 'c', state: `app.${rest}`, from: '//evil.example', next: '/x' })) ?? 'missing:';
      const url = new URL(location, SITE);
      expect(url.origin + url.pathname).toBe(`${SITE}/login`);
      expect([...url.searchParams.keys()]).toEqual(['code', 'state']);
    }
  });

  it('answers GET only, and nothing below or beside its address', async () => {
    expect((await back({ code: 'c', state: 'app.x' }, { method: 'POST' })).status).toBe(405);
    const ctx = createExecutionContext();
    for (const path of ['/auth', '/auth/callback/', '/auth/callbackx']) {
      const res = await worker.fetch(new Request(SITE + path), testEnv(), ctx);
      expect(res.status, path).toBe(404);
    }
    await waitOnExecutionContext(ctx);
  });
});

describe('everyone who starts a sign-in', () => {
  it('names this address and puts its own name in front of the state', () => {
    expect(appSource).toContain(`'\${web.window.location.origin}${SIGN_IN_CALLBACK}'`);
    expect(appSource).toContain("_statePrefix = 'app.'");
    expect(consoleSource).toContain(`\`\${location.origin}${SIGN_IN_CALLBACK}\``);
    expect(consoleSource).toContain("STATE_PREFIX = 'admin.'");
    expect(mcpSource).toContain("STATE_PREFIX = 'mcp.'");
  });

  it('reaches the Worker: not the App’s index.html, and not its service worker', () => {
    expect(wrangler).toContain(`"${SIGN_IN_CALLBACK}",`);
    expect(/EXCLUDED = \[(.*)\]/.exec(serviceWorker)?.[1]).toContain("'/auth'");
  });
});
