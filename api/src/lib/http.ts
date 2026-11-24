/**
 * Outbound fetch indirection. Production uses global fetch; tests swap it with setOutboundFetch()
 * so no test ever reaches Turnstile, Mailjet or FCM.
 */
let impl: typeof fetch = (input, init) => fetch(input, init);

export function outboundFetch(input: RequestInfo | URL, init?: RequestInit): Promise<Response> {
  return impl(input, init);
}

export function setOutboundFetch(fn: typeof fetch): () => void {
  const prev = impl;
  impl = fn;
  return () => {
    impl = prev;
  };
}

/** fetch with a hard timeout; rejects with a TimeoutError DOMException when exceeded. */
export function fetchWithTimeout(input: RequestInfo | URL, init: RequestInit, timeoutMs: number): Promise<Response> {
  return outboundFetch(input, { ...init, signal: AbortSignal.timeout(timeoutMs) });
}
