/** Handing in feedback, joining and leaving, and published questions (docs/11-mcp-server.md §4.2). */
import { describe, expect, it } from 'vitest';
import { MCP_ALL_SCOPES, type McpCallInput, type McpGatewayRpc } from '../../api/src/mcp/contract';
import { TOOLS } from '../src/tools';
import { apiFor } from '../src/tools/api';
import type { Row } from '../src/tools/shape';

const ID = '3f0c1a52-6d6e-4b8a-9a53-0f3f5a0c7e11';

function fakeApi(answer: (input: McpCallInput) => unknown, scopes: readonly string[] = MCP_ALL_SCOPES) {
  const calls: McpCallInput[] = [];
  const gateway = {
    call: (_ticket: string, input: McpCallInput) => {
      calls.push(input);
      return Promise.resolve({ ok: true, data: { status: 200, body: answer(input) } });
    },
  } as unknown as McpGatewayRpc;
  return { calls, api: apiFor(gateway, 'ticket', scopes, undefined, 'https://unicou.app', Promise.resolve(true)) };
}
const run = (name: string, args: Row, api: ReturnType<typeof fakeApi>['api']) => {
  const tool = TOOLS.find((t) => t.name === name);
  if (!tool) throw new Error(`no tool ${name}`);
  return tool.run(tool.input.parse(args), api);
};
/** A preview is sent as POST and changes nothing. */
const writes = (calls: McpCallInput[]) => calls.filter((c) => c.method !== 'GET' && !c.path.endsWith(':preview'));

describe('asking first', () => {
  const assignments = () => ({ results: [{ id: ID, title: 'Essay' }] });

  it('a response to feedback shows what will be sent, and sends only that', async () => {
    const { api, calls } = fakeApi(assignments);
    const args = { course_id: ID, assignment_id: ID, point: 'Structure', note: 'I will outline first.' };
    const first = await run('respond_to_feedback', args, api);
    expect(first).toMatchObject({ needs_confirmation: true, will: { assignment: 'Essay', point: 'Structure' } });
    expect(writes(calls)).toEqual([]);
    await run('respond_to_feedback', { ...args, confirm: first.confirm }, api);
    expect(writes(calls)).toMatchObject([
      { method: 'PUT', path: `/assignments/${ID}/my-feedback/response`, body: { point: 'Structure', note: 'I will outline first.' } },
    ]);
  });

  it('joining and leaving wait for the user', async () => {
    const { api, calls } = fakeApi(() => ({ course_id: ID, already_member: false, title: 'Calculus' }));
    const join = await run('join_course', { code: 'ABC123' }, api);
    const leave = await run('leave_course', { course_id: ID }, api);
    expect(leave).toMatchObject({ needs_confirmation: true, will: { course: 'Calculus' } });
    expect(writes(calls)).toEqual([]);
    await run('join_course', { code: 'ABC123', confirm: join.confirm }, api);
    await run('leave_course', { course_id: ID, confirm: leave.confirm }, api);
    expect(writes(calls).map((c) => [c.path, c.body])).toEqual([
      ['/courses/join', { code: 'ABC123' }],
      [`/courses/${ID}/leave`, undefined],
    ]);
  });
});

describe('published questions', () => {
  const answer = ({ path }: McpCallInput) =>
    path.endsWith('/my-response')
      ? {
          submission: { total_score: 87 },
          results: [{ item_id: 'i', score: 87, is_correct: true, answer: { text: 'x', file_id: 'f', file_url: 'https://signed' } }],
        }
      : { id: ID, title: 'Quiz', items: [{ id: 'i', prompt: '?', media_file_id: 'm', options: [{ id: 'o', label: 'A' }] }] };

  it('carry no file links, and scores only with the permission to read grades', async () => {
    const text = async (scopes: string[]) =>
      JSON.stringify(await run('get_released_question', { activity_id: ID }, fakeApi(answer, scopes).api));
    const without = await text(['student:work']);
    expect(without).not.toContain('signed');
    expect(without).not.toContain('"f"');
    expect(without).not.toContain('87');
    expect(without).toContain('has_file');
    expect(await text(['student:work', 'student:records'])).toContain('87');
  });
});
