/**
 * Slides with live questions (SDD §22.51.3). The teacher's browser renders a PDF to page images and uploads them;
 * the PDF never reaches the server. Course staff only, except that a student sees the one page a question was asked
 * on. Nothing here is on the answering path: no Durable Object,
 * no broadcast; "ask on this page" is the ordinary quick question plus a row saying which page it was asked on.
 */
import { notifyCourseChanged } from '../live/liveClient';
import { and, asc, count, desc, eq, inArray, isNotNull, isNull, lt, or, sql } from 'drizzle-orm';
import { activities, courses, createDb, runBatch, writtenRows, type Database } from '../../db';
import { read, type Read } from '../../db/read';
import { sebSettings } from '../../db/seb';
import { isLive } from '../../durable-objects/live/policies/keyLock';
import { slideDecks, slidePages, slideQuestions } from '../../db/slides';
import type { Env } from '../../env';
import { readCapped } from '../../lib/body';
import { AppError } from '../../lib/errors';
import { internalCacheKey, serveWithEdgeCopy } from '../../lib/edgeCache';
import { uuidv7 } from '../../lib/ids';
import { JwtError, signJwt, verifyJwt } from '../../lib/jwt';
import { sniff } from '../../lib/media';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { quickBody } from '../../schemas/activities';
import { createQuick } from '../activities/operations';
import type { RequestMeta } from '../admin/audit';

export const slidesEnabled = (env: Env) => env.SLIDES_ENABLED === '1';

const keyOf = (courseId: string, deckId: string, page: number) => `slides/${courseId}/${deckId}/${page}`;

interface PageToken {
  deck: string;
  page: number;
}

export interface NewDeck {
  title: string;
  pages: { content_type: 'image/webp' | 'image/jpeg'; size: number }[];
}

export async function listDecks(env: Env, courseId: string) {
  const rows = await createDb(env.UNICOU_DB)
    .select()
    .from(slideDecks)
    .where(eq(slideDecks.courseId, courseId))
    .orderBy(desc(slideDecks.createdAt), desc(slideDecks.id));
  return {
    results: rows.map((d) => ({
      id: d.id,
      title: d.title,
      page_count: d.pageCount,
      bytes: d.bytes,
      ready: d.readyAt !== null,
      created_at: d.createdAt,
    })),
    used_bytes: rows.reduce((n, d) => n + d.bytes, 0),
    quota_bytes: POLICY.SLIDES_COURSE_MAX_BYTES,
  };
}

export async function createDeck(env: Env, courseId: string, input: NewDeck): Promise<{ id: string }> {
  const bytes = input.pages.reduce((n, p) => n + p.size, 0);
  if (bytes > POLICY.SLIDES_DECK_MAX_BYTES)
    throw new AppError('common.errPayloadTooLarge', { extra: { max_bytes: POLICY.SLIDES_DECK_MAX_BYTES } });
  const id = uuidv7();
  const t = now();
  const db = createDb(env.UNICOU_DB);
  // One statement checks both limits and inserts, so two uploads at once cannot overrun them.
  const res = await db.execute(sql`
    INSERT INTO slide_decks (id, course_id, title, page_count, bytes, rights_confirmed_at, created_at)
    SELECT ${id}, ${courseId}, ${input.title}, ${input.pages.length}, ${bytes}, ${t}, ${t}
    WHERE (SELECT COUNT(*) FROM slide_decks WHERE course_id = ${courseId}) < ${POLICY.SLIDES_DECKS_MAX}
      AND (SELECT COALESCE(SUM(bytes), 0) FROM slide_decks WHERE course_id = ${courseId}) + ${bytes} <= ${POLICY.SLIDES_COURSE_MAX_BYTES}`);
  if (writtenRows(res) === 0) throw new AppError('slides.errQuota');
  const [first, ...rest] = input.pages.map((p, i) =>
    db.insert(slidePages).values({ deckId: id, pageNo: i + 1, contentType: p.content_type, sizeBytes: p.size }),
  );
  if (first) await runBatch(db, [first, ...rest]);
  return { id };
}

async function mustDeck(env: Env, courseId: string, deckId: string) {
  const [d] = await createDb(env.UNICOU_DB)
    .select()
    .from(slideDecks)
    .where(and(eq(slideDecks.id, deckId), eq(slideDecks.courseId, courseId)))
    .limit(1);
  if (d === undefined) throw new AppError('common.errNotFound');
  return d;
}

