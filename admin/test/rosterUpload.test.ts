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
const summary = {
  courses: 1,
  courses_created: 1,
  added: 2,
  removed: 3,
  results: [{ course_code: 'C0', removed: 3, errors: [{ email: 'e@x.tw', error: 'common.errInternal' }] }],
};

const waitForDialog = () =>
  vi.waitFor(() => {
    const dlg = document.querySelector('dialog');
    if (!dlg) throw new Error('waiting for dialog');
    return dlg;
  });

const parsedBodies = (fetch: { mock: { calls: unknown[][] } }) =>
  fetch.mock.calls.map((c) => JSON.parse(String((c[1] as RequestInit | undefined)?.body ?? '{}')) as { dry_run?: boolean });

function start(
  answer: (url: string, init?: RequestInit) => Promise<Response> = async () => new Response(JSON.stringify(summary), { status: 200 }),
  uploadRows: SyncRow[] = rows,
) {
  const fetch = vi.fn(answer);
  vi.stubGlobal('fetch', fetch);
  const controls = [{ disabled: false }, { disabled: false }];
  const school = { id: 's1', name: 'North High' };
  const stages: string[] = [];
  const done = uploadRoster({ school, term: '1151', rows: uploadRows, controls, progress: (s) => stages.push(s) });
  const answerDialog = (ok: boolean) => document.querySelectorAll<HTMLButtonElement>('dialog button')[ok ? 1 : 0]!.click();
  return { fetch, controls, school, stages, done, answerDialog };
}

describe('uploadRoster', () => {
  it('previews with dry_run first, confirms with add/remove details, and sends no real batch when declined', async () => {
    const { fetch, controls, stages, done, answerDialog } = start();
    const dlg = await waitForDialog();
    expect(stages[0]).toBe('檢查中…');
    expect(parsedBodies(fetch).map((b) => b.dry_run)).toEqual([true, true]);
    const text = dlg.textContent ?? '';
    for (const part of ['North High', '1151', '2 門課（新建 2）', '加入 4 人、移出 6 人', '失去課程存取權', '保留', 'C0：移出 3 人']) {
      expect(text).toContain(part);
    }
    expect(controls.map((c) => c.disabled)).toEqual([true, true]);
    answerDialog(false);
    expect(await done).toBeNull();
    expect(fetch).toHaveBeenCalledTimes(2);
    expect(stages.at(-1)).toBe('');
    expect(controls.map((c) => c.disabled)).toEqual([false, false]);
  });

  it('sends preview and real batches to the school taken at the start, with the controls locked', async () => {
    const locked: boolean[] = [];
    const started = start(async () => {
      await null; // the first request leaves before `started` is set
      locked.push(started.controls.every((c) => c.disabled));
      // What a change of the picker would do to a shared variable.
      started.school.id = 'other';
      return new Response(JSON.stringify(summary), { status: 200 });
    });
    await waitForDialog();
    started.answerDialog(true);
    const total = await started.done;
    expect(started.fetch.mock.calls.map((c) => String(c[0]).replace(/^.*\/admin/, ''))).toEqual([
      '/schools/s1/roster-sync',
      '/schools/s1/roster-sync',
      '/schools/s1/roster-sync',
      '/schools/s1/roster-sync',
    ]);
    expect(parsedBodies(started.fetch).map((b) => b.dry_run)).toEqual([true, true, undefined, undefined]);
    expect(locked).toEqual([true, true, true, true]);
    expect(total).toMatchObject({ courses: 2, created: 2, added: 4, removed: 6 });
    expect(total!.issues).toHaveLength(2);
    expect(started.controls.map((c) => c.disabled)).toEqual([false, false]);
  });

  it('caps the removal course list at 10 and summarises the remaining courses', async () => {
    const manyRemovals = {
      courses: 12,
      courses_created: 0,
      added: 0,
      removed: 12,
      results: Array.from({ length: 12 }, (_, i) => ({ course_code: `M${i}`, removed: 1, errors: [] })),
    };
    const { done, answerDialog } = start(
      async () => new Response(JSON.stringify(manyRemovals), { status: 200 }),
      rows.slice(0, 12),
    );
    const dlg = await waitForDialog();
    const items = [...dlg.querySelectorAll('li')].map((li) => li.textContent);
    expect(items).toHaveLength(11);
    expect(items[0]).toBe('M0：移出 1 人');
    expect(items[9]).toBe('M9：移出 1 人');
    expect(items[10]).toBe('另有 2 門課');
    answerDialog(false);
    await done;
  });

  it('omits the removal warning when no student is removed', async () => {
    const noRemovals = { courses: 1, courses_created: 1, added: 2, removed: 0, results: [{ course_code: 'C0', removed: 0, errors: [] }] };
    const { done, answerDialog } = start(
      async () => new Response(JSON.stringify(noRemovals), { status: 200 }),
      rows.slice(0, 1),
    );
    const dlg = await waitForDialog();
    expect(dlg.textContent).toContain('加入 2 人、移出 0 人');
    expect(dlg.textContent).not.toContain('失去課程存取權');
    expect(dlg.querySelector('ul')).toBeNull();
    answerDialog(false);
    await done;
  });

  it('sends no real batch and opens no dialog when preview fails', async () => {
    const { fetch, controls, done } = start(async () => new Response('{}', { status: 500 }));
    await expect(done).rejects.toThrow();
    expect(document.querySelector('dialog')).toBeNull();
    expect(parsedBodies(fetch).map((b) => b.dry_run)).toEqual([true]);
    expect(controls.map((c) => c.disabled)).toEqual([false, false]);
  });

  it('unlocks the controls after a failed real batch', async () => {
    const { controls, done, answerDialog } = start(async (_url, init) => {
      const body = JSON.parse(String(init?.body ?? '{}')) as { dry_run?: boolean };
      return body.dry_run ? new Response(JSON.stringify(summary), { status: 200 }) : new Response('{}', { status: 500 });
    });
    await waitForDialog();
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
