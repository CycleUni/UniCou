/** What a course change tells each member's Home (homeNudge.ts): the row /me/home would list, or a bare nudge. */
import { describe, expect, it } from 'vitest';
import { homeNudgesFor, homeUnitId, type HomeChange, type HomeNudgeInput } from '../../src/durable-objects/live/homeNudge';

const sheet = { id: 'at1', title: '第 3 週點名', status: 'open', opened_at: 10, closes_at: 99, show_on_home: true };
const exam = { id: 'x1', kind: 'exam', title: '期中考', status: 'open', opened_at: 20, ends_at: null };
const question = { id: 'q1', kind: 'question', title: '第一題', status: 'open', opened_at: 30, ends_at: null };

function input(changes: [string, HomeChange][], over: Partial<HomeNudgeInput> = {}): HomeNudgeInput {
  return {
    courseId: 'c1',
    courseTitle: '微積分',
    visibleToStudents: true,
    changes: new Map(changes),
    sheets: new Map([[sheet.id, sheet]]),
    activities: new Map([
      [exam.id, exam],
      [question.id, question],
    ]),
    ...over,
  };
}

describe('homeNudgesFor', () => {
  it('an opened sheet: the full row, done as the course says', () => {
    const [n] = homeNudgesFor(input([['at1', { kind: 'attendance', op: 'open' }]]), 'student', new Set(['at1']));
    expect(n).toEqual({
      course_id: 'c1',
      kind: 'attendance',
      op: 'upsert',
      item: {
        course_id: 'c1',
        course_title: '微積分',
        role: 'student',
        done: true,
        kind: 'attendance',
        id: 'at1',
        title: '第 3 週點名',
        activity_kind: null,
        phase: 'open',
        opened_at: 10,
        ends_at: 99,
      },
    });
  });

  it('closed → remove by id; a reset → bare', () => {
    const out = homeNudgesFor(
      input([
        ['at1', { kind: 'attendance', op: 'close' }],
        ['q1', { kind: 'activity', op: 'refetch' }],
      ]),
      'student',
    );
    expect(out).toEqual([
      { course_id: 'c1', kind: 'attendance', op: 'remove', id: 'at1' },
      { course_id: 'c1', kind: 'activity' },
    ]);
  });

  it("a student's exam is bare (their own window decides); staff get the row", () => {
    const changes: [string, HomeChange][] = [['x1', { kind: 'activity', op: 'open' }]];
    expect(homeNudgesFor(input(changes), 'student')).toEqual([{ course_id: 'c1', kind: 'activity' }]);
    expect(homeNudgesFor(input(changes), 'owner')).toMatchObject([{ op: 'upsert', item: { id: 'x1', title: '期中考', role: 'owner' } }]);
  });

  it('students get nothing for a hidden course or a sheet kept off Home; staff still get the row', () => {
    const open: [string, HomeChange][] = [['at1', { kind: 'attendance', op: 'open' }]];
    expect(homeNudgesFor(input(open, { visibleToStudents: false }), 'student')).toEqual([]);
    const offHome = input(open, { sheets: new Map([[sheet.id, { ...sheet, show_on_home: false }]]) });
    expect(homeNudgesFor(offHome, 'student')).toEqual([]);
    expect(homeNudgesFor(offHome, 'ta')).toMatchObject([{ op: 'upsert', item: { id: 'at1', role: 'ta' } }]);
  });

  it('opened but no longer open (or gone) by the time it is read → remove', () => {
    const out = homeNudgesFor(
      input([['at1', { kind: 'attendance', op: 'open' }]], { sheets: new Map([[sheet.id, { ...sheet, status: 'settling' }]]) }),
      'student',
    );
    expect(out).toEqual([{ course_id: 'c1', kind: 'attendance', op: 'remove', id: 'at1' }]);
    expect(homeNudgesFor(input([['q9', { kind: 'activity', op: 'open' }]]), 'student')).toEqual([
      { course_id: 'c1', kind: 'activity', op: 'remove', id: 'q9' },
    ]);
  });

  it('homeUnitId reads `<kind>_id`', () => {
    expect(homeUnitId('attendance', { attendance_id: 'at1' })).toBe('at1');
    expect(homeUnitId('activity', { attendance_id: 'at1' })).toBeNull();
    expect(homeUnitId(undefined, { activity_id: 'q1' })).toBeNull();
  });
});
