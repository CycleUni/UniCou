import { z } from 'zod';
import { POLICY } from '../lib/policy';
import { uuid } from './common';

export const friendRequestBody = z.object({
  code: z
    .string('friends.validation.codeFormat')
    .trim()
    .regex(new RegExp(`^[A-Za-z0-9]{${POLICY.FRIEND_CODE_LENGTH}}$`), 'friends.validation.codeFormat'),
});

export const friendParam = z.object({ uid: uuid });
