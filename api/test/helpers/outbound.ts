import { setOutboundFetch } from '../../src/lib/http';

export interface Recorded {
  url: string;
  init: RequestInit | undefined;
}

/** Route outbound fetches by URL prefix; returns the call log and a restore function. */
export function mockOutbound(routes: Record<string, (req: Recorded) => Response | Promise<Response>>) {
  const calls: Recorded[] = [];
  const restore = setOutboundFetch(async (input, init) => {
    const url = input instanceof Request ? input.url : String(input);
    const rec = { url, init };
    calls.push(rec);
    for (const [prefix, fn] of Object.entries(routes)) if (url.startsWith(prefix)) return fn(rec);
    throw new Error(`unmocked outbound fetch: ${url}`);
  });
  return { calls, restore };
}

export const TURNSTILE_URL = 'https://challenges.cloudflare.com/turnstile/v0/siteverify';

export function turnstile(pass = true) {
  return mockOutbound({ [TURNSTILE_URL]: () => Response.json({ success: pass }) });
}
