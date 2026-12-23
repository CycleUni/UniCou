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
  getNotificationPrefs,
  hasUnreadRead,
  listNotifications,
  markAllNotificationsRead,
  markNotificationRead,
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

export const notificationRoutes = new Hono<AppEnv>()
  .get('/', requireAuth(), validate('query', listQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    return c.json(
      await listNotifications(c.env, getAuth(c).userId, {
        cursor: q.cursor,
        limit: q.limit,
        courseId: q.course_id,
        read: q.read,
      }),
    );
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
  .get('/preferences', requireAuth(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getNotificationPrefs(c.env, getAuth(c).userId));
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
