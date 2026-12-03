import { z } from 'zod';
import { username, uuid } from './common';

/** POST /me/friends/requests: exactly one of a username (link) or a friend pass (QR). */
export const friendRequestBody = z
  .object({
    username: username.optional(),
    pass: z
      .string('friends.validation.passFormat')
      .trim()
      .min(1, 'friends.validation.passFormat')
      .max(200, 'friends.validation.passFormat')
      .optional(),
  })
  .refine((b) => (b.username === undefined) !== (b.pass === undefined), { message: 'friends.validation.usernameOrPass' });

export const friendParam = z.object({ uid: uuid });

/** GET /users/@{username}: the `@` is part of the path segment (also accepted percent-encoded). */
export const handleParam = z.object({
  handle: z
    .string()
    .regex(/^(?:@|%40)/, 'users.validation.usernameFormat')
    .transform((s) => s.replace(/^(?:@|%40)/, ''))
    .pipe(username),
});
