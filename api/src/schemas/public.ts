/** Public play (questions and quick questions answered by code / QR without signing in). */
import * as z from 'zod';
import { POLICY } from '../lib/policy';
import { uuid } from './common';

/** PATCH /activities/{aid}/public (staff). */
export const setPublicBody = z.object({ enabled: z.boolean() });

/**
 * A nickname is other people's text: no control or formatting characters (bidirectional overrides, zero-width characters,
 * line breaks), except the zero-width joiner inside emoji.
 */
const UNSAFE_NICKNAME = /(?!\u200D)[\p{Cc}\p{Cf}\p{Cs}\p{Zl}\p{Zp}]/u;

/** POST /public/join: a known guest of the same activity sends its token. */
export const publicJoinBody = z.object({
  code: z.string().trim().toUpperCase().max(16),
  nickname: z
    .string()
    .trim()
    .max(30, 'public.validation.nicknameTooLong')
    .refine((v) => !UNSAFE_NICKNAME.test(v), 'public.validation.nicknameChars')
    .optional(),
  guest_token: z.string().min(20).max(200).optional(),
});

/** POST /me/guest-claims: the tokens this device holds; only a token moves a guest's answers, never a name. */
export const guestClaimBody = z.strictObject({
  guest_tokens: z.array(z.string().min(20).max(200)).min(1).max(POLICY.GUEST_CLAIM_MAX),
});

/** Guests answer choice and text items only (no uploads without an account). */
export const publicAnswerBody = z.object({
  item_id: uuid,
  answer: z.union(
    [
      z.strictObject({ options: z.array(uuid).min(1).max(POLICY.OPTIONS_MAX) }),
      z.strictObject({ text: z.string().max(POLICY.TEXT_ANSWER_MAX_CHARS * 4) }),
    ],
    'live.validation.answerShape',
  ),
});
