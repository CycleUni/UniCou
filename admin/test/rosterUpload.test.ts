import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { SyncRow } from '../src/lib/enrolments';
import { chosenFile, uploadRoster } from '../src/lib/rosterUpload';

beforeEach(() => {
  document.body.innerHTML = '';
  HTMLDialogElement.prototype.showModal = function (this: HTMLDialogElement) {
    this.setAttribute('open', '');
  };
  HTMLDialogElement.prototype.close = function (this: HTMLDialogElement) {
    this.removeAttribute('open');
  };
});

// 25 courses: two batches.
const rows: SyncRow[] = Array.from({ length: 25 }, (_, i) => ({ course_code: `C${i}`, course_title: 'T', role: 'student', email: 's@x.tw' }));
const summary = { courses: 1, courses_created: 1, added: 2, removed: 3, results: [{ course_code: 'C0', errors: [{ email: 'e@x.tw', error: 'common.errInternal' }] }] };

function start(answer: () => Promise<Response> = async () => new Response(JSON.stringify(summary), { status: 200 })) {
  const fetch = vi.fn(answer);
  vi.stubGlobal('fetch', fetch);
  const controls = [{ disabled: false }, { disabled: false }];
  const school = { id: 's1', name: 'North High' };
  const done = uploadRoster({ school, term: '1151', rows, controls, progress: () => {} });
  const answerDialog = (ok: boolean) => document.querySelectorAll<HTMLButtonElement>('dialog button')[ok ? 1 : 0]!.click();
  return { fetch, controls, school, done, answerDialog };
}

describe('uploadRoster', () => {
  it('asks first, naming school, term, courses and rows, and sends nothing when declined', async () => {
    const { fetch, controls, done, answerDialog } = start();
    const text = document.querySelector('dialog')!.textContent;
    for (const part of ['North High', '1151', '25 門課', '25 列']) expect(text).toContain(part);
    expect(controls.map((c) => c.disabled)).toEqual([true, true]);
    answerDialog(false);
    expect(await done).toBeNull();
    expect(fetch).not.toHaveBeenCalled();
    expect(controls.map((c) => c.disabled)).toEqual([false, false]);
  });

  it('sends every batch to the school taken at the start, with the controls locked', async () => {
    const locked: boolean[] = [];
    const started = start(async () => {
      locked.push(started.controls.every((c) => c.disabled));
      // What a change of the picker would do to a shared variable.
      started.school.id = 'other';
      return new Response(JSON.stringify(summary), { status: 200 });
    });
    started.answerDialog(true);
    const total = await started.done;
    expect(started.fetch.mock.calls.map((c) => String((c as unknown[])[0]).replace(/^.*\/admin/, ''))).toEqual(['/schools/s1/roster-sync', '/schools/s1/roster-sync']);
    expect(locked).toEqual([true, true]);
    expect(total).toMatchObject({ courses: 2, created: 2, added: 4, removed: 6 });
    expect(total!.issues).toHaveLength(2);
    expect(started.controls.map((c) => c.disabled)).toEqual([false, false]);
  });

  it('unlocks the controls after a failed batch', async () => {
    const { controls, done, answerDialog } = start(async () => new Response('{}', { status: 500 }));
    answerDialog(true);
    await expect(done).rejects.toThrow();
    expect(controls.map((c) => c.disabled)).toEqual([false, false]);
  });
});

describe('chosenFile', () => {
  const file = (email: string) => new File([`課號,課名,身分,Email\nC1,T,學生,${email}\n`], 'a.csv');

  it('forgets the rows, and a file still being read, when cleared', async () => {
    const choice = chosenFile();
    await choice.pick(file('a@x.tw'));
    expect(choice.rows).toHaveLength(1);
    choice.clear();
    expect(choice.rows).toEqual([]);
    const reading = choice.pick(file('b@x.tw'));
    choice.clear();
    expect(await reading).toBeNull();
    expect(choice.rows).toEqual([]);
  });
});
