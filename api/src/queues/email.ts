/**
 * UNICOU_EMAIL_QUEUE consumer (SDD §14.1, §14.3). Per message:
 *  dedupe check → load recipient (skip missing / banned / already done) → mint the link token →
 *  send → record dedupe → ack. Transient failures retry (→ DLQ after max_retries); permanent 4xx ack
 *  and write audit `mail.rejected`. Logs carry template, user id and status only — never the address,
 *  body, link or token.
 */
import type { Env } from '../env';
import { POLICY } from '../lib/policy';
import { log } from '../lib/log';
import { issueOneTimeToken, type OneTimePurpose } from '../services/accounts/oneTimeTokens';
import { findUserById, type UserRow } from '../services/accounts/users';
import { audit } from '../services/admin/audit';
import { EmailSendError, getEmailProvider } from '../services/notify/emailProvider';
import { emailMessage, type EmailTemplate } from '../services/notify/enqueue';
import { renderTemplate } from '../services/notify/templates';
import { alreadyProcessed, markProcessed } from './dedupe';

const LINKS: Partial<Record<EmailTemplate, { purpose: OneTimePurpose; path: string; ttl: number }>> = {
  verify_email: { purpose: 'verify_email', path: '/verify-email', ttl: POLICY.VERIFY_EMAIL_TTL },
  activate: { purpose: 'activate', path: '/activate', ttl: POLICY.ACTIVATION_TOKEN_TTL },
  reset_password: { purpose: 'reset_password', path: '/reset-password', ttl: POLICY.RESET_TOKEN_TTL },
};

function shouldSkip(template: EmailTemplate, u: UserRow | null): string | null {
  if (u === null) return 'no_user';
  if (u.is_banned === 1 || u.is_active === 0) return 'disabled';
  if (template === 'activate' && u.activated_at !== null) return 'already_activated';
  if (template === 'verify_email' && u.email_verified_at !== null) return 'already_verified';
  return null;
}

/** `<origin><path>#token=` — the token sits in the fragment so it never reaches server logs (A-11). */
export function appLink(origin: string, path: string, token?: string): string {
  return `${origin.replace(/\/+$/, '')}${path}${token === undefined ? '' : `#token=${token}`}`;
}

export async function handleEmailMessage(env: Env, message: Message): Promise<void> {
  const parsed = emailMessage.safeParse(message.body);
  if (!parsed.success) {
    log('error', { msg: 'mail.invalid_message', message_id: message.id });
    message.ack();
    return;
  }
  const m = parsed.data;
  const dedupeKey = m.dedupe_key;
  const base = { template: m.template, user_id: m.to_user_id, message_id: message.id, attempts: message.attempts };

  try {
    if (await alreadyProcessed(env, dedupeKey)) {
      log('info', { msg: 'mail.duplicate', ...base });
      message.ack();
      return;
    }
  } catch (e) {
    log('warn', { msg: 'mail.dedupe_read_failed', ...base, err: String(e) }); // never blocks sending
  }

  const user = await findUserById(env, m.to_user_id);
  const skip = shouldSkip(m.template, user);
  if (skip !== null || user === null) {
    log('info', { msg: 'mail.skipped', reason: skip, ...base });
    message.ack();
    return;
  }
  const provider = getEmailProvider(env);
  if (provider === null) {
    log('warn', { msg: 'mail.not_configured', ...base });
    message.ack();
    return;
  }

  const linkSpec = LINKS[m.template];
  const link = linkSpec
    ? appLink(m.origin, linkSpec.path, await issueOneTimeToken(env, user.id, linkSpec.purpose, linkSpec.ttl))
    : appLink(m.origin, '/courses');
  const rendered = renderTemplate(m.template, m.locale ?? user.locale, {
    name: user.display_name,
    link,
    ...(linkSpec ? { hours: linkSpec.ttl / 3_600_000 } : {}),
  });

  try {
    await provider.send({ to: user.email, toName: user.display_name, ...rendered });
  } catch (e) {
    if (e instanceof EmailSendError && e.kind === 'permanent') {
      log('warn', { msg: 'mail.rejected', http_status: e.status, ...base });
      await audit(env, {
        actorId: null,
        action: 'mail.rejected',
        targetType: 'user',
        targetId: user.id,
        details: { template: m.template, status: e.status },
      });
      message.ack();
      return;
    }
    log('warn', { msg: 'mail.retry', http_status: e instanceof EmailSendError ? e.status : null, ...base });
    message.retry();
    return;
  }
  try {
    await markProcessed(env, dedupeKey);
  } catch (e) {
    log('warn', { msg: 'mail.dedupe_write_failed', ...base, err: String(e) });
  }
  log('info', { msg: 'mail.sent', ...base });
  message.ack();
}

export async function handleEmailBatch(batch: MessageBatch, env: Env): Promise<void> {
  // Sequential: precise per-message retry/dedupe classification (SDD §14.1).
  for (const message of batch.messages) {
    try {
      await handleEmailMessage(env, message);
    } catch (e) {
      log('error', { msg: 'mail.unexpected', message_id: message.id, err: e instanceof Error ? e.name : 'unknown' });
      message.retry();
    }
  }
}
