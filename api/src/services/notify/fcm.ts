/**
 * FCM HTTP v1 client (SDD §14.2, C-FBK-01). The service account (secret FCM_SERVICE_ACCOUNT) signs an
 * RS256 JWT with WebCrypto, which is exchanged for an OAuth access token cached in KV `fcm-token`
 * (SDD §12.1, 50 minutes) and in isolate memory, so a warm consumer reads KV once per token lifetime. One FCM request per
 * device token. Every outbound call goes through the injected `fetch` (default: lib/http outboundFetch), so tests never
 * reach Google.
 * Never log device tokens, access tokens or the service account.
 */
import { toBase64Url } from '../../lib/crypto';
import { fetchWithTimeout } from '../../lib/http';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';

export const FCM_SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';
export const GOOGLE_TOKEN_URI = 'https://oauth2.googleapis.com/token';
export const FCM_SEND_BASE = 'https://fcm.googleapis.com/v1/projects';
/**
 * Android notification channel of every server push (SDD §22.29), shown as "Course notifications" in zh-TW.
 * The app creates it at startup with a localized name and makes it the FCM default (AndroidManifest);
 * class reminders use their own `class_reminders`.
 * Must match `courseUpdatesChannelId` in app/lib/core/notifications/android_channels.dart.
 */
export const ANDROID_CHANNEL_ID = 'course_updates';
/** KV key of the cached OAuth access token (SDD §12.1). */
export const FCM_TOKEN_KV_KEY = 'fcm-token';

export interface ServiceAccount {
  client_email: string;
  private_key: string;
  private_key_id?: string | undefined;
  token_uri?: string | undefined;
  project_id?: string | undefined;
}

export function parseServiceAccount(raw: string | undefined): ServiceAccount | null {
  if (raw === undefined || raw.trim() === '') return null;
  try {
    const v = JSON.parse(raw) as Partial<ServiceAccount>;
    if (typeof v.client_email !== 'string' || typeof v.private_key !== 'string') return null;
    return {
      client_email: v.client_email,
      private_key: v.private_key,
      private_key_id: typeof v.private_key_id === 'string' ? v.private_key_id : undefined,
      token_uri: typeof v.token_uri === 'string' ? v.token_uri : undefined,
      project_id: typeof v.project_id === 'string' ? v.project_id : undefined,
    };
  } catch {
    return null;
  }
}

export type FetchFn = (input: RequestInfo | URL, init?: RequestInit) => Promise<Response>;

export interface FcmDeps {
  sa: ServiceAccount;
  projectId: string;
  kv: KVNamespace;
  fetch: FetchFn;
}

const defaultFetch: FetchFn = (input, init) => fetchWithTimeout(input, init ?? {}, POLICY.PUSH_SEND_TIMEOUT);

/** Deps from env; null when push is not configured (local / tests without a service account). */
export function fcmDepsFromEnv(
  env: { FCM_SERVICE_ACCOUNT?: string | undefined; FCM_PROJECT_ID: string; UNICOU_KV: KVNamespace },
  fetch: FetchFn = defaultFetch,
): FcmDeps | null {
  const sa = parseServiceAccount(env.FCM_SERVICE_ACCOUNT);
  if (sa === null) return null;
  const projectId = env.FCM_PROJECT_ID || sa.project_id || '';
  if (projectId === '') return null;
  return { sa, projectId, kv: env.UNICOU_KV, fetch };
}

// ── OAuth (RS256 service-account JWT → access token) ────
const keyCache = new Map<string, Promise<CryptoKey>>();

function pemToPkcs8(pem: string): ArrayBuffer {
  const b64 = pem
    .replace(/-----BEGIN [A-Z ]+-----/g, '')
    .replace(/-----END [A-Z ]+-----/g, '')
    .replace(/\\n/g, '')
    .replace(/\s+/g, '');
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out.buffer;
}

