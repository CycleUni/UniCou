import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { liveCourse } from '../helpers/live';
import { buildConfig } from '../../src/services/seb/config';
import type { PDict } from '../../src/services/seb/plist';

const base = { templateXml: null, quitHash: null, origin: 'https://x.edu', courseId: 'c1', activityId: 'a1' } as const;
const rules = (c: PDict) => (c.urlFilterRules as PDict[]).map((r) => r.expression);

describe('URL filter of the generated file', () => {
  it('allows the whole site unless the narrow filter is on (the default)', () => {
    expect(rules(buildConfig({ ...base, options: { allowed_hosts: ['accounts.google.com'] } }))).toEqual([
      'https://x.edu/*',
      'accounts.google.com',
    ]);
    expect(rules(buildConfig({ ...base, options: { narrow_url_filter: false } }))).toEqual(['https://x.edu/*']);
  });

  it('narrowed: the exam page, sign-in, the quit page, the API and the app shell, plus the extra hosts', () => {
    const r = rules(buildConfig({ ...base, options: { narrow_url_filter: true, allowed_hosts: ['accounts.google.com'] } }));
    expect(r).toEqual(
      expect.arrayContaining([
        'https://x.edu/courses/c1/exam/a1',
        'https://x.edu/login',
        'https://x.edu/consent',
        'https://x.edu/seb/quit',
        'https://x.edu/api/v1/*',
        'https://x.edu/assets/*',
        'https://x.edu/main.dart*',
        'accounts.google.com',
      ]),
    );
    expect(r).not.toContain('https://x.edu/*');
    // No rule lets in the rest of the app, another exam or another course.
    expect(r.some((e) => typeof e === 'string' && /\/courses\/(?!c1\/exam\/a1$)/.test(e))).toBe(false);
    // A rule with an empty path or just "/" would match every path (SEB's SimplifiedRule).
    expect(r.some((e) => e === 'https://x.edu' || e === 'https://x.edu/')).toBe(false);
  });

  it('narrowed: the exam-only session’s own pages survive a reload in SEB (session, exam over, short code)', () => {
    const r = rules(buildConfig({ ...base, options: { narrow_url_filter: true } }));
    expect(r).toEqual(expect.arrayContaining(['https://x.edu/exam-session', 'https://x.edu/exam-ended', 'https://x.edu/exam-code']));
  });

  it('narrowed and open-book: the course announcements (where the course materials are) too', () => {
    const r = rules(buildConfig({ ...base, options: { narrow_url_filter: true, open_book: true } }));
    expect(r).toEqual(expect.arrayContaining(['https://x.edu/courses/c1/announcements', 'https://x.edu/courses/c1/announcements/*']));
    expect(rules(buildConfig({ ...base, options: { narrow_url_filter: true } }))).not.toContain('https://x.edu/courses/c1/announcements');
  });

  it('neither option is a SEB setting of its own: nothing else in the file changes', () => {
    const plain = buildConfig({ ...base, options: {} });
    const open = buildConfig({ ...base, options: { open_book: true } });
    expect(open).toEqual(plain);
  });
});

describe('open-book option', () => {
  it('is off by default and reaches the exam page through the status', async () => {
    const lc = await liveCourse(1);
    const aid = (
      await (
        await call('POST', `/courses/${lc.cid}/activities`, {
          body: {
            kind: 'exam',
            title: 'Open book',
            items: [
              { type: 'single', prompt: 'Capital?', points: 1, options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }] },
            ],
          },
          headers: lc.staffHeaders,
        })
      ).json<{ id: string }>()
    ).id;
    const student = await bearer(lc.students[0] as { id: string });
    const status = async () => (await call('GET', `/activities/${aid}/seb/status`, { headers: student })).json<{ open_book: boolean }>();
    expect((await status()).open_book).toBe(false);
    const put = await call('PUT', `/activities/${aid}/seb/settings`, {
      body: { mode: 'required', options: { open_book: true, narrow_url_filter: true } },
      headers: lc.staffHeaders,
    });
    expect(put.status).toBe(200);
    expect((await put.json<{ options: Record<string, unknown> }>()).options).toMatchObject({ open_book: true, narrow_url_filter: true });
    expect((await status()).open_book).toBe(true);
  });
});
