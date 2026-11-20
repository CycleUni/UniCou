/** Mailjet v3.1 adapter (承襲 UniBooks). Never logs or rethrows the provider body (it may echo addresses). */
import type { Env } from '../../env';
import { fetchWithTimeout } from '../../lib/http';
import { POLICY } from '../../lib/policy';
import { classifyStatus, EmailSendError, parseFrom, type EmailProvider, type RenderedEmail } from './emailProvider';

export const MAILJET_URL = 'https://api.mailjet.com/v3.1/send';

export function createMailjet(env: Env): EmailProvider {
  const auth = `Basic ${btoa(`${env.EMAIL_API_KEY ?? ''}:${env.EMAIL_API_SECRET ?? ''}`)}`;
  const from = parseFrom(env.EMAIL_FROM);
  return {
    async send(email: RenderedEmail): Promise<void> {
      const body = {
        SandboxMode: env.EMAIL_SANDBOX === '1',
        Messages: [
          {
            From: { Email: from.email, ...(from.name ? { Name: from.name } : {}) },
            To: [{ Email: email.to, ...(email.toName ? { Name: email.toName } : {}) }],
            Subject: email.subject,
            TextPart: email.text,
            HTMLPart: email.html,
          },
        ],
      };
      let res: Response;
      try {
        res = await fetchWithTimeout(
          MAILJET_URL,
          { method: 'POST', headers: { Authorization: auth, 'Content-Type': 'application/json' }, body: JSON.stringify(body) },
          POLICY.EMAIL_SEND_TIMEOUT,
        );
      } catch {
        throw new EmailSendError('retry', null); // timeout or network
      }
      await res.body?.cancel();
      const verdict = classifyStatus(res.status);
      if (verdict !== 'ok') throw new EmailSendError(verdict, res.status);
    },
  };
}