export async function putPage(env: Env, courseId: string, deckId: string, page: number, req: Request) {
  await mustDeck(env, courseId, deckId);
  const db = createDb(env.UNICOU_DB);
  const at = and(eq(slidePages.deckId, deckId), eq(slidePages.pageNo, page));
  const [row] = await db.select().from(slidePages).where(at).limit(1);
  if (row === undefined) throw new AppError('common.errNotFound');
  if (row.uploaded) throw new AppError('upload.errAlreadyUploaded');
  const type = (req.headers.get('Content-Type') ?? '').split(';')[0]?.trim().toLowerCase();
  if (type !== row.contentType) throw new AppError('upload.errContentMismatch');
  const body = await readCapped(req, row.sizeBytes);
  if (body.byteLength === 0 || sniff(body.subarray(0, 16)) !== row.contentType) throw new AppError('upload.errContentMismatch');
  await env.UNICOU_R2_FILES.put(keyOf(courseId, deckId, page), body, { httpMetadata: { contentType: row.contentType } });
  await db.update(slidePages).set({ uploaded: true }).where(at);
  const [left] = await db
    .select({ n: count() })
    .from(slidePages)
    .where(and(eq(slidePages.deckId, deckId), eq(slidePages.uploaded, false)));
  const ready = (left?.n ?? 0) === 0;
  if (ready)
    await db
      .update(slideDecks)
      .set({ readyAt: now() })
      .where(and(eq(slideDecks.id, deckId), isNull(slideDecks.readyAt)));
  if (ready) await notifyCourseChanged(env, courseId, { scope: 'slides', audience: 'staff', id: deckId });
  return { page, ready };
}

/** A signed 5-minute URL of one page, for the one user it is issued to. */
async function pageUrl(env: Env, userId: string, deck: string, page: number): Promise<string> {
  const ttl = POLICY.DOWNLOAD_TOKEN_TTL / 1000;
  const token = await signJwt(env.SECRET_KEY, 'download', userId, { deck, page } satisfies PageToken, { ttlSeconds: ttl });
  return `/api/v1/slides/pages/${deck}/${page}?t=${token}`;
}

/** A deck to present: a signed 5-minute URL per page, and the questions asked on each. */
export async function getDeck(env: Env, courseId: string, deckId: string, userId: string) {
  const d = await mustDeck(env, courseId, deckId);
  if (d.readyAt === null) throw new AppError('common.errNotFound');
  const pages = await Promise.all(
    Array.from({ length: d.pageCount }, async (_, i) => ({ page: i + 1, url: await pageUrl(env, userId, deckId, i + 1) })),
  );
  const questions = await createDb(env.UNICOU_DB)
    .select({ page: slideQuestions.pageNo, activity_id: activities.id, title: activities.title, status: activities.status })
    .from(slideQuestions)
    .innerJoin(activities, eq(activities.id, slideQuestions.activityId))
    .where(and(eq(slideQuestions.deckId, deckId), isNull(activities.deletedAt)))
    .orderBy(asc(slideQuestions.pageNo), asc(slideQuestions.createdAt));
  return { id: d.id, title: d.title, page_count: d.pageCount, pages, questions, expires_in: POLICY.DOWNLOAD_TOKEN_TTL / 1000 };
}

interface QuestionPage {
  deck: string;
  page: number;
  status: string;
  seb: string | null;
  tat: string | null;
}

/** The page a question was asked on, read with the sign-in check. */
export const questionPageRead = (db: Database, activityId: string): Read<QuestionPage | null> =>
  read(
    [
      db
        .select({
          deck: slideQuestions.deckId,
          page: slideQuestions.pageNo,
          status: activities.status,
          seb: sebSettings.mode,
          tat: sebSettings.tatMode,
        })
        .from(slideQuestions)
        .innerJoin(
          activities,
          and(eq(activities.id, slideQuestions.activityId), eq(activities.kind, 'quick'), isNull(activities.deletedAt)),
        )
        .leftJoin(sebSettings, eq(sebSettings.activityId, slideQuestions.activityId))
        .where(eq(slideQuestions.activityId, activityId))
        .limit(1),
    ],
    ([rows]) => rows[0] ?? null,
  );

/**
 * What a student sees of the slides: the one page the question was asked on, only while they may see the question
 * (as `getActivityFor`), and never for one that needs Safe Exam Browser. Null otherwise: most questions have none.
 */
export async function studentPage(env: Env, at: QuestionPage | null, userId: string, studentHistory: boolean) {
  const visible = at !== null && (isLive(at.status) || (at.status === 'closed' && studentHistory));
  const seb = at !== null && ((at.seb ?? 'off') !== 'off' || (at.tat ?? 'off') !== 'off');
  return { url: visible && !seb ? await pageUrl(env, userId, at.deck, at.page) : null };
}

