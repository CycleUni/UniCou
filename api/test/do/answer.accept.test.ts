/** SDD §10.4 acceptance rules — pure policy plus the HTTP path. */
import { describe, expect, it } from 'vitest';
import { acceptAnswer } from '../../src/durable-objects/live/policies/acceptAnswer';
import type { ActivityConfig } from '../../src/durable-objects/live/units/activity';
import { POLICY } from '../../src/lib/policy';

const cfg = (over: Partial<ActivityConfig> = {}): ActivityConfig => ({
  course_id: 'c',
  title: 't',
  kind: 'question',
  anonymous: false,
  allow_revise: false,
  revealed: false,
  show_names: false,
  duration_sec: 60,
  class_session_id: null,
  roster_count: 1,
  items: [
    {
      id: 's',
      type: 'single',
      prompt: 'p',
      max_chars: 1000,
      options: [
        { id: 'a', label: 'A', is_correct: false },
        { id: 'b', label: 'B', is_correct: true },
      ],
    },
    {
      id: 'm',
      type: 'multi',
      prompt: 'p',
      max_chars: 1000,
      options: [
        { id: 'x', label: 'X', is_correct: true },
        { id: 'y', label: 'Y', is_correct: true },
        { id: 'z', label: 'Z', is_correct: false },
      ],
    },
    {
      id: 'n',
      type: 'single',
      prompt: 'p',
      max_chars: 1000,
      options: [
        { id: 'p', label: 'P', is_correct: false },
        { id: 'q', label: 'Q', is_correct: false },
      ],
    },
    { id: 't', type: 'text', prompt: 'p', max_chars: 5, options: [] },
  ],
  ...over,
});
const base = { phase: 'open' as const, now: 1000, endsAt: 10_000, effectiveEndAt: null, closeReason: null, alreadyAnswered: false };

describe('acceptAnswer', () => {
  it('scores single / multi (all-or-nothing) and leaves keyless items null', () => {
    expect(acceptAnswer({ ...base, config: cfg(), itemId: 's', answer: { options: ['b'] } })).toMatchObject({ ok: true, isCorrect: 1 });
    expect(acceptAnswer({ ...base, config: cfg(), itemId: 's', answer: { options: ['a'] } })).toMatchObject({ ok: true, isCorrect: 0 });
    expect(acceptAnswer({ ...base, config: cfg(), itemId: 'm', answer: { options: ['y', 'x'] } })).toMatchObject({
      ok: true,
      isCorrect: 1,
      answerJson: '{"options":["x","y"]}',
    });
    expect(acceptAnswer({ ...base, config: cfg(), itemId: 'm', answer: { options: ['x'] } })).toMatchObject({ ok: true, isCorrect: 0 });
    expect(acceptAnswer({ ...base, config: cfg(), itemId: 'n', answer: { options: ['p'] } })).toMatchObject({ ok: true, isCorrect: null });
  });

  it('validates shape: unknown/duplicate options, single with two, text length in code points', () => {
    const bad = (itemId: string, answer: { options: string[] } | { text: string }) =>
      acceptAnswer({ ...base, config: cfg(), itemId, answer });
    expect(bad('s', { options: ['nope'] })).toMatchObject({ ok: false, code: 'live.errInvalidAnswer' });
    expect(bad('s', { options: ['a', 'b'] })).toMatchObject({ ok: false, code: 'live.errInvalidAnswer' });
    expect(bad('m', { options: ['x', 'x'] })).toMatchObject({ ok: false, code: 'live.errInvalidAnswer' });
    expect(bad('s', { text: 'hi' })).toMatchObject({ ok: false, code: 'live.errInvalidAnswer' });
    expect(bad('t', { text: '   ' })).toMatchObject({ ok: false, code: 'live.errInvalidAnswer' });
    expect(bad('t', { text: '😀😀😀😀😀' })).toMatchObject({ ok: true, isCorrect: null }); // 5 code points
    expect(bad('t', { text: '一二三四五六' })).toMatchObject({ ok: false });
    expect(bad('missing', { options: ['a'] })).toMatchObject({ ok: false, code: 'live.errInvalidAnswer' });
  });

  it('timing: ends_at + grace accepted, then live.errTimeUp; closing uses its own effective end', () => {
    const c = cfg();
    expect(
      acceptAnswer({ ...base, now: 10_000 + POLICY.LIVE_SUBMIT_GRACE_MS, config: c, itemId: 's', answer: { options: ['a'] } }).ok,
    ).toBe(true);
    expect(
      acceptAnswer({ ...base, now: 10_001 + POLICY.LIVE_SUBMIT_GRACE_MS, config: c, itemId: 's', answer: { options: ['a'] } }),
    ).toMatchObject({ code: 'live.errTimeUp' });
    const closing = { ...base, phase: 'closing' as const, endsAt: null, effectiveEndAt: 5000 };
    expect(
      acceptAnswer({
        ...closing,
        now: 5000 + POLICY.LIVE_SUBMIT_GRACE_MS,
        closeReason: 'manual',
        config: c,
        itemId: 's',
        answer: { options: ['a'] },
      }).ok,
    ).toBe(true);
    expect(
      acceptAnswer({
        ...closing,
        now: 5001 + POLICY.LIVE_SUBMIT_GRACE_MS,
        closeReason: 'manual',
        config: c,
        itemId: 's',
        answer: { options: ['a'] },
      }),
    ).toMatchObject({ code: 'live.errClosed' });
    expect(acceptAnswer({ ...base, phase: 'flushing', config: c, itemId: 's', answer: { options: ['a'] } })).toMatchObject({
      code: 'live.errClosed',
    });
  });

  it('one answer unless allow_revise', () => {
    expect(acceptAnswer({ ...base, alreadyAnswered: true, config: cfg(), itemId: 's', answer: { options: ['a'] } })).toMatchObject({
      code: 'live.errAlreadyAnswered',
    });
    expect(
      acceptAnswer({ ...base, alreadyAnswered: true, config: cfg({ allow_revise: true }), itemId: 's', answer: { options: ['a'] } }).ok,
    ).toBe(true);
  });
});
