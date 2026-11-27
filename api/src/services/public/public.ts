/**
 * Public play: a teacher can open a question or quick question to anyone with its code / QR, without
 * signing in (off by default). Guests are `users` rows (answers keep their user_id FK and display name)
 * listed in `guests`; each belongs to one activity, never signs in, and is identified by a random token
 * the client keeps (stored here only as a hash). Their answers count in that activity's live results,
 * never in course statistics (they are not course members).
 */
import type { Env } from '../../env';
import type { Actor } from '../../durable-objects/live/protocol';
import { randomToken, sha256Hex } from '../../lib/crypto';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { verifyTurnstile } from '../../lib/turnstile';
import { getActivityFor, loadActivity } from '../activities/activities';
import { activityStats, myResponse, submitAnswer } from '../activities/live';
import { liveStub, unwrap } from '../live/liveClient';

/** No 0/O, 1/I/L: read aloud and typed from a projector. */
const CODE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const CODE_LENGTH = 6;

function newCode(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(CODE_LENGTH));
  return [...bytes].map((b) => CODE_ALPHABET[b % CODE_ALPHABET.length]).join('');
}

/** Single-question live kinds, answered alone, with no image items (guests cannot upload). */
function eligible(a: Awaited<ReturnType<typeof loadActivity>>): boolean {
  const r = a.row;
  return (
    (r.kind === 'question' || r.kind === 'quick') &&
    r.answer_mode === 'individual' &&
    a.items.every((i) => (i.type === 'single' || i.type === 'multi' || i.type === 'text') && i.require_image !== 1)
  );
}

export async function setPublic(env: Env, id: string, enabled: boolean): Promise<{ public_enabled: boolean; public_code: string | null }> {
  const a = await loadActivity(env, id);
  if (!enabled) {
    await env.DB.prepare(`UPDATE activities SET public_enabled = 0, public_code = NULL, updated_at = ? WHERE id = ?`).bind(now(), id).run();
    // Guests still connected stop hearing about it (their next read already fails).
    unwrap(await liveStub(env, a.row.course_id).kickGuests({ activityId: id }));
    return { public_enabled: false, public_code: null };
  }
  if (!eligible(a)) throw new AppError('public.errNotAllowed');
  if (a.row.public_enabled === 1 && a.row.public_code) return { public_enabled: true, public_code: a.row.public_code };
  // The unique index decides; a clash just draws again.
  for (let i = 0; i < 5; i++) {
    const code = newCode();
    try {
      await env.DB.prepare(`UPDATE activities SET public_enabled = 1, public_code = ?, updated_at = ? WHERE id = ?`)
        .bind(code, now(), id)
        .run();
      return { public_enabled: true, public_code: code };
    } catch (e) {
      if (!String(e).includes('UNIQUE')) throw e;
    }
  }
  throw new AppError('common.errInternal');
}

export interface Guest {
  id: string;
  activityId: string;
  displayName: string;
}

async function guestByToken(env: Env, token: string): Promise<Guest | null> {
  const row = await env.DB.prepare(
    `SELECT g.id, g.activity_id, u.display_name FROM guests g JOIN users u ON u.id = g.id WHERE g.token_hash = ?`,
  )
    .bind(await sha256Hex(token))
    .first<{ id: string; activity_id: string; display_name: string }>();
  return row === null ? null : { id: row.id, activityId: row.activity_id, displayName: row.display_name };
}

async function publicActivityByCode(env: Env, code: string): Promise<string> {
  const row = await env.DB.prepare(`SELECT id FROM activities WHERE public_code = ? AND public_enabled = 1 AND deleted_at IS NULL`)
    .bind(code)
    .first<{ id: string }>();
  if (row === null) throw new AppError('public.errCodeInvalid');
  return row.id;
}

/**
 * POST /public/join. A guest token of the same activity is reused (same device, same answers); otherwise
 * Turnstile is checked and a new guest is created.
 */