/** The bytes behind a signed page URL. Credentials are optional, but when sent they must be the user it was issued to. */
export async function servePage(
  env: Env,
  deckId: string,
  page: number,
  token: string,
  viewer: string | undefined,
  waitUntil: (p: Promise<unknown>) => void,
): Promise<Response> {
  try {
    const claims = await verifyJwt<PageToken>(env.SECRET_KEY, 'download', token);
    if (claims.deck !== deckId || claims.page !== page) throw new AppError('upload.errNotAvailable');
    if (viewer !== undefined && claims.sub !== viewer) throw new AppError('upload.errNotAvailable');
  } catch (e) {
    if (e instanceof JwtError) throw new AppError('upload.errNotAvailable');
    throw e;
  }
  return serveWithEdgeCopy(env, `r2-slide/${deckId}/${page}`, waitUntil, async () => {
    const [d] = await createDb(env.UNICOU_DB)
      .select({ course_id: slideDecks.courseId })
      .from(slideDecks)
      .innerJoin(courses, eq(courses.id, slideDecks.courseId))
      .where(and(eq(slideDecks.id, deckId), isNull(courses.deletedAt)))
      .limit(1);
    const obj = d === undefined ? null : await env.UNICOU_R2_FILES.get(keyOf(d.course_id, deckId, page));
    if (obj === null) throw new AppError('upload.errNotAvailable');
    return {
      body: obj.body,
      headers: {
        'Content-Type': obj.httpMetadata?.contentType ?? 'application/octet-stream',
        'Content-Length': String(obj.size),
        'X-Content-Type-Options': 'nosniff',
        'Content-Security-Policy': 'sandbox',
      },
    };
  });
}

/** "Ask on this page": a quick question (an existing type), opened at once and remembered against the page. */
export async function askOnPage(
  env: Env,
  courseId: string,
  deckId: string,
  page: number,
  actorId: string,
  type: 'single' | 'multi' | 'text',
  idemKey: string | undefined,
  meta: RequestMeta,
) {
  const d = await mustDeck(env, courseId, deckId);
  if (d.readyAt === null || page > d.pageCount) throw new AppError('common.errNotFound');
  const input = quickBody.parse({ type, title: `${d.title.slice(0, 80)} · p.${page}` });
  // Bound before it opens: a student's page asks for the picture as soon as the question shows.
  return createQuick(env, courseId, actorId, input, idemKey, meta, undefined, async (activityId) => {
    await createDb(env.UNICOU_DB)
      .insert(slideQuestions)
      .values({ activityId, deckId, pageNo: page, createdAt: now() })
      .onConflictDoNothing();
  });
}

/** Pages first, then rows: a failure leaves a deck that can be deleted again, never orphaned objects. */
async function removeDeck(env: Env, d: { id: string; courseId: string; pageCount: number }): Promise<void> {
  await env.UNICOU_R2_FILES.delete(Array.from({ length: d.pageCount }, (_, i) => keyOf(d.courseId, d.id, i + 1)));
  if (env.ENVIRONMENT !== 'test' && d.pageCount > 0) {
    await Promise.allSettled(
      Array.from({ length: d.pageCount }, (_, i) => caches.default.delete(internalCacheKey(`r2-slide/${d.id}/${i + 1}`))),
    );
  }
  const db = createDb(env.UNICOU_DB);
  await runBatch(db, [
    db.delete(slideQuestions).where(eq(slideQuestions.deckId, d.id)),
    db.delete(slidePages).where(eq(slidePages.deckId, d.id)),
    db.delete(slideDecks).where(eq(slideDecks.id, d.id)),
  ]);
}

export async function deleteDeck(env: Env, courseId: string, deckId: string): Promise<void> {
  await removeDeck(env, await mustDeck(env, courseId, deckId));
  await notifyCourseChanged(env, courseId, { scope: 'slides', audience: 'staff', id: deckId });
}

/** Hourly: decks of deleted courses, and uploads abandoned half way. Runs with the feature switched off too. */
export async function purgeSlides(env: Env): Promise<number> {
  const db = createDb(env.UNICOU_DB);
  const rows = await db
    .select({ id: slideDecks.id, courseId: slideDecks.courseId, pageCount: slideDecks.pageCount })
    .from(slideDecks)
    .where(
      or(
        inArray(slideDecks.courseId, db.select({ id: courses.id }).from(courses).where(isNotNull(courses.deletedAt))),
        and(isNull(slideDecks.readyAt), lt(slideDecks.createdAt, now() - POLICY.PENDING_UPLOAD_TTL)),
      ),
    )
    .limit(20);
  for (const d of rows) await removeDeck(env, d);
  return rows.length;
}
