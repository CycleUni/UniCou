/** Public play (questions and quick questions answered by code / QR without signing in). */
import { z } from 'zod';
import { POLICY } from '../lib/policy';
import { turnstileToken, uuid } from './common';

/** PATCH /activities/{aid}/public (staff). */
export const setPublicBody = z.object({ enabled: z.boolean() });

/** POST /public/join: a fresh guest needs Turnstile; a known guest of the same activity sends its token. */
export const publicJoinBody = z
  .object({
    code: z.string().trim().toUpperCase().max(16),
    nickname: z.string().trim().max(30, 'public.validation.nicknameTooLong').optional(),
    turnstile_token: turnstileToken.optional(),
    guest_token: z.string().min(20).max(200).optional(),
  })
  .refine((b) => b.turnstile_token !== undefined || b.guest_token !== undefined, {
    message: 'auth.validation.turnstileRequired',
    path: ['turnstile_token'],
  });

/** Guests answer choice and text items only (no uploads without an account). */
export const publicAnswerBody = z.object({
  item_id: uuid,
  answer: z.union(
    [
      z.object({ options: z.array(uuid).min(1).max(POLICY.OPTIONS_MAX) }).strict(),
      z.object({ text: z.string().max(POLICY.TEXT_ANSWER_MAX_CHARS * 4) }).strict(),
    ],
    'live.validation.answerShape',
  ),
});
