/**
 * Does this request prove it comes from Safe Exam Browser started with this exam's settings (docs/05-seb-api.md §2)?
 */
import { and, eq, sql } from 'drizzle-orm';
import { createDb } from '../../db';
import type { Env } from '../../env';
import { sebDb, sebExemptions, type SebDb } from '../../db/seb';
import { sha256Hex, timingSafeEqual } from '../../lib/crypto';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { requestHash } from './keys';
import { nonceIn } from './nonce';
import type { SebSettings } from './settings';
import { H_TAT, verifyTat, type TatVerdict } from './tat';

export const H_CONFIG = 'x-safeexambrowser-configkeyhash';
export const H_REQUEST = 'x-safeexambrowser-requesthash';
export const H_PAGE = 'x-unicou-seb-page';
export const H_JS_CONFIG = 'x-unicou-seb-config-key';
export const H_JS_BEK = 'x-unicou-seb-browser-key';

/** Which key proved SEB: the Config Key, the Browser Exam Key, or both of them. */
export type SebMethod = 'config_key' | 'browser_exam_key' | 'both';
/** `nonce`: the one-time nonce inside the URL that the matching hash covers (nonce.ts), if any. */
export type SebVerdict = { ok: true; method: SebMethod; nonce: string | null } | { ok: false; reason: 'seb.required' | 'seb.invalid' };

const enc = new TextEncoder();
const same = (a: string, b: string) => a.length === b.length && timingSafeEqual(enc.encode(a), enc.encode(b));

async function anyMatches(url: string, keys: string[], given: string[]): Promise<boolean> {
  let ok = false;
  for (const key of keys) {
    const want = await requestHash(url, key);
    for (const g of given) if (same(g, want)) ok = true;
  }
  return ok;
}

/** The page URL the web app reports must be on this site: a hash of someone else's page proves nothing here. */
function pageUrlOf(raw: string | undefined, origin: string): string | null {
  if (raw === undefined) return null;
  try {
    const u = new URL(raw);
    return u.origin === origin ? raw : null;
  } catch {
    return null;
  }
}

export interface SebRequest {
  /** The request's absolute URL as SEB saw it. */
  url: string;
  header(name: string): string | undefined;
}

/**
 * The Config Keys a request may prove (access.ts): the class-wide one for staff, the student's own launch file's
 * otherwise. Read again with `fresh` only when none of them matched (a launch made since the last read).
 */
export type KeySource = (fresh: boolean) => Promise<string[]>;

/** Did the request supply any SEB key at all (an ordinary browser supplies none)? */
export function suppliesSebKeys(req: SebRequest): boolean {
  const page = pageUrlOf(req.header(H_PAGE), new URL(req.url).origin);
  return (
    req.header(H_CONFIG) !== undefined ||
    req.header(H_REQUEST) !== undefined ||
    (page !== null && (req.header(H_JS_CONFIG) !== undefined || req.header(H_JS_BEK) !== undefined))
  );
}

