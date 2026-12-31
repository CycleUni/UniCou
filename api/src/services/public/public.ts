/**
 * Public play: a teacher can open a question or quick question to anyone with its code / QR, without
 * signing in (off by default). Guests are `users` rows (answers keep their user_id FK and display name)
 * listed in `guests`; each belongs to one activity, never signs in, and is identified by a random token
 * the client keeps (stored here only as a hash). Their answers count in that activity's live results,
 * never in course statistics (they are not course members).
 */
import { and, count, eq, isNull, sql, type SQL } from 'drizzle-orm';
import { activities, createDb, guests, users } from '../../db';
import { read, readTogether, runRead } from '../../db/read';
import type { Env } from '../../env';
import type { Actor } from '../../durable-objects/live/protocol';
import { randomToken, sha256Hex } from '../../lib/crypto';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { defaultDisplayNameText, renderDisplayName } from '../../lib/defaultNames';
import { uiLocale, type UiLocale } from '../../lib/localeText';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { bindingLimit, hitLimit, outcomeGuard, throttled } from '../../middleware/rateLimit';
import { activityRead, found, getActivityFor, type FullActivity } from '../activities/activities';
import { activityStats, myResponse, submitAnswer } from '../activities/live';
import { liveStub, notifyCourseChanged, unwrap } from '../live/liveClient';
import { isUniqueViolation } from '../roster/members';
import { assertOpenToGuests } from '../seb/access';
import { settingsStmt } from '../seb/settings';
import { writeTogether } from '../../lib/writeTogether';

/** No 0/O, 1/I/L: read aloud and typed from a projector. */
const CODE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const CODE_LENGTH = 6;

function newCode(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(CODE_LENGTH));
  return [...bytes].map((b) => CODE_ALPHABET[b % CODE_ALPHABET.length]).join('');
}

/** Single-question live kinds, answered alone, with no picture anywhere (guests can neither upload nor download files). */
function eligible(a: FullActivity): boolean {
  const r = a.row;
  return (
    (r.kind === 'question' || r.kind === 'quick') &&
    r.answer_mode === 'individual' &&
    a.items.every(
      (i) =>
        (i.type === 'single' || i.type === 'multi' || i.type === 'text') &&
        i.require_image !== 1 &&
        i.media_file_id === null &&
        i.options.every((o) => o.media_file_id === null),
    )
  );
}

export async function setPublic(
  env: Env,
  a: FullActivity,
  enabled: boolean,
): Promise<{ public_enabled: boolean; public_code: string | null }> {
  const { id } = a.row;
  if (!enabled) {
    await createDb(env.UNICOU_DB)
      .update(activities)
      .set({ publicEnabled: false, publicCode: null, updatedAt: now() })
      .where(eq(activities.id, id));
    // Guests still connected stop hearing about it (their next read already fails).
    unwrap(await liveStub(env, a.row.course_id).kickGuests({ activityId: id }));
    if (a.row.public_enabled === 1) await notifyCourseChanged(env, a.row.course_id, { scope: 'activities', audience: 'staff', id });
    return { public_enabled: false, public_code: null };
  }
  if (!eligible(a)) throw new AppError('public.errNotAllowed');
  if (a.row.public_enabled === 1 && a.row.public_code) return { public_enabled: true, public_code: a.row.public_code };
  // The unique index decides; a clash just draws again.
  for (let i = 0; i < 5; i++) {
    const code = newCode();
    try {
      await createDb(env.UNICOU_DB)
        .update(activities)
        .set({ publicEnabled: true, publicCode: code, updatedAt: now() })
        .where(eq(activities.id, id));
      // Another screen of the class (the projector window) reads the code again.
      await notifyCourseChanged(env, a.row.course_id, { scope: 'activities', audience: 'staff', id });
      return { public_enabled: true, public_code: code };
    } catch (e) {
      if (!isUniqueViolation(e)) throw e;
    }
  }
  throw new AppError('common.errInternal');
}

export interface Guest {
  id: string;
  activityId: string;
  /** The activity's course. */
  courseId: string;
  displayName: string;
  /** Placeholder marker (0012): 'guest' when no nickname was typed; null = the guest's own nickname. */
  displayNameKind: string | null;
  locale: UiLocale;
}

/** A guest's name as a viewer in `locale` reads it; a typed nickname is never translated. */
export const guestDisplayName = (g: Guest, locale: UiLocale = g.locale): string =>
  renderDisplayName(g.displayName, g.displayNameKind, locale);

