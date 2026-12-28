import { describe, expect, it } from 'vitest';
import type { McpCallInput, McpGatewayRpc } from '../../api/src/mcp/contract';
import { TOOLS } from '../src/tools';
import { apiFor } from '../src/tools/api';
import { render, type Row } from '../src/tools/shape';

const ID = '3f0c1a52-6d6e-4b8a-9a53-0f3f5a0c7e11';
const OTHER = '3f0c1a52-6d6e-4b8a-9a53-0f3f5a0c7e12';

function fakeApi(body: (input: McpCallInput) => unknown) {
  const calls: McpCallInput[] = [];
  const gateway = {
    call: (_ticket: string, input: McpCallInput) => {
      calls.push(input);
      return Promise.resolve({ ok: true, data: { status: 200, body: body(input) } });
    },
  } as unknown as McpGatewayRpc;
  return {
    calls,
    api: apiFor(gateway, 'ticket', ['me:library', 'me:settings', 'me:social'], undefined, 'https://unicou.app', Promise.resolve(true)),
  };
}
const run = (name: string, args: Row, api: ReturnType<typeof fakeApi>['api']) => {
  const tool = TOOLS.find((t) => t.name === name);
  if (!tool) throw new Error(`no tool ${name}`);
  return tool.run(tool.input.parse(args), api);
};
const writes = (calls: McpCallInput[]) => calls.filter((c) => c.method !== 'GET').map((c) => [c.method, c.path, c.body]);

const set = () => ({
  id: ID,
  title: 'One',
  rev: 3,
  shared: true,
  share: null,
  progress: { [ID]: { last_correct: false, wrong_count: 2, at: 1 } },
  items: [
    { id: ID, type: 'text', prompt: 'Why?', options: [] },
    { id: OTHER, type: 'text', prompt: 'How?', options: [] },
  ],
});

