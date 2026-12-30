/**
 * The school's enrollment API (SDD §22.20), polled by the hourly job: once a day per school, page by page.
 *
 * Contract the school implements (or puts an adapter in front of its school administration system):
 *   GET {url}?term={term}[&cursor={next_cursor}]    Authorization: Bearer {token}
 *   → 200 { "rows": [{ course_code, course_title, role: teacher|ta|student, email, name?, student_no? }],
 *           "next_cursor": "…" | null }
 * Every row of a course must be on the same page (a sync removes students missing from their course's rows).
 * A run stops after RUN_BUDGET_MS and resumes from the stored cursor at the next hourly run.
 */
import { and, eq, isNotNull, isNull, lt, or } from 'drizzle-orm';
import { createDb, schoolRosterSources, schoolRosterSyncs, runBatch } from '../../db';
import type { Env } from '../../env';
import { readCappedText } from '../../lib/body';
import { openSealed, requireSecret, sealSecret } from '../../lib/crypto';
import { AppError } from '../../lib/errors';
import { fetchWithTimeout } from '../../lib/http';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { rosterSourcePage } from '../../schemas/schools';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { chunkByCourse, syncRoster } from './rosterSync';
import { assertSecretKeepsHost } from './sso';

export const ROSTER_TOKEN_INFO = 'unicou/v1/roster-source-token';
const DAY_MS = 24 * 60 * 60 * 1000;
const RUN_BUDGET_MS = 20_000;
const FETCH_TIMEOUT_MS = 15_000;
/** A page is at most 20000 rows (rosterSourcePage); a hostile or broken endpoint must not make the Worker buffer more. */
export const MAX_PAGE_BYTES = 8 * 1024 * 1024;

type Row = typeof schoolRosterSources.$inferSelect;

export function rosterSourceJson(r: Row) {
  return {
    school_id: r.schoolId,
    enabled: r.enabled,
    url: r.url,
    has_token: r.tokenSealed !== null,
    term: r.term,
    in_progress: r.cursor !== null,
    last_run_at: r.lastRunAt,
  };
}

export async function getRosterSource(env: Env, schoolId: string): Promise<Row | null> {
  const [row] = await createDb(env.UNICOU_DB).select().from(schoolRosterSources).where(eq(schoolRosterSources.schoolId, schoolId)).limit(1);
  return row ?? null;
}

export async function putRosterSource(
  env: Env,
  actorId: string,
  schoolId: string,
  input: { enabled: boolean; url: string; token?: string | null | undefined; term: string },
  meta: RequestMeta,
): Promise<Row> {
  const existing = await getRosterSource(env, schoolId);
  if (existing) assertSecretKeepsHost('token', existing.tokenSealed, input.token, existing.url, input.url);
  let sealed = existing?.tokenSealed ?? null;
  if (input.token === null) sealed = null;
  else if (input.token !== undefined) sealed = await sealSecret(requireSecret(env.SECRET_KEY), ROSTER_TOKEN_INFO, input.token);
  const t = now();
  // A new term (or URL) starts over: the old cursor belongs to the old listing.
  const restart = existing === null || existing.term !== input.term || existing.url !== input.url;
  const values = {
    enabled: input.enabled,
    url: input.url,
    tokenSealed: sealed,
    term: input.term,
    ...(restart ? { cursor: null, lastRunAt: null } : {}),
    updatedAt: t,
    updatedBy: actorId,
  };
  const db = createDb(env.UNICOU_DB);
  await runBatch(db, [
    db
      .insert(schoolRosterSources)
      .values({ schoolId, ...values })
      .onConflictDoUpdate({ target: schoolRosterSources.schoolId, set: values }),
    auditInsert(db, {
      actorId,
      action: 'school.roster_source_update',
      targetType: 'school',
      targetId: schoolId,
      details: { enabled: input.enabled, term: input.term, token_changed: input.token !== undefined },
      ...meta,
    }),
  ]);
  const saved = await getRosterSource(env, schoolId);
  if (saved === null) throw new AppError('common.errInternal');
  return saved;
}

async function fetchPage(env: Env, source: Row): Promise<{ rows: Parameters<typeof chunkByCourse>[0]; next: string | null }> {
  const url = new URL(source.url);
  url.searchParams.set('term', source.term);
  if (source.cursor !== null) url.searchParams.set('cursor', source.cursor);
  const headers: Record<string, string> = { Accept: 'application/json' };
  if (source.tokenSealed !== null) {
    const token = (await openSealed(env, ROSTER_TOKEN_INFO, source.tokenSealed))?.plaintext;
    if (token === undefined) throw new AppError('admin.errRosterSourceFailed');
    headers.Authorization = `Bearer ${token}`;
  }
  let body: unknown;
  try {
    const res = await fetchWithTimeout(url, { headers }, FETCH_TIMEOUT_MS);
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    body = JSON.parse(await readCappedText(res, MAX_PAGE_BYTES));
  } catch (e) {
    throw new AppError('admin.errRosterSourceFailed', { cause: e });
  }
  const page = rosterSourcePage.safeParse(body);
  if (!page.success) throw new AppError('admin.errRosterSourceFailed', { cause: page.error });
  return { rows: page.data.rows, next: page.data.next_cursor ?? null };
}

/** Sync one school's API now: pages until done or out of [budgetMs]; the cursor keeps the place. */
export async function runRosterSource(env: Env, source: Row, budgetMs = RUN_BUDGET_MS): Promise<{ pages: number; done: boolean }> {
  const started = Date.now();
  const db = createDb(env.UNICOU_DB);
  let current = source;
  let pages = 0;
  for (;;) {
    const { rows, next } = await fetchPage(env, current);
    for (const batch of chunkByCourse(rows)) {
      await syncRoster(
        env,
        { schoolId: source.schoolId, term: source.term, rows: batch, source: 'api', actorId: null, anyTeacher: false },
        {},
      );
    }
    pages++;
    const t = now();
    await db
      .update(schoolRosterSources)
      .set({ cursor: next, ...(next === null ? { lastRunAt: t } : {}) })
      .where(eq(schoolRosterSources.schoolId, source.schoolId));
    if (next === null) return { pages, done: true };
    current = { ...current, cursor: next };
    if (Date.now() - started > budgetMs) return { pages, done: false };
  }
}

/** Hourly job: every enabled source that is mid-sync, or whose last full sync is a day old. */
export async function rosterSourceJob(env: Env): Promise<{ schools: number; failed: number }> {
  const due = await createDb(env.UNICOU_DB)
    .select()
    .from(schoolRosterSources)
    .where(
      and(
        eq(schoolRosterSources.enabled, true),
        or(isNotNull(schoolRosterSources.cursor), isNull(schoolRosterSources.lastRunAt), lt(schoolRosterSources.lastRunAt, now() - DAY_MS)),
      ),
    );
  let failed = 0;
  for (const source of due) {
    try {
      await runRosterSource(env, source);
    } catch (e) {
      failed++;
      console.error(JSON.stringify({ level: 'error', msg: 'roster source failed', school_id: source.schoolId, err: String(e) }));
      // Shown in the console's sync history; the next hourly run tries again from the same cursor.
      await createDb(env.UNICOU_DB)
        .insert(schoolRosterSyncs)
        .values({
          id: uuidv7(),
          schoolId: source.schoolId,
          source: 'api',
          term: source.term,
          status: 'failed',
          summaryJson: JSON.stringify({ error: e instanceof AppError ? e.code : 'common.errInternal' }),
          createdBy: null,
          createdAt: now(),
        });
    }
  }
  return { schools: due.length, failed };
}
