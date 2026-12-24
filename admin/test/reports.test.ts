import { describe, expect, it } from 'vitest';
import type { AdminReport, AdminReportDetail } from '../src/lib/api';
import { canStopShare, reportDetail, reportRow } from '../src/lib/reports';

const X = '<img src=x onerror=alert(1)>';
const base = {
  id: 'r1', target_id: 't1', course: { id: '"><script>', title: X }, reason: 'spam', note: X, status: 'resolved',
  created_at: 1, resolved_at: 2, resolved_by: { id: 'a1', display_name: X },
} as const;
const who = { id: 'u1', display_name: X };
const set = { kind: 'question_set', target: { title: X, item_count: 1, shared: true, removed: false, owner: who } } as const;
const kinds: Record<string, AdminReport> = {
  reply: { ...base, kind: 'reply', target: { topic_id: 'x', body: X, removed: false, author: who } },
  question: { ...base, kind: 'question', target: null },
  user: { ...base, kind: 'user', target: { display_name: X, username: X } },
  question_set: { ...base, ...set },
};
const detail = (r: AdminReport, over: Partial<AdminReportDetail> = {}) =>
  ({
    ...r,
    reporter: { id: 'u2', display_name: X },
    person: { id: 'u1', display_name: X, username: X, suspended: true },
    topic_title: X,
    snapshot: X,
    items: [{ id: 'i', type: 'single', prompt: X, options: [{ label: X, is_correct: true, misconception: X }], correct_text: X, tags: [X], chapter: X }],
    ...over,
  }) as AdminReportDetail;

describe('reports: what users wrote is only ever text', () => {
  it.each(Object.entries(kinds))('%s: list row and detail', (_, r) => {
    for (const el of [reportRow(r), reportDetail(detail(r))]) {
      expect(el.querySelector('img, script')).toBeNull();
      expect(el.textContent).toContain(X);
      for (const a of el.querySelectorAll('a')) expect(a.getAttribute('href')).toMatch(/^\/?[\w/-]+\/\?id=[\w%.-]+$/);
    }
  });
});

describe('reports: what is left out', () => {
  it('a class question says why there is nothing to see, and names no account', () => {
    const el = reportDetail(detail(kinds.question!, { person: null }));
    expect(el.textContent).toContain('問答牆是匿名的');
    expect(el.textContent).not.toContain('內容所屬帳號');
    expect(el.querySelector('a[href*="/users/"]')).toBeNull();
  });

  it('content or an account that is gone is said to be gone', () => {
    const el = reportDetail(detail({ ...base, kind: 'reply', target: null }, { person: null }));
    expect(el.textContent).toContain('內容已不存在');
    expect(el.textContent).toContain('帳號已不存在');
    const deleted = reportDetail(detail({ ...base, ...set, target: { ...set.target, title: null, shared: false, removed: true } }, { items: null }));
    expect(deleted.textContent).toContain('題目集已刪除');
    expect(deleted.textContent).toContain('檢舉當時的內容');
  });

  it('turning the link off is offered only for a set whose link is on', () => {
    expect(canStopShare(detail(kinds.question_set!))).toBe(true);
    expect(canStopShare(detail({ ...base, ...set, target: { ...set.target, shared: false } }))).toBe(false);
    expect(canStopShare(detail(kinds.reply!))).toBe(false);
  });
});
