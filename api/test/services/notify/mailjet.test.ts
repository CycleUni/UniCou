import { afterEach, describe, expect, it } from 'vitest';
import { classifyStatus, EmailSendError, parseFrom } from '../../../src/services/notify/emailProvider';
import { createMailjet, MAILJET_URL } from '../../../src/services/notify/mailjet';
import { escapeHtml, renderTemplate } from '../../../src/services/notify/templates';
import { testEnv } from '../../helpers/app';
import { mockOutbound } from '../../helpers/outbound';

let restore: () => void = () => undefined;
afterEach(() => {
  restore();
});

describe('Mailjet adapter', () => {
  it('posts v3.1 JSON with From parsed from EMAIL_FROM', async () => {
    let body: Record<string, unknown> = {};
    const m = mockOutbound({
      [MAILJET_URL]: ({ init }) => ((body = JSON.parse(init?.body as string) as Record<string, unknown>), Response.json({})),
    });
    restore = m.restore;
    const mj = createMailjet(
      testEnv({ EMAIL_API_KEY: 'k', EMAIL_API_SECRET: 's', EMAIL_FROM: 'UniCou <no-reply@unicou.example>', EMAIL_SANDBOX: '1' }),
    );
    await mj.send({ to: 'a@b.edu', toName: 'A', subject: 'S', text: 'T', html: '<p>H</p>' });
    expect(body).toEqual({
      SandboxMode: true,
      Messages: [
        {
          From: { Email: 'no-reply@unicou.example', Name: 'UniCou' },
          To: [{ Email: 'a@b.edu', Name: 'A' }],
          Subject: 'S',
          TextPart: 'T',
          HTMLPart: '<p>H</p>',
        },
      ],
    });
  });

  it('throws typed errors that never include the provider body', async () => {
    const m = mockOutbound({ [MAILJET_URL]: () => new Response('secret victim@example.edu', { status: 400 }) });
    restore = m.restore;
    const err = await createMailjet(testEnv({ EMAIL_API_KEY: 'k' }))
      .send({ to: 'x@y.edu', subject: 's', text: 't', html: 'h' })
      .catch((e: unknown) => e);
    expect(err).toBeInstanceOf(EmailSendError);
    expect((err as Error).message).not.toContain('@');
  });

  it('classifies statuses per SDD §14.1', () => {
    expect([200, 202, 400, 401, 403, 404, 408, 429, 500, 503].map(classifyStatus)).toEqual([
      'ok',
      'ok',
      'permanent',
      'retry',
      'retry',
      'permanent',
      'retry',
      'retry',
      'retry',
      'retry',
    ]);
  });

  it('parses From headers', () => {
    expect(parseFrom('a@b.c')).toEqual({ email: 'a@b.c' });
    expect(parseFrom('Name X <a@b.c>')).toEqual({ email: 'a@b.c', name: 'Name X' });
  });
});

describe('templates', () => {
  it('escape user-controlled names in HTML', () => {
    const r = renderTemplate('activate', 'zh-TW', { name: '<script>x</script>', link: 'https://a/b#token=t', hours: 72 });
    expect(r.html).not.toContain('<script>');
    expect(r.html).toContain(escapeHtml('<script>x</script>'));
    expect(r.text).toContain('https://a/b#token=t');
    expect(r.text).toContain('72 小時');
  });
});
