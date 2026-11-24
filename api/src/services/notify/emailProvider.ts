/**
 * Transactional e-mail adapter interface (SDD §14.1, A-06). Swap providers by adding an adapter and
 * setting EMAIL_PROVIDER; secret names (EMAIL_API_KEY / EMAIL_API_SECRET) stay the same.
 */
import type { Env } from '../../env';
import { createMailjet } from './mailjet';

export interface RenderedEmail {
  to: string;
  toName?: string;
  subject: string;
  text: string;
  html: string;
}

/** `retry`: transient (timeout, 5xx, 401/403/408/429) → message.retry(); `permanent`: other 4xx → ack. */
export class EmailSendError extends Error {
  constructor(
    readonly kind: 'retry' | 'permanent',
    readonly status: number | null,
  ) {
    super(`email send failed (${kind}${status === null ? '' : `, ${status}`})`);
    this.name = 'EmailSendError';
  }
}

export interface EmailProvider {
  send(email: RenderedEmail): Promise<void>;
}

export function classifyStatus(status: number): 'ok' | 'retry' | 'permanent' {
  if (status >= 200 && status < 300) return 'ok';
  if (status >= 500 || status === 401 || status === 403 || status === 408 || status === 429) return 'retry';
  return 'permanent';
}

/** Parses `Name <addr@x>` or a bare address. */
export function parseFrom(raw: string): { email: string; name?: string } {
  const m = /^\s*(.*?)\s*<([^>]+)>\s*$/.exec(raw);
  if (m?.[2]) return m[1] ? { email: m[2], name: m[1] } : { email: m[2] };
  return { email: raw.trim() };
}

/** null when the provider is not configured (local dev): the consumer logs and acks. */
export function getEmailProvider(env: Env): EmailProvider | null {
  if (!env.EMAIL_API_KEY) return null;
  switch (env.EMAIL_PROVIDER) {
    case 'mailjet':
      return createMailjet(env);
    default:
      console.error(JSON.stringify({ level: 'error', msg: 'unknown EMAIL_PROVIDER', provider: env.EMAIL_PROVIDER }));
      return null;
  }
}