const guestCols = {
  id: guests.id,
  activity_id: guests.activityId,
  display_name: users.displayName,
  display_name_kind: users.displayNameKind,
  locale: users.locale,
  course_id: activities.courseId,
  public_enabled: activities.publicEnabled,
};

/** The one guest [which] names, with their activity (its columns null once it is deleted). */
async function guestWhere(
  env: Env,
  which: SQL | undefined,
): Promise<{ guest: Omit<Guest, 'courseId'>; courseId: string | null; open: boolean } | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select(guestCols)
    .from(guests)
    .innerJoin(users, eq(users.id, guests.id))
    .leftJoin(activities, and(eq(activities.id, guests.activityId), isNull(activities.deletedAt)))
    .where(which)
    .limit(1);
  return !row
    ? null
    : {
        guest: {
          id: row.id,
          activityId: row.activity_id,
          displayName: row.display_name,
          displayNameKind: row.display_name_kind,
          locale: uiLocale(row.locale),
        },
        courseId: row.course_id,
        open: row.public_enabled === true,
      };
}

const guestByToken = async (env: Env, token: string) => guestWhere(env, eq(guests.tokenHash, await sha256Hex(token)));

async function publicActivityByCode(env: Env, code: string): Promise<string> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ id: activities.id })
    .from(activities)
    .where(and(eq(activities.publicCode, code), eq(activities.publicEnabled, true), isNull(activities.deletedAt)))
    .limit(1);
  if (!row) throw new AppError('public.errCodeInvalid');
  return row.id;
}

/**
 * POST /public/join. A guest token of the same activity is reused (same device, same answers); otherwise
 * a new guest is created, within the caps below (nothing else holds a bot back).
 */
export async function joinPublic(
  env: Env,
  input: { code: string; nickname?: string | undefined; guest_token?: string | undefined },
  ip: string | undefined,
  /** A guest has no account locale; the request's language is stored and renders the default name. */
  locale: UiLocale = 'zh-TW',
): Promise<{ activity_id: string; guest_token: string; display_name: string }> {
  // Wrong codes are counted per IP before the lookup is repeated: a bot cannot walk the code space for free.
  const codeGuard = outcomeGuard(env, 'public-code-fail', POLICY.PUBLIC_CODE_FAIL_LIMIT, ip ?? 'unknown');
  await codeGuard.check();
  let activityId: string;
  try {
    activityId = await publicActivityByCode(env, input.code);
  } catch (e) {
    if (e instanceof AppError) await codeGuard.fail();
    throw e;
  }
  if (input.guest_token !== undefined) {
    const g = await guestByToken(env, input.guest_token);
    if (g !== null && g.guest.activityId === activityId)
      return {
        activity_id: activityId,
        guest_token: input.guest_token,
        display_name: renderDisplayName(g.guest.displayName, g.guest.displayNameKind, locale),
      };
  }
  // Caps on new guests only (a guest token that is still good returned above): a rate per minute and a total.
  await hitLimit(env, 'public-guests-minute', POLICY.PUBLIC_GUESTS_PER_MINUTE, activityId);
  const [total] = await createDb(env.UNICOU_DB).select({ n: count() }).from(guests).where(eq(guests.activityId, activityId));
  if ((total?.n ?? 0) >= POLICY.PUBLIC_GUESTS_PER_ACTIVITY) throw throttled(60);
  const id = uuidv7();
  const token = randomToken();
  // No nickname: a marked placeholder (0012), stored canonically and rendered per viewer locale. A
  // nickname the guest typed is never marked, even when it reads as the placeholder.
  const nickname = input.nickname !== undefined && input.nickname !== '' ? input.nickname : null;
  const name = nickname ?? defaultDisplayNameText('guest', 'zh-TW');
  const t = now();
  const tokenHash = await sha256Hex(token);
  const db = createDb(env.UNICOU_DB);
  await writeTogether(db, [
    db.insert(users).values({
      id,
      email: `guest-${id}@guest.invalid`,
      displayName: name,
      displayNameKind: nickname === null ? 'guest' : null,
      role: 'student',
      isActive: true,
      locale,
      createdAt: t,
      updatedAt: t,
    }),
    db.insert(guests).values({ id, activityId, tokenHash, createdAt: t }),
  ]);
  return {
    activity_id: activityId,
    guest_token: token,
    display_name: nickname ?? defaultDisplayNameText('guest', locale),
  };
}

