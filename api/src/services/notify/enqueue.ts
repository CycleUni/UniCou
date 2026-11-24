/**
 * EMAIL_QUEUE producer (SDD §14.1). Messages carry ids only — never the address or a link token;
 * the consumer looks up the address and mints the link right before sending.
 */
import { z } from 'zod';
import type { Env } from '../../env';
import { uuidv7 } from '../../lib/ids';

export const EMAIL_TEMPLATES = ['verify_email', 'activate', 'reset_password', 'teacher_approved'] as const;
export type EmailTemplate = (typeof EMAIL_TEMPLATES)[number];

export const emailMessage = z.object({
  dedupe_key: z.string().min(1).max(200),
  template: z.enum(EMAIL_TEMPLATES),
  to_user_id: z.string().min(1),
  locale: z.enum(['zh-TW', 'en']).optional(),
  params: z.record(z.string(), z.union([z.string(), z.number(), z.boolean()])).default({}),
});
export type EmailMessage = z.input<typeof emailMessage>;

/** A fresh dedupe key per logical send; a retried delivery of the same message reuses it. */
export function emailDedupeKey(template: EmailTemplate, userId: string): string {
  return `mail:${template}:${userId}:${uuidv7()}`;
}

export async function enqueueEmail(env: Env, template: EmailTemplate, userId: string, params: EmailMessage['params'] = {}): Promise<void> {
  const msg: EmailMessage = { dedupe_key: emailDedupeKey(template, userId), template, to_user_id: userId, params };
  await env.EMAIL_QUEUE.send(msg, { contentType: 'json' });
}

/** Batch producer: Queues accept ≤ 100 messages per sendBatch. */
export async function enqueueEmails(env: Env, template: EmailTemplate, userIds: readonly string[]): Promise<void> {
  for (let i = 0; i < userIds.length; i += 100) {
    const chunk = userIds.slice(i, i + 100).map((id) => ({
      body: { dedupe_key: emailDedupeKey(template, id), template, to_user_id: id, params: {} } satisfies EmailMessage,
      contentType: 'json' as const,
    }));
    await env.EMAIL_QUEUE.sendBatch(chunk);
  }
}
