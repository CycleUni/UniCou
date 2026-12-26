/**
 * Signing out, and a sign-out the server has not heard of (SDD §6.2). The session is in HttpOnly cookies that only
 * `POST /auth/logout` can remove, and the App at the same origin uses the same ones. So the App and the console share a note
 * in this browser that a sign-out is owed (app/lib/core/auth/session.dart): while it is there, nobody uses the old session
 * and nobody signs in over it. test/signOut.test.ts holds the key to the App's.
 */
import { api, ApiError } from './api';

/** As the App's shared_preferences keeps it on the web: `flutter.` + the name in local_store.dart, holding JSON `true`. */
export const SIGN_OUT_OWED_KEY = 'flutter.uc.v1.g.sign_out_owed';

/** Storage that cannot be used (blocked, private mode) holds no note: nothing is owed then, as in the App. */
export function signOutOwed(): boolean {
  try {
    return localStorage.getItem(SIGN_OUT_OWED_KEY) === 'true';
  } catch {
    return false;
  }
}

/** Whether it is now written down. */
function owe(): boolean {
  try {
    localStorage.setItem(SIGN_OUT_OWED_KEY, 'true');
    return true;
  } catch {
    return false;
  }
}

function settle(): void {
  try {
    localStorage.removeItem(SIGN_OUT_OWED_KEY);
  } catch {
    // Nothing was written down either.
  }
}

let turn: Promise<unknown> = Promise.resolve();
/**
 * This page's sign-ins and sign-outs one after another. The answer to a sign-out removes the cookies, whoever's they are by
 * then, so none may be under way while a sign-in sets new ones. A job must not wait for another one: it would never start.
 */
function inTurn<T>(job: () => Promise<T>): Promise<T> {
  const run = turn.then(job);
  turn = run.catch(() => undefined);
  return run;
}

/** Returns once the server holds no such session: it ended it, or knows none (401, after `api()` had a refresh refused too). */
async function send(): Promise<void> {
  try {
    await api('POST', '/auth/logout');
  } catch (e) {
    if (!(e instanceof ApiError && e.status === 401)) throw e;
  }
  settle();
}

async function finish(): Promise<boolean> {
  if (!signOutOwed()) return false;
  await send();
  return true;
}

/** Signs out. When the server cannot be told, it stays owed. Throws only when it could not be written down either. */
export const signOut = (): Promise<void> =>
  inTurn(async () => {
    // First: the page may be closed or reloaded before the answer.
    const kept = owe();
    try {
      await send();
    } catch (e) {
      if (!kept) throw e;
    }
  });

/** Sends the sign-out this browser owes: false = none was owed, true = the server has it now. Throws when it is still owed. */
export const finishOwedSignOut = (): Promise<boolean> => inTurn(finish);

/** Before a sign-in: the last person's session has to end first, or the late sign-out would end the new one. */
async function finishFirst(): Promise<void> {
  try {
    await finish();
  } catch (e) {
    // A suspended account may not even sign out. Its session opens nothing, and the sign-in puts new cookies in its place.
    if (e instanceof ApiError && e.code === 'auth.errAccountDisabled') return;
    throw new ApiError(503, 'common.errUnavailable');
  }
}

/** Before leaving for a sign-in on another page, which would be refused on the way back. */
export const beforeSignInElsewhere = (): Promise<void> => inTurn(finishFirst);

/** Runs [job], the request that sets a new session's cookies, once no sign-out is owed; refused while one cannot be sent. */
export const signIn = <T>(job: () => Promise<T>): Promise<T> =>
  inTurn(async () => {
    await finishFirst();
    const result = await job();
    // The cookies are the new session's now: a sign-out another tab wrote down meanwhile would end that one.
    settle();
    return result;
  });

/**
 * For the sign-in page: tells [say] whether a sign-out is still owed, and sends it again now, when the connection is back and
 * when the page is shown again.
 */
export function watchOwedSignOut(say: (owed: boolean) => void): void {
  const retry = async () => {
    await finishOwedSignOut().catch(() => undefined);
    say(signOutOwed());
  };
  window.addEventListener('online', () => void retry());
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') void retry();
  });
  say(signOutOwed());
  void retry();
}
