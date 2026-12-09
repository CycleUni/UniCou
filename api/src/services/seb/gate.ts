/**
 * Does this request prove it comes from Safe Exam Browser started with this exam's settings (docs/05-seb-api.md §2)?
 */
import { and, eq } from 'drizzle-orm';
import type { Env } from '../../env';
import { sebDb, sebExemptions } from '../../db/seb';
import { timingSafeEqual } from '../../lib/crypto';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { requestHash } from './keys';
import { configKeyFor, type SebSettings } from './settings';
import { H_TAT, verifyTat, type TatVerdict } from './tat';

export const H_CONFIG = 'x-safeexambrowser-configkeyhash';
export const H_REQUEST = 'x-safeexambrowser-requesthash';
export const H_PAGE = 'x-unicou-seb-page';
export const H_JS_CONFIG = 'x-unicou-seb-config-key';
export const H_JS_BEK = 'x-unicou-seb-browser-key';

export type SebVerdict = { ok: true } | { ok: false; reason: 'seb.required' | 'seb.invalid' };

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

/** This student's own Config Keys (login.ts), read again when `fresh`; asked for only when the exam's key failed. */
export type LaunchKeys = (fresh: boolean) => Promise<string[]>;

export async function verifyRequest(s: SebSettings, req: SebRequest, courseId: string, launchKeys?: LaunchKeys): Promise<SebVerdict> {
  const origin = new URL(req.url).origin;
  const ckGiven = [req.header(H_CONFIG)].filter((v): v is string => v !== undefined);
  const bekGiven = [req.header(H_REQUEST)].filter((v): v is string => v !== undefined);
  const page = pageUrlOf(req.header(H_PAGE), origin);
  const jsCk = req.header(H_JS_CONFIG);
  const jsBek = req.header(H_JS_BEK);
  const supplied = ckGiven.length + bekGiven.length > 0 || (page !== null && (jsCk !== undefined || jsBek !== undefined));
  if (!supplied) return { ok: false, reason: 'seb.required' };

  const needCk = s.verify !== 'browser_exam_key';
  const needBek = s.verify !== 'config_key';
  const ckMatches = async (keys: string[]) =>
    keys.length > 0 &&
    ((await anyMatches(req.url, keys, ckGiven)) || (page !== null && jsCk !== undefined && (await anyMatches(page, keys, [jsCk]))));
  const ckSupplied = ckGiven.length > 0 || (page !== null && jsCk !== undefined);
  const ckOk =
    needCk &&
    ((await ckMatches([await configKeyFor(s, origin, courseId)])) ||
      (ckSupplied &&
        launchKeys !== undefined &&
        ((await ckMatches(await launchKeys(false))) || (await ckMatches(await launchKeys(true))))));
  const bekOk =
    needBek &&
    ((await anyMatches(req.url, s.bek, bekGiven)) || (page !== null && jsBek !== undefined && (await anyMatches(page, s.bek, [jsBek]))));
  const ok =
    s.verify === 'both' ? ckOk && bekOk : s.verify === 'config_key' ? ckOk : s.verify === 'browser_exam_key' ? bekOk : ckOk || bekOk;
  return ok ? { ok: true } : { ok: false, reason: 'seb.invalid' };
}

export type Reason = 'seb.required' | 'seb.invalid' | 'tat.required' | 'tat.insecure'; // browser.* reasons are reports, not gate failures (browser.ts)

const failure = (v: SebVerdict | TatVerdict | null): Reason | null => (v === null || v.ok ? null : v.reason);

export interface Access {
  /** Which ways in are on for this activity. */
  methods: { seb: boolean; take_a_test: boolean };
  /** The strictest of the modes that are on: off, record or required. */
  mode: 'off' | 'record' | 'required';
  satisfied: boolean;
  /** Why not, when `satisfied` is false: the Safe Exam Browser reason first, else Take a Test's. */
  reason: Reason | null;
}

/** A request is good when it satisfies any way in that is on (Safe Exam Browser or Take a Test). */
export async function evaluateAccess(s: SebSettings, req: SebRequest, courseId: string, launchKeys?: LaunchKeys): Promise<Access> {
  const seb = s.mode !== 'off';
  const tat = s.tat.mode !== 'off';
  const mode = s.mode === 'required' || s.tat.mode === 'required' ? 'required' : seb || tat ? 'record' : 'off';
  if (!seb && !tat) return { methods: { seb, take_a_test: tat }, mode, satisfied: true, reason: null };
  const sebVerdict = seb ? await verifyRequest(s, req, courseId, launchKeys) : null;
  const tatVerdict = tat ? verifyTat(req.header(H_TAT)) : null;
  if (sebVerdict?.ok === true || tatVerdict?.ok === true)
    return { methods: { seb, take_a_test: tat }, mode, satisfied: true, reason: null };
  const reason: Reason = failure(sebVerdict) ?? failure(tatVerdict) ?? 'seb.required';
  return { methods: { seb, take_a_test: tat }, mode, satisfied: false, reason };
}

export async function isExempt(env: Env, activityId: string, userId: string): Promise<boolean> {
  const [row] = await sebDb(env.UNICOU_DB)
    .select({ u: sebExemptions.userId })
    .from(sebExemptions)
    .where(and(eq(sebExemptions.activityId, activityId), eq(sebExemptions.userId, userId)));
  return row !== undefined;
}

/** One row per student, reason and minute at most: a page that retries must not flood the teacher's list. */
export async function recordBlock(
  env: Env,
  e: { activityId: string; userId: string; reason: string; enforced: boolean; userAgent: string | undefined; windowMs?: number },
): Promise<void> {
  const at = now();
  await env.UNICOU_DB.prepare(
    `INSERT INTO seb_events (id, activity_id, user_id, reason, enforced, user_agent, created_at)
     SELECT ?, ?, ?, ?, ?, ?, ?
     WHERE NOT EXISTS (SELECT 1 FROM seb_events WHERE activity_id = ? AND user_id = ? AND reason = ? AND created_at > ?)`,
  )
    .bind(
      uuidv7(at),
      e.activityId,
      e.userId,
      e.reason,
      e.enforced ? 1 : 0,
      e.userAgent?.slice(0, 300) ?? null,
      at,
      e.activityId,
      e.userId,
      e.reason,
      at - (e.windowMs ?? 60_000),
    )
    .run();
}