export async function joinPublic(
  env: Env,
  input: { code: string; nickname?: string | undefined; turnstile_token?: string | undefined; guest_token?: string | undefined },
  ip: string | undefined,
): Promise<{ activity_id: string; guest_token: string; display_name: string }> {
  const activityId = await publicActivityByCode(env, input.code);
  if (input.guest_token !== undefined) {
    const g = await guestByToken(env, input.guest_token);
    if (g !== null && g.activityId === activityId)
      return { activity_id: activityId, guest_token: input.guest_token, display_name: g.displayName };
  }
  await verifyTurnstile(env, input.turnstile_token, ip);
  const id = uuidv7();
  const token = randomToken();
  const name = input.nickname !== undefined && input.nickname !== '' ? input.nickname : '訪客';
  const t = now();
  await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO users (id, email, display_name, role, is_active, created_at, updated_at) VALUES (?, ?, ?, 'student', 1, ?, ?)`,
    ).bind(id, `guest-${id}@guest.invalid`, name, t, t),
    env.DB.prepare(`INSERT INTO guests (id, activity_id, token_hash, created_at) VALUES (?, ?, ?, ?)`).bind(
      id,
      activityId,
      await sha256Hex(token),
      t,
    ),
  ]);
  return { activity_id: activityId, guest_token: token, display_name: name };
}

/** The guest behind a request for activity [activityId]; the activity must still be public. */
export async function requireGuest(env: Env, activityId: string, token: string | undefined): Promise<Guest> {
  const g = token === undefined || token === '' ? null : await guestByToken(env, token);
  if (g === null || g.activityId !== activityId) throw new AppError('public.errGuestInvalid');
  const row = await env.DB.prepare(`SELECT public_enabled FROM activities WHERE id = ? AND deleted_at IS NULL`)
    .bind(activityId)
    .first<{ public_enabled: number }>();
  if (row?.public_enabled !== 1) throw new AppError('public.errCodeInvalid');
  return g;
}

/** The guest [guestId] of [activityId] (ticketed WebSocket upgrade), with its course; the activity must still be public. */
export async function requireGuestById(env: Env, activityId: string, guestId: string): Promise<Guest & { courseId: string }> {
  const row = await env.DB.prepare(
    `SELECT g.id, g.activity_id, u.display_name, a.course_id, a.public_enabled
       FROM guests g JOIN users u ON u.id = g.id JOIN activities a ON a.id = g.activity_id AND a.deleted_at IS NULL
      WHERE g.id = ? AND g.activity_id = ?`,
  )
    .bind(guestId, activityId)
    .first<{ id: string; activity_id: string; display_name: string; course_id: string; public_enabled: number }>();
  if (row === null) throw new AppError('public.errGuestInvalid');
  if (row.public_enabled !== 1) throw new AppError('public.errCodeInvalid');
  return { id: row.id, activityId: row.activity_id, displayName: row.display_name, courseId: row.course_id };
}

/** GET /public/activities/{aid}: the question (key only once revealed), the guest's answer, and results once revealed. */
export async function publicView(env: Env, activityId: string, guest: Guest) {
  // Closed ones stay visible to the guest (their answer and, when revealed, the results).
  const activity = await getActivityFor(env, activityId, { staff: false, studentHistory: true, userId: guest.id });
  const mine = await myResponse(env, activityId, guest.id);
  let stats: unknown = null;
  if ((activity as { revealed?: boolean }).revealed === true) {
    try {
      stats = await activityStats(env, activityId, { staff: false });
    } catch (e) {
      if (!(e instanceof AppError)) throw e;
    }
  }
  return { activity, mine, stats, display_name: guest.displayName };
}

export function guestActor(g: Guest): Actor {
  return { userId: g.id, courseRole: 'student', displayName: g.displayName };
}

export const submitPublicAnswer = (
  env: Env,
  activityId: string,
  guest: Guest,
  input: { item_id: string; answer: { options: string[] } | { text: string } },
  idemKey: string,
) => submitAnswer(env, activityId, guestActor(guest), input, idemKey);