function signingKey(sa: ServiceAccount): Promise<CryptoKey> {
  const cacheKey = `${sa.client_email}:${sa.private_key_id ?? ''}`;
  let p = keyCache.get(cacheKey);
  if (p === undefined) {
    p = crypto.subtle.importKey('pkcs8', pemToPkcs8(sa.private_key), { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign']);
    p.catch(() => keyCache.delete(cacheKey));
    keyCache.set(cacheKey, p);
  }
  return p;
}

const enc = (o: unknown) => toBase64Url(new TextEncoder().encode(JSON.stringify(o)));

/** Google OAuth 2.0 JWT bearer assertion, valid for one hour. */
export async function signServiceAccountJwt(sa: ServiceAccount, iatSeconds: number): Promise<string> {
  const header = { alg: 'RS256', typ: 'JWT', ...(sa.private_key_id ? { kid: sa.private_key_id } : {}) };
  const claims = {
    iss: sa.client_email,
    scope: FCM_SCOPE,
    aud: sa.token_uri ?? GOOGLE_TOKEN_URI,
    iat: iatSeconds,
    exp: iatSeconds + 3600,
  };
  const input = `${enc(header)}.${enc(claims)}`;
  const sig = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', await signingKey(sa), new TextEncoder().encode(input));
  return `${input}.${toBase64Url(sig)}`;
}

export class FcmAuthError extends Error {
  constructor(readonly status: number) {
    super(`fcm oauth failed: ${status}`);
    this.name = 'FcmAuthError';
  }
}

interface CachedToken {
  token: string;
  exp: number;
}

/** The access token this isolate last used, per service account (a warm consumer then skips the KV read). */
const memoryTokens = new Map<string, CachedToken>();
const memoryKey = (deps: FcmDeps) => `${deps.sa.client_email}:${deps.sa.private_key_id ?? ''}`;
const fresh = (c: CachedToken | null | undefined, t: number): c is CachedToken =>
  c !== null && c !== undefined && typeof c.token === 'string' && c.exp - 5 * 60_000 > t;

/** Tests: forget the in-memory copy (KV is reset separately). */
export function forgetMemoryToken(): void {
  memoryTokens.clear();
}

/** Cached access token; refreshed when missing or within 5 minutes of expiry (SDD §12.1). */
export async function getAccessToken(deps: FcmDeps): Promise<string> {
  const t = now();
  const mem = memoryTokens.get(memoryKey(deps));
  if (fresh(mem, t)) return mem.token;
  try {
    const cached = await deps.kv.get<CachedToken>(FCM_TOKEN_KV_KEY, 'json');
    if (fresh(cached, t)) {
      memoryTokens.set(memoryKey(deps), cached);
      return cached.token;
    }
  } catch {
    // KV failure → mint a fresh token
  }
  const assertion = await signServiceAccountJwt(deps.sa, Math.floor(t / 1000));
  const res = await deps.fetch(deps.sa.token_uri ?? GOOGLE_TOKEN_URI, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }).toString(),
  });
  if (!res.ok) throw new FcmAuthError(res.status);
  const body = await res.json<{ access_token?: string; expires_in?: number }>();
  if (typeof body.access_token !== 'string') throw new FcmAuthError(502);
  const lifetime = Math.max(60_000, (body.expires_in ?? 3600) * 1000);
  memoryTokens.set(memoryKey(deps), { token: body.access_token, exp: t + lifetime });
  const ttl = Math.min(POLICY.FCM_TOKEN_CACHE_TTL, lifetime - 5 * 60_000);
  if (ttl >= 60_000) {
    try {
      await deps.kv.put(FCM_TOKEN_KV_KEY, JSON.stringify({ token: body.access_token, exp: t + lifetime } satisfies CachedToken), {
        expirationTtl: Math.floor(ttl / 1000),
      });
    } catch {
      // cache write failure only costs a re-mint next time
    }
  }
  return body.access_token;
}

export async function dropCachedAccessToken(deps: FcmDeps): Promise<void> {
  memoryTokens.delete(memoryKey(deps));
  try {
    await deps.kv.delete(FCM_TOKEN_KV_KEY);
  } catch {
    // ignore
  }
}

// ── send ────────────────────────────────────────────────
/**
 * How the platforms should treat one push (docs/runbook-push.md §7):
 *  - `expiresAt`: after this FCM and APNs drop it (android.ttl, apns-expiration), so a phone that comes back online late
 *    never shows a question that has closed long ago;
 *  - `urgent`: Android HIGH and apns-priority 10 (wake the phone now) for what the user should act on soon; otherwise
 *    NORMAL / 5, which the platforms may batch to save battery;
 *  - `level`: the iOS interruption level. `time-sensitive` breaks through Focus (the app has the entitlement); the user
 *    can still turn that off for UniCou in the iOS settings. `passive` arrives silently in the list.
 */
export interface PushDelivery {
  expiresAt: number;
  urgent: boolean;
  level: 'passive' | 'active' | 'time-sensitive';
  /** Groups the notifications of one course on iOS (aps.thread-id); Android groups by app on its own. */
  threadId: string;
  /** Firebase console delivery reports per kind (fcm_options.analytics_label). */
  label: string;
}

export interface PushContent {
  title: string;
  body: string;
  /** FCM data payload (string values only). */
  data: Record<string, string>;
  /** Collapses repeats of the same event on the device (Android tag, apns-collapse-id): a duplicate replaces the first. */
  collapseKey: string;
}

export type FcmResult =
  | { kind: 'sent' }
  /** UNREGISTERED / INVALID_ARGUMENT / SENDER_ID_MISMATCH: delete the device token (SDD §14.2). */
  | { kind: 'invalid_token'; reason: string }
  /** 401: the access token was rejected; drop the cache and retry. */
  | { kind: 'auth'; status: number }
  /** 429 / 5xx / timeout / 403 config errors: retry the message later. */
  | { kind: 'retry'; status: number; retryAfterSec?: number }
  /** Any other 4xx: permanent for this message, keep the token. */
  | { kind: 'drop'; status: number };

