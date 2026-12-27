/**
 * Site notice (SDD §22.50.2): at most one notice, written by a platform admin and read by anyone (the App's banner and
 * the status page). Kept in platform_settings; the audit log is its history. Plain text, never push.
 */
import { and, asc, eq, gt, isNotNull, isNull, notLike } from 'drizzle-orm';
import { createDb, platformSettings, users, type Database } from '../../db';
import { read, type Read } from '../../db/read';
import { notifyMany } from '../notify/inbox';
import type { Env } from '../../env';
import { bumpVersion, cached } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { writeTogether } from '../../lib/writeTogether';
import type { PutSiteNoticeBody } from '../../schemas/admin';
import { auditInsert, type RequestMeta } from '../admin/audit';

const KEY = 'site.notice';
/** Cache namespace: publish and withdraw bump it, so a change shows at once; otherwise every reader shares one copy for 30 s. */
export const NOTICE_NS = 'site-notice';
/** Publishing and withdrawing bump the version, so the entry itself may live long. */
const CACHE_TTL_S = 3600;

export interface SiteNotice {
  /** New on every publish, so a banner someone closed comes back when the text changes. */
  id: string;
  level: 'info' | 'warning';
  message_zh: string;
  /** '' = no English text; readers fall back to message_zh. */
  message_en: string;
  published_at: number;
  /** null = until withdrawn. */
  ends_at: number | null;
}

/** The stored notice, expired or not (admin view). */
export async function storedNotice(env: Env): Promise<SiteNotice | null> {
  const [row] = await createDb(env.UNICOU_DB).select().from(platformSettings).where(eq(platformSettings.key, KEY)).limit(1);
  return row ? (JSON.parse(row.valueJson) as SiteNotice) : null;
}

/** What the public sees now. */
export async function activeNotice(env: Env): Promise<SiteNotice | null> {
  // Wrapped: cached() never stores null, and "no notice" is the usual answer. The end time is checked on every read.
  const { n } = await cached(env, NOTICE_NS, 'stored', CACHE_TTL_S, async () => ({ n: await storedNotice(env) }));
  return current(n);
}

const current = (n: SiteNotice | null) => (n === null || (n.ends_at !== null && n.ends_at <= now()) ? null : n);

/** `activeNotice`, to ride the statement that reads an account. A damaged value reads as none: it must not fail the account. */
export function noticeRead(db: Database): Read<SiteNotice | null> {
  const stored = db.select({ value_json: platformSettings.valueJson }).from(platformSettings).where(eq(platformSettings.key, KEY)).limit(1);
  return read([stored], ([[row]]) => {
    try {
      return row === undefined ? null : current(JSON.parse(row.value_json) as SiteNotice | null);
    } catch {
      return null;
    }
  });
}

export async function publishNotice(env: Env, actorId: string, input: PutSiteNoticeBody, meta: RequestMeta): Promise<SiteNotice> {
  const t = now();
  if (input.ends_at !== null && input.ends_at <= t)
    throw new AppError('common.errValidation', { extra: { fields: { ends_at: 'common.validation.invalid_value' } } });
  const notice: SiteNotice = { id: uuidv7(), ...input, published_at: t };
  const db = createDb(env.UNICOU_DB);
  const values = { valueJson: JSON.stringify(notice), updatedAt: t, updatedBy: actorId };
  await writeTogether(db, [
    db
      .insert(platformSettings)
      .values({ key: KEY, ...values })
      .onConflictDoUpdate({ target: platformSettings.key, set: values }),
    auditInsert(db, {
      actorId,
      action: 'site_notice.publish',
      targetType: 'site_notice',
      targetId: notice.id,
      details: { ...input },
      ...meta,
    }),
  ]);
  await bumpVersion(env, NOTICE_NS);
  // Notification center: the notice also lands in every active, activated human account's inbox in chunks. Still never push (file comment).
  let cursor: string | undefined;
  const CHUNK = 1000;
  for (;;) {
    const page = await db
      .select({ id: users.id })
      .from(users)
      .where(
        and(
          isNull(users.deletedAt),
          eq(users.isActive, true),
          eq(users.isBanned, false),
          isNotNull(users.activatedAt),
          notLike(users.email, 'guest-%@guest.invalid'),
          cursor ? gt(users.id, cursor) : undefined,
        ),
      )
      .orderBy(asc(users.id))
      .limit(CHUNK);
    if (page.length === 0) break;
    await notifyMany(
      env,
      page.map((u) => u.id),
      {
        kind: 'site_notice',
        refId: notice.id,
        text: { template: 'site_notice', zh: notice.message_zh, en: notice.message_en },
        dedupeKey: `site_notice:${notice.id}`,
        push: false,
        actorId,
      },
    );
    if (page.length < CHUNK) break;
    cursor = page.at(-1)?.id;
  }
  return notice;
}

/** Withdrawing when there is nothing to withdraw changes nothing. */
export async function withdrawNotice(env: Env, actorId: string, meta: RequestMeta): Promise<void> {
  const current = await storedNotice(env);
  if (current === null) return;
  const db = createDb(env.UNICOU_DB);
  await writeTogether(db, [
    db.delete(platformSettings).where(eq(platformSettings.key, KEY)),
    auditInsert(db, { actorId, action: 'site_notice.withdraw', targetType: 'site_notice', targetId: current.id, ...meta }),
  ]);
  await bumpVersion(env, NOTICE_NS);
}