export async function verifyRequest(s: SebSettings, req: SebRequest, ckKeys: KeySource): Promise<SebVerdict> {
  if (!suppliesSebKeys(req)) return { ok: false, reason: 'seb.required' };
  const page = pageUrlOf(req.header(H_PAGE), new URL(req.url).origin);
  const ckGiven = [req.header(H_CONFIG)].filter((v): v is string => v !== undefined);
  const bekGiven = [req.header(H_REQUEST)].filter((v): v is string => v !== undefined);
  const jsCk = req.header(H_JS_CONFIG);
  const jsBek = req.header(H_JS_BEK);

  /** The URL whose hash matched one of the keys: the request's (SEB's own header) or the page's (JavaScript API). */
  const matched = async (keys: string[], given: string[], js: string | undefined): Promise<string | null> => {
    if (keys.length === 0) return null;
    if (await anyMatches(req.url, keys, given)) return req.url;
    if (page !== null && js !== undefined && (await anyMatches(page, keys, [js]))) return page;
    return null;
  };
  const ckSupplied = ckGiven.length > 0 || (page !== null && jsCk !== undefined);
  let ckUrl: string | null = null;
  if (s.verify !== 'browser_exam_key' && ckSupplied) {
    ckUrl = (await matched(await ckKeys(false), ckGiven, jsCk)) ?? (await matched(await ckKeys(true), ckGiven, jsCk));
  }
  const bekUrl = s.verify === 'config_key' ? null : await matched(s.bek, bekGiven, jsBek);

  const n = (url: string | null) => (url === null ? null : nonceIn(url));
  if (s.verify === 'both') {
    if (ckUrl === null || bekUrl === null) return { ok: false, reason: 'seb.invalid' };
    return { ok: true, method: 'both', nonce: n(ckUrl) !== null && n(ckUrl) === n(bekUrl) ? n(ckUrl) : null };
  }
  if (ckUrl !== null && bekUrl !== null) return { ok: true, method: 'both', nonce: n(ckUrl) ?? n(bekUrl) };
  if (ckUrl !== null) return { ok: true, method: 'config_key', nonce: n(ckUrl) };
  if (bekUrl !== null) return { ok: true, method: 'browser_exam_key', nonce: n(bekUrl) };
  return { ok: false, reason: 'seb.invalid' };
}

export type Reason = 'seb.required' | 'seb.invalid' | 'tat.required' | 'tat.insecure';

const failure = (v: SebVerdict | TatVerdict | null): Reason | null => (v === null || v.ok ? null : v.reason);

/** How a request got in: a SEB key (and the nonce its hash covers) or Take a Test's report. */
export type Pass = { method: SebMethod; nonce: string | null } | { method: 'take_a_test'; nonce: null };

export interface Access {
  /** The ways in that can satisfy this activity now (Safe Exam Browser and / or Take a Test). */
  methods: { seb: boolean; take_a_test: boolean };
  /** The strictest of the modes that are on: off, record or required. */
  mode: 'off' | 'record' | 'required';
  satisfied: boolean;
  /** Why not, when `satisfied` is false: the Safe Exam Browser reason first, else Take a Test's. */
  reason: Reason | null;
  /** How, when `satisfied` came from a check (not when nothing is on). */
  pass: Pass | null;
}

/**
 * A request is good when it satisfies a way in that counts. When either way is `required`, only the ways that are
 * `required` count: a way that is only recorded (say Take a Test next to a required SEB) never lets a student in.
 */
export function waysIn(s: SebSettings): Pick<Access, 'methods' | 'mode'> {
  const mode =
    s.mode === 'required' || s.tat.mode === 'required' ? 'required' : s.mode !== 'off' || s.tat.mode !== 'off' ? 'record' : 'off';
  const counts = (m: SebSettings['mode']) => m !== 'off' && (mode !== 'required' || m === 'required');
  return { mode, methods: { seb: counts(s.mode), take_a_test: counts(s.tat.mode) } };
}

export async function evaluateAccess(s: SebSettings, req: SebRequest, ckKeys: KeySource): Promise<Access> {
  const { mode, methods } = waysIn(s);
  const { seb, take_a_test: tat } = methods;
  if (mode === 'off') return { methods, mode, satisfied: true, reason: null, pass: null };
  const sebVerdict = seb ? await verifyRequest(s, req, ckKeys) : null;
  if (sebVerdict?.ok === true)
    return { methods, mode, satisfied: true, reason: null, pass: { method: sebVerdict.method, nonce: sebVerdict.nonce } };
  const tatVerdict = tat ? verifyTat(req.header(H_TAT)) : null;
  if (tatVerdict?.ok === true) return { methods, mode, satisfied: true, reason: null, pass: { method: 'take_a_test', nonce: null } };
  const reason: Reason = failure(sebVerdict) ?? failure(tatVerdict) ?? 'seb.required';
  return { methods, mode, satisfied: false, reason, pass: null };
}