/** Web Push `Topic` (RFC 8030): at most 32 characters of the URL-safe base64 alphabet; a repeat replaces the first. */
function webTopic(collapseKey: string): string {
  return collapseKey.replace(/[^A-Za-z0-9_-]/g, '_').slice(0, 32);
}

export function fcmMessage(token: string, c: PushContent, d: PushDelivery, t = now()) {
  const ttlSec = Math.max(0, Math.floor((d.expiresAt - t) / 1000));
  return {
    message: {
      token,
      notification: { title: c.title, body: c.body },
      data: c.data,
      fcm_options: { analytics_label: d.label },
      android: {
        priority: d.urgent ? 'HIGH' : 'NORMAL',
        ttl: `${ttlSec}s`,
        notification: { tag: c.collapseKey, channel_id: ANDROID_CHANNEL_ID },
      },
      // Browsers and installed PWAs (the web SDK's service worker, app/web/sw.js, shows it and opens `data.route`).
      webpush: {
        headers: { TTL: String(ttlSec), Urgency: d.urgent ? 'high' : 'normal', Topic: webTopic(c.collapseKey) },
        notification: { tag: c.collapseKey },
      },
      apns: {
        headers: {
          'apns-collapse-id': c.collapseKey.slice(0, 64),
          'apns-push-type': 'alert',
          'apns-priority': d.urgent ? '10' : '5',
          'apns-expiration': String(Math.floor(d.expiresAt / 1000)),
        },
        payload: {
          aps: {
            'thread-id': d.threadId,
            'interruption-level': d.level,
            ...(d.level === 'passive' ? {} : { sound: 'default' }),
          },
        },
      },
    },
  };
}

interface FcmErrorBody {
  error?: {
    status?: string;
    message?: string;
    details?: { '@type'?: string; errorCode?: string; fieldViolations?: { field?: string }[] }[];
  };
}

/**
 * Only token-specific answers delete the token: UNREGISTERED, SENDER_ID_MISMATCH, and INVALID_ARGUMENT when
 * FCM blames `message.token` (a payload bug of ours must not wipe every device). A 404 without
 * UNREGISTERED (e.g. a wrong project id) is a configuration problem and keeps the token.
 */
export function classifyFcmError(status: number, body: FcmErrorBody | null, retryAfter: string | null): FcmResult {
  const details = body?.error?.details ?? [];
  const fcmCode = details.find((d) => typeof d.errorCode === 'string')?.errorCode ?? '';
  if (fcmCode === 'UNREGISTERED') return { kind: 'invalid_token', reason: 'UNREGISTERED' };
  if (fcmCode === 'SENDER_ID_MISMATCH') return { kind: 'invalid_token', reason: 'SENDER_ID_MISMATCH' };
  const blamesToken =
    details.some((d) => d.fieldViolations?.some((f) => f.field === 'message.token')) ||
    /registration token/i.test(body?.error?.message ?? '');
  if ((fcmCode === 'INVALID_ARGUMENT' || body?.error?.status === 'INVALID_ARGUMENT') && blamesToken)
    return { kind: 'invalid_token', reason: 'INVALID_ARGUMENT' };
  if (status === 401) return { kind: 'auth', status };
  if (status === 429 || status >= 500 || status === 403 || status === 408) {
    const s = retryAfter === null ? Number.NaN : Number(retryAfter);
    return Number.isFinite(s) && s > 0 ? { kind: 'retry', status, retryAfterSec: Math.ceil(s) } : { kind: 'retry', status };
  }
  return { kind: 'drop', status };
}

export async function sendToToken(
  deps: FcmDeps,
  accessToken: string,
  token: string,
  content: PushContent,
  delivery: PushDelivery,
): Promise<FcmResult> {
  return sendFcmMessage(deps, accessToken, fcmMessage(token, content, delivery));
}

/** One FCM v1 `messages:send` call with a message built by the caller (e.g. ending a Live Activity). */
export async function sendFcmMessage(deps: FcmDeps, accessToken: string, message: unknown): Promise<FcmResult> {
  let res: Response;
  try {
    res = await deps.fetch(`${FCM_SEND_BASE}/${encodeURIComponent(deps.projectId)}/messages:send`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
      body: JSON.stringify(message),
    });
  } catch {
    return { kind: 'retry', status: 0 };
  }
  if (res.ok) {
    await res.body?.cancel();
    return { kind: 'sent' };
  }
  let body: FcmErrorBody | null;
  try {
    body = await res.json<FcmErrorBody>();
  } catch {
    body = null;
  }
  return classifyFcmError(res.status, body, res.headers.get('Retry-After'));
}