/** GET /activities/{aid}/public (staff): the switch, the code and how many guests joined this question. */
export async function publicStatus(env: Env, a: FullActivity) {
  const [row] = await createDb(env.UNICOU_DB).select({ n: count() }).from(guests).where(eq(guests.activityId, a.row.id));
  const enabled = a.row.public_enabled === 1;
  return { public_enabled: enabled, public_code: enabled ? (a.row.public_code ?? null) : null, guests: row?.n ?? 0 };
}

/**
 * GET /public/next: the newest open guest question of the same course as the question this token joined, so a guest
 * follows the class without typing again. The token may be of a question that has closed or stopped taking guests.
 */
export async function nextPublicActivity(env: Env, token: string | undefined) {
  if (token === undefined || token === '') throw new AppError('public.errGuestInvalid');
  const db = createDb(env.UNICOU_DB);
  const [row] = (await db.execute(sql`
    SELECT g.id AS guest_id, n.id AS activity_id, n.public_code AS code
      FROM ${guests} g
      JOIN ${activities} a ON a.id = g.activity_id
      LEFT JOIN LATERAL (
        SELECT b.id, b.public_code FROM ${activities} b
         WHERE b.course_id = a.course_id AND b.id <> a.id AND b.public_enabled = 1 AND b.deleted_at IS NULL AND b.status = 'open'
         ORDER BY b.opened_at DESC LIMIT 1
      ) n ON true
     WHERE g.token_hash = ${await sha256Hex(token)} AND g.created_at > ${now() - POLICY.GUEST_RETENTION}`)) as unknown as {
    guest_id: string;
    activity_id: string | null;
    code: string | null;
  }[];
  if (!row) throw new AppError('public.errGuestInvalid');
  await bindingLimit(env, '60/min', `public-next:u:${row.guest_id}`);
  return { next: row.activity_id === null ? null : { activity_id: row.activity_id, code: row.code ?? '' } };
}

/** The guest behind a request for activity [activityId]; the activity must still be public. */
export async function requireGuest(env: Env, activityId: string, token: string | undefined): Promise<Guest> {
  const g = token === undefined || token === '' ? null : await guestByToken(env, token);
  if (g === null || g.guest.activityId !== activityId) throw new AppError('public.errGuestInvalid');
  if (!g.open || g.courseId === null) throw new AppError('public.errCodeInvalid');
  return { ...g.guest, courseId: g.courseId };
}

/** The guest [guestId] of [activityId] (ticketed WebSocket upgrade); the activity must still be public. */
export async function requireGuestById(env: Env, activityId: string, guestId: string): Promise<Guest> {
  const g = await guestWhere(env, and(eq(guests.id, guestId), eq(guests.activityId, activityId)));
  if (g === null || g.courseId === null) throw new AppError('public.errGuestInvalid');
  if (!g.open) throw new AppError('public.errCodeInvalid');
  return { ...g.guest, courseId: g.courseId };
}

/** GET /public/activities/{aid}: the question (key only once revealed), the guest's answer, and results once revealed. */
export async function publicView(env: Env, activityId: string, guest: Guest) {
  const db = createDb(env.UNICOU_DB);
  const now_ = await runRead(
    db,
    readTogether({ seb: read([settingsStmt(db, activityId)], ([rows]) => rows[0]), activity: activityRead(db, activityId) }),
  );
  assertOpenToGuests(now_.seb);
  const a = found(now_.activity);
  // Closed ones stay visible to the guest (their answer and, when revealed, the results).
  const activity = await getActivityFor(
    env,
    activityId,
    { staff: false, studentHistory: true, userId: guest.id, locale: guest.locale },
    { activity: a },
  );
  const mine = await myResponse(env, activityId, guest.id, { activity: a });
  let stats: unknown = null;
  if ((activity as { revealed?: boolean }).revealed === true) {
    try {
      stats = await activityStats(env, activityId, { staff: false, userId: guest.id }, a);
    } catch (e) {
      if (!(e instanceof AppError)) throw e;
    }
  }
  return { activity, mine, stats, display_name: guestDisplayName(guest) };
}

export function guestActor(g: Guest): Actor {
  // The live channel shows this name as-is; render the placeholder in the guest's own locale.
  return { userId: g.id, courseRole: 'student', displayName: guestDisplayName(g) };
}

export const submitPublicAnswer = (
  env: Env,
  activityId: string,
  guest: Guest,
  input: { item_id: string; answer: { options: string[] } | { text: string } },
  idemKey: string,
) => submitAnswer(env, activityId, guestActor(guest), input, idemKey, guest.courseId);
