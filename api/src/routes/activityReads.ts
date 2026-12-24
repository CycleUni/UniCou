/**
 * The activity a route works on, read in the sign-in check's statement (middleware/auth.ts signedInWith) instead of one of its
 * own. `activityOf` / `activityRowOf` answer 404 when it is gone; call them after the role guard, before anything writes.
 *
 * Not for the routes of `protectedActivity` (middleware/firstRead.ts): sebGate signs those requests in itself, before the
 * route's own guard could send its read along.
 */
import type { Context } from 'hono';
import type { AppEnv } from '../env';
import { signedInWith } from '../middleware/auth';
import { activityRead, activityRowRead, found, type ActivityRow, type FullActivity } from '../services/activities/activities';

const aid = (c: Context<AppEnv>) => c.req.param('aid') ?? '';

/** With its items, options and peer criteria. */
export const signedInActivity = signedInWith((db, _userId, c) => activityRead(db, aid(c)));
export const activityOf = (c: Context<AppEnv>): FullActivity => found(signedInActivity.of(c));

/** Its own row only. */
export const signedInActivityRow = signedInWith((db, _userId, c) => activityRowRead(db, aid(c)));
export const activityRowOf = (c: Context<AppEnv>): ActivityRow => found(signedInActivityRow.of(c));