export const exemptStmt = (db: SebDb, activityId: string, userId: string) =>
  db
    .select({ u: sebExemptions.userId })
    .from(sebExemptions)
    .where(and(eq(sebExemptions.activityId, activityId), eq(sebExemptions.userId, userId)));

export async function isExempt(env: Env, activityId: string, userId: string): Promise<boolean> {
  const [row] = await exemptStmt(sebDb(env.UNICOU_DB), activityId, userId);
  return row !== undefined;
}

/** One row per student, reason and minute at most: a page that retries must not flood the teacher's list. */
export async function recordBlock(
  env: Env,
  e: { activityId: string; userId: string; reason: string; enforced: boolean; userAgent: string | undefined; windowMs?: number },
): Promise<void> {
  const at = now();
  await createDb(env.UNICOU_DB).execute(
    sql`INSERT INTO seb_events (id, activity_id, user_id, reason, enforced, user_agent, created_at)
     SELECT ${uuidv7(at)}, ${e.activityId}, ${e.userId}, ${e.reason}, ${e.enforced ? 1 : 0}, ${e.userAgent?.slice(0, 300) ?? null}, ${at}
     WHERE NOT EXISTS (SELECT 1 FROM seb_events WHERE activity_id = ${e.activityId} AND user_id = ${e.userId} AND reason = ${e.reason} AND created_at > ${at - (e.windowMs ?? 60_000)})`,
  );
}

/**
 * A note kept once per student and exam (`pass.<method>`, the first way in that worked; `seb.userAgent`): staff see how
 * each student got in next to the blocked attempts. The row's id is fixed per kind, exam and student, so the write is a
 * primary-key INSERT … ON CONFLICT DO NOTHING, and each isolate remembers what it has written so a later request writes nothing. The
 * id is UUID-shaped (version 8, from a hash of `<kind>:<activity>:<user>`) like every other row's, because the events
 * list's cursor carries a row id and accepts only UUIDs.
 */
const noted = new Set<string>();

async function noteId(name: string): Promise<string> {
  const h = await sha256Hex(name);
  const variant = ((parseInt(h.charAt(16), 16) & 0x3) | 0x8).toString(16);
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-8${h.slice(13, 16)}-${variant}${h.slice(17, 20)}-${h.slice(20, 32)}`;
}

/** The first way in that worked and, with [oddBrowser], a good key from a browser that does not say SEB: one INSERT for both. */
export async function recordPass(
  env: Env,
  e: { activityId: string; userId: string; method: string; userAgent: string | undefined; oddBrowser: boolean },
): Promise<void> {
  const notes = [{ name: `pass:${e.activityId}:${e.userId}`, reason: `pass.${e.method}` }];
  if (e.oddBrowser) notes.push({ name: `ua:${e.activityId}:${e.userId}`, reason: 'seb.userAgent' });
  const fresh = notes.filter((n) => !noted.has(n.name));
  if (fresh.length === 0) return;
  const at = now();
  const rows = await Promise.all(
    fresh.map(
      async (n) =>
        sql`(${await noteId(n.name)}, ${e.activityId}, ${e.userId}, ${n.reason}, 0, ${e.userAgent?.slice(0, 300) ?? null}, ${at})`,
    ),
  );
  await createDb(env.UNICOU_DB).execute(
    sql`INSERT INTO seb_events (id, activity_id, user_id, reason, enforced, user_agent, created_at)
     VALUES ${sql.join(rows, sql`, `)}
     ON CONFLICT DO NOTHING`,
  );
  if (noted.size > 5000) noted.clear();
  for (const n of fresh) noted.add(n.name);
}

/**
 * SEB adds its name and version to the browser's User-Agent (`… SEB/3.7.1`). A request whose key is good but whose
 * User-Agent does not say SEB is worth a look: the key may have been copied into an ordinary browser. The marker is
 * only a hint (a custom User-Agent setting or a forged header changes it), so it is recorded, never refused.
 */
export const looksLikeSeb = (userAgent: string | undefined): boolean =>
  userAgent !== undefined && /\bSEB\b|SafeExamBrowser/i.test(userAgent);
