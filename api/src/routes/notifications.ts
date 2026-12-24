/** /api/v1/notifications (notification center, migration 0011). Own rows only: every query is scoped to the caller. */
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { pageQueryWithDefault } from '../lib/cursor';
import { POLICY } from '../lib/policy';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { uuid } from '../schemas/common';
import {
  hasUnreadRead,
  markAllNotificationsRead,
  markNotificationRead,
  notificationPrefsRead,
  notificationsRead,
  putNotificationPrefs,
} from '../services/notify/inbox';

// Rows are small (title/body snapshots), so a page holds more than the general default;
// the shared cap (POLICY.PAGE_LIMIT_MAX) still bounds any explicit `limit`.
const listQuery = pageQueryWithDefault(POLICY.NOTIFICATIONS_PAGE_LIMIT_DEFAULT).extend({
  course_id: uuid.optional(),
  read: z.enum(['all', 'unread', 'read'], 'common.validation.invalid_value').default('all'),
});
const idParam = z.object({ id: uuid });
const prefsBody = z.object({ push_enabled: z.boolean('common.validation.invalid_value') });

const signedInUnread = signedInWith(hasUnreadRead);
const signedInPrefs = signedInWith(notificationPrefsRead);
const signedInList = signedInWith((db, userId, c) => {
  // Not validated yet (sign-in comes first): a bad query reads nothing here and is refused by `validate` right after.
  const q = listQuery.safeParse(c.req.query()).data;
  return q && notificationsRead(db, userId, { cursor: q.cursor, limit: q.limit, courseId: q.course_id, read: q.read });
});

export const notificationRoutes = new Hono<AppEnv>()
  .get('/', signedInList.guard, validate('query', listQuery), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(signedInList.of(c));
  })
  // The unread dot, not a count: { has_unread }. Both paths answer the same. GET /me/home carries
  // the same field for the home page; these stay for a dot refresh away from Home and older apps.
  .get('/unread-count', signedInUnread.guard, (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(signedInUnread.of(c));
  })
  .get('/has-unread', signedInUnread.guard, (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(signedInUnread.of(c));
  })
  .get('/preferences', signedInPrefs.guard, (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(signedInPrefs.of(c));
  })
  .put('/preferences', requireAuth(), platformRateLimit('notifications-prefs', '30/min'), validate('json', prefsBody), async (c) =>
    c.json(await putNotificationPrefs(c.env, getAuth(c).userId, c.req.valid('json').push_enabled)),
  )
  .post('/read-all', requireAuth(), platformRateLimit('notifications-read', '60/min'), noBody(), async (c) =>
    c.json(await markAllNotificationsRead(c.env, getAuth(c).userId)),
  )
  .post('/:id/read', requireAuth(), validate('param', idParam), platformRateLimit('notifications-read', '60/min'), noBody(), async (c) =>
    c.json(await markNotificationRead(c.env, getAuth(c).userId, c.req.valid('param').id)),
  );