describe('question sets', () => {
  it('an edit asks first and sends the whole list with the ids kept', async () => {
    const { api, calls } = fakeApi(set);
    const args = { set_id: ID, change_questions: [{ id: OTHER, prompt: 'When?' }], remove_question_ids: [ID] };
    const first = await run('update_question_set', args, api);
    expect(first).toMatchObject({
      will: { set: 'One', changed: [{ question: 'How?', now: { prompt: 'How?' }, new: { prompt: 'When?' } }], removed: ['Why?'] },
    });
    expect(writes(calls)).toEqual([]);
    await run('update_question_set', { ...args, confirm: first.confirm }, api);
    expect(writes(calls)).toEqual([
      ['PATCH', `/me/question-sets/${ID}`, { rev: 3, items: [{ id: OTHER, type: 'text', prompt: 'When?', options: [] }] }],
    ]);
    await expect(run('update_question_set', { set_id: ID, remove_question_ids: [crypto.randomUUID()] }, api)).rejects.toThrow(
      'Not in this set',
    );
  });

  it('a set too large to keep is said to be beyond undoing', async () => {
    const big = () => ({ ...set(), items: Array.from({ length: 40 }, () => ({ id: ID, prompt: 'x'.repeat(2000) })) });
    const first = await run('delete_question_set', { set_id: ID }, fakeApi(big).api);
    expect((first.will as Row).can_be_taken_back).toMatch(/cannot be undone/);
  });

  it('questions are added without reading or sending the rest', async () => {
    const { api, calls } = fakeApi(() => ({ id: ID, title: 'One', item_count: 102, item_ids: [ID, OTHER] }));
    const questions = [
      {
        type: 'multi',
        prompt: 'Which?',
        chapter: '第一部分',
        media_file_id: ID,
        options: [{ label: 'a', media_file_id: OTHER }, { label: 'b' }],
      },
      { type: 'text', prompt: 'Why?' },
    ];
    expect(await run('add_questions_to_set', { set_id: ID, questions }, api)).toEqual({ id: ID, title: 'One', item_count: 102, added: 2 });
    expect(calls).toHaveLength(1);
    expect(calls[0]).toMatchObject({ method: 'POST', path: `/me/question-sets/${ID}/items`, body: { items: questions } });
  });

  it('a changed option keeps its picture unless told otherwise, and the loss of one is said', async () => {
    const options = [
      { id: 'a', label: 'A', is_correct: true, media_file_id: ID },
      { id: 'b', label: 'B', is_correct: false, media_file_id: null },
    ];
    const pictured = () => ({ ...set(), items: [{ id: ID, type: 'single', prompt: 'Which?', media_file_id: OTHER, options }] });
    const change = async (changes: Row) => {
      const { api, calls } = fakeApi(pictured);
      const args = { set_id: ID, change_questions: [{ id: ID, ...changes }] };
      const first = await run('update_question_set', args, api);
      await run('update_question_set', { ...args, confirm: first.confirm }, api);
      return { will: first.will as Row, item: (calls.at(-1)?.body?.items as Row[])[0] };
    };
    const renamed = await change({
      options: [
        { id: 'a', label: 'A2', is_correct: true },
        { label: 'C', is_correct: false },
      ],
    });
    expect(renamed.item).toMatchObject({ media_file_id: OTHER, options: [{ label: 'A2', media_file_id: ID }, { label: 'C' }] });
    expect(renamed.will).not.toHaveProperty('pictures_removed');
    const without = await change({ media_file_id: null, options: [{ id: 'a', label: 'A', is_correct: true, media_file_id: null }] });
    expect(without.item).toMatchObject({ media_file_id: null, options: [{ media_file_id: null }] });
    expect(without.will).toMatchObject({ pictures_removed: 2 });

    const { results } = await run('get_question_set', { set_id: ID }, fakeApi(pictured).api);
    expect(results).toMatchObject([{ media_file_id: OTHER, options: [{ media_file_id: ID }, { label: 'B' }] }]);
    expect((results as { options: Row[] }[])[0]?.options[1]).not.toHaveProperty('media_file_id');
  });

  it('a set of 500 questions is read to the end', async () => {
    const items = Array.from({ length: 500 }, (_, i) => ({ id: String(i), type: 'text', prompt: '題'.repeat(200), options: [] }));
    const { api } = fakeApi(() => ({ ...set(), items }));
    const seen: unknown[] = [];
    let cursor: unknown;
    do {
      const text = render(await run('get_question_set', { set_id: ID, limit: 50, ...(cursor ? { cursor } : {}) }, api));
      const page = JSON.parse(text) as { truncated?: string; results: Row[]; next_cursor: string | null };
      expect(page.truncated).toBeUndefined();
      seen.push(...page.results.map((q) => q.id));
      cursor = page.next_cursor;
    } while (cursor);
    expect(seen).toEqual(items.map((i) => i.id));
  });

  it('adds up practice results, keeps the others and records one round', async () => {
    const { api, calls } = fakeApi(set);
    await run('save_question_set_progress', { set_id: ID, results: [{ item_id: ID, correct: false }] }, api);
    expect(calls.at(-1)?.body).toMatchObject({
      items: { [ID]: { last_correct: false, wrong_count: 3 } },
      sessions: [{ scored: 1, right: 0, only_wrong: false }],
    });
  });

  it('adds to a course one question a call', async () => {
    const { api, calls } = fakeApi(() => ({ activity_ids: ['a'] }));
    const made = await run('add_question_set_to_course', { set_id: ID, course_id: ID, item_ids: [ID, OTHER, ID] }, api);
    expect(calls.map((c) => c.body?.item_ids)).toEqual([[ID], [OTHER]]);
    expect(made).toMatchObject({ added_activity_ids: ['a', 'a'] });
  });
});

describe('settings and friends', () => {
  const me = () => ({ email: 'MAIL', has_password: true, google_linked: true, display_name: 'A', school: null, periods: {} });

  it('show nothing of how the person signs in', async () => {
    const answer = await run('get_my_settings', {}, fakeApi(me).api);
    expect(JSON.stringify(answer)).not.toMatch(/MAIL|password|google/);
  });

  it('send only the preferences given', async () => {
    const { api, calls } = fakeApi(me);
    await run('update_preferences', { notifications: { announcement: false } }, api);
    expect(writes(calls)).toEqual([['PATCH', '/me', { notify_prefs: { announcement: false } }]]);
  });

  it('nobody is added, blocked or reported before the user agrees', async () => {
    const answer = () => ({ friends: [{ user_id: ID, display_name: 'B' }], incoming: [{ user_id: ID }], relationship: 'none' });
    for (const [name, args] of [
      ['send_friend_request', { username: '@Amy' }],
      ['accept_friend_request', { user_id: ID }],
      ['remove_friend', { user_id: ID }],
      ['block_user', { user_id: ID }],
      ['report_content', { target_kind: 'user', target_id: ID, reason: 'spam' }],
    ] as const) {
      const { api, calls } = fakeApi(answer);
      expect(await run(name, args, api)).toMatchObject({ needs_confirmation: true });
      expect(writes(calls), name).toEqual([]);
    }
    const { api, calls } = fakeApi(answer);
    const first = await run('send_friend_request', { username: '@Amy' }, api);
    await run('send_friend_request', { username: '@Amy', confirm: first.confirm }, api);
    expect(writes(calls)).toEqual([['POST', '/me/friends/requests', { username: 'amy' }]]);
  });
});
