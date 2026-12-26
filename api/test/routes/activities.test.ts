import { d1 } from '../pg';
/** Question bank (T-QST-01～06). */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { createQuestion, drainAlarms, liveCourse, playQuestion } from '../helpers/live';

describe('create and validate (T-QST-01～05)', () => {
  it('creates a ready single-choice question with options and a key', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    expect(q).toMatchObject({ kind: 'question', status: 'ready', title: 'Q1', anonymous: false, rev: 0 });
    expect(q.items[0]?.options.map((o) => [o.label, o.is_correct])).toEqual([
      ['A', false],
      ['B', true],
      ['C', false],
      ['D', false],
    ]);
  });

  it('ready needs a prompt, ≥ 2 options, ≤ 1 key for single; drafts may be incomplete', async () => {
    const lc = await liveCourse(0);
    const bad = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { items: [{ type: 'single', prompt: '', options: [{ label: 'A', is_correct: true }] }] },
      headers: lc.staffHeaders,
    });
    expect(await bad.json()).toMatchObject({
      error: {
        code: 'common.errValidation',
        fields: { 'items.0.prompt': 'activities.validation.promptRequired', 'items.0.options': 'activities.validation.needTwoOptions' },
      },
    });
    const twoKeys = await call('POST', `/courses/${lc.cid}/activities`, {
      body: {
        items: [
          {
            type: 'single',
            prompt: 'x',
            options: [
              { label: 'A', is_correct: true },
              { label: 'B', is_correct: true },
            ],
          },
        ],
      },
      headers: lc.staffHeaders,
    });
    expect((await twoKeys.json<{ error: { fields: Record<string, string> } }>()).error.fields['items.0.options']).toBe(
      'activities.validation.singleOneCorrect',
    );
    const draft = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { status: 'draft', items: [{ type: 'single', prompt: '' }] },
      headers: lc.staffHeaders,
    });
    expect(await draft.json()).toMatchObject({ status: 'draft', title: '未命名題目' });
    const text = await createQuestion(lc, {}, { type: 'text', prompt: 'Explain', options: [] });
    expect(text.items[0]?.type).toBe('text');
  });

  it('rejects a folder from another course and too many options', async () => {
    const lc = await liveCourse(0);
    const other = await liveCourse(0);
    const f = await (
      await call('POST', `/courses/${other.cid}/folders`, { body: { name: 'x' }, headers: other.staffHeaders })
    ).json<{ id: string }>();
    const res = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { folder_id: f.id, items: [{ type: 'text', prompt: 'x' }] },
      headers: lc.staffHeaders,
    });
    expect((await res.json<{ error: { fields: Record<string, string> } }>()).error.fields.folder_id).toBe(
      'activities.validation.folderNotFound',
    );
    const many = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { items: [{ type: 'multi', prompt: 'x', options: Array.from({ length: 21 }, (_, i) => ({ label: String(i) })) }] },
      headers: lc.staffHeaders,
    });
    expect(many.status).toBe(400);
  });
});

describe('visibility (S-LIVE-01, T-CRS-08)', () => {
  it('students list only played activities and never see the key before reveal', async () => {
    const lc = await liveCourse(1);
    const sh = await bearer(lc.students[0] ?? lc.teacher);
    const hidden = await createQuestion(lc, { title: 'not yet' });
    const played = await createQuestion(lc, { title: 'played' });
    await playQuestion(lc, played);
    const list = await (await call('GET', `/courses/${lc.cid}/activities`, { headers: sh })).json<{ results: { id: string }[] }>();
    expect(list.results.map((r) => r.id)).toEqual([played.id]);
    expect((await call('GET', `/activities/${hidden.id}`, { headers: sh })).status).toBe(404);
    const view = await (
      await call('GET', `/activities/${played.id}`, { headers: sh })
    ).json<{ items: { options: Record<string, unknown>[] }[] }>();
    expect(view.items[0]?.options.every((o) => !('is_correct' in o))).toBe(true);
    await call('PATCH', `/activities/${played.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    // Revealed while open: still hidden from a student who has not answered.
    const read = async () =>
      (await (await call('GET', `/activities/${played.id}`, { headers: sh })).json<{ items: { options: { is_correct?: boolean }[] }[] }>())
        .items[0]?.options ?? [];
    expect((await read()).every((o) => !('is_correct' in o))).toBe(true);
    expect((await call('GET', `/activities/${played.id}/stats`, { headers: sh })).status).toBe(403);
    await call('POST', `/activities/${played.id}/close`, { headers: lc.staffHeaders });
    // Closing: hand-ins are still taken in the grace, so it stays hidden until the run settled.
    expect((await read()).every((o) => !('is_correct' in o))).toBe(true);
    await drainAlarms(lc.stub);
    expect((await read()).some((o) => o.is_correct === true)).toBe(true);
  });

  it('closed activities are hidden from students when history is off', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    await d1.prepare(`UPDATE courses SET student_history_enabled = 0 WHERE id = ?`).bind(lc.cid).run();
    const sh = await bearer(lc.students[0] ?? lc.teacher);
    expect((await call('GET', `/activities/${q.id}`, { headers: sh })).status).toBe(404);
  });
});

describe('edit, duplicate, delete (T-QST-06)', () => {
  it('edits content with rev locking while ready; freezes content once played', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    const ok = await call('PUT', `/activities/${q.id}`, {
      body: {
        rev: 0,
        title: 'Renamed',
        items: [
          {
            type: 'multi',
            prompt: 'Pick',
            options: [
              { label: 'X', is_correct: true },
              { label: 'Y', is_correct: true },
            ],
          },
        ],
      },
      headers: lc.staffHeaders,
    });
    expect(await ok.json()).toMatchObject({ title: 'Renamed', rev: 1, items: [{ type: 'multi' }] });
    expect(await errCode(await call('PUT', `/activities/${q.id}`, { body: { rev: 0, title: 'x' }, headers: lc.staffHeaders }))).toBe(
      'common.errConflict',
    );
    await playQuestion(lc, { ...q, rev: 1 });
    expect(
      await errCode(
        await call('PUT', `/activities/${q.id}`, { body: { rev: 1, items: [{ type: 'text', prompt: 'x' }] }, headers: lc.staffHeaders }),
      ),
    ).toBe('live.errNotEditable');
    expect((await call('PUT', `/activities/${q.id}`, { body: { rev: 1, title: 'Live rename' }, headers: lc.staffHeaders })).status).toBe(
      200,
    );
  });

  it('cannot delete while live (live.errStillOpen); can after settle; duplicate makes a fresh ready copy', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    expect(await errCode(await call('DELETE', `/activities/${q.id}`, { headers: lc.staffHeaders }))).toBe('live.errStillOpen');
    const dup = await (
      await call('POST', `/activities/${q.id}/duplicate`, { headers: lc.staffHeaders })
    ).json<{ id: string; status: string; items: { options: unknown[] }[] }>();
    expect(dup.status).toBe('ready');
    expect(dup.id).not.toBe(q.id);
    expect(dup.items[0]?.options).toHaveLength(4);
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    expect((await call('DELETE', `/activities/${q.id}`, { headers: lc.staffHeaders })).status).toBe(204);
    expect((await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).status).toBe(404);
  });
});
