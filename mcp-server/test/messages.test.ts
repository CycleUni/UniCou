/** Announcements, discussions and private messages (docs/11-mcp-server.md §4.3.5). */
import { describe, expect, it } from 'vitest';
import { MCP_ALL_SCOPES, type McpCallInput, type McpGatewayRpc } from '../../api/src/mcp/contract';
import { TOOLS } from '../src/tools';
import { apiFor } from '../src/tools/api';
import type { Row } from '../src/tools/shape';

const ID = '3f0c1a52-6d6e-4b8a-9a53-0f3f5a0c7e11';

function fakeApi(answer: (input: McpCallInput) => unknown) {
  const calls: McpCallInput[] = [];
  const gateway = {
    call: (_ticket: string, input: McpCallInput) => {
      calls.push(input);
      return Promise.resolve({ ok: true, data: { status: 200, body: answer(input) } });
    },
  } as unknown as McpGatewayRpc;
  return { calls, api: apiFor(gateway, 'ticket', MCP_ALL_SCOPES, undefined, 'https://unicou.app', Promise.resolve(true)) };
}
const run = (name: string, args: Row, api: ReturnType<typeof fakeApi>['api']) => {
  const tool = TOOLS.find((t) => t.name === name);
  if (!tool) throw new Error(`no tool ${name}`);
  return tool.run(tool.input.parse(args), api);
};
const writes = (calls: McpCallInput[]) => calls.filter((c) => c.method !== 'GET');
/** First the preview, then with its code. */
async function confirmedRun(name: string, args: Row, api: ReturnType<typeof fakeApi>['api']) {
  const first = await run(name, args, api);
  expect(first.needs_confirmation, name).toBe(true);
  return { first, done: await run(name, { ...args, confirm: first.confirm }, api) };
}

describe('messages', () => {
  it('a message is shown before it is sent, to whom and what', async () => {
    const { api, calls } = fakeApi(({ path }) =>
      path.endsWith(ID) ? { title: 'Calculus', student: { id: ID, display_name: 'Ann' } } : {},
    );
    const { first } = await confirmedRun('send_message', { course_id: ID, student_id: ID, body: 'Come by.' }, api);
    expect(first.will).toMatchObject({ to: { display_name: 'Ann' }, body: 'Come by.' });
    expect(writes(calls)).toMatchObject([{ method: 'POST', path: `/courses/${ID}/messages/${ID}`, body: { body: 'Come by.' } }]);
  });

  it('a student does not get as far as a preview while messages are closed', async () => {
    const { api, calls } = fakeApi(() => ({ open: false }));
    await expect(run('send_message_to_teacher', { course_id: ID, body: 'Hi' }, api)).rejects.toThrow('not opened');
    expect(writes(calls)).toEqual([]);
  });
});

describe('announcements and topics', () => {
  it('an edit sends the revision read at that moment and only what changes', async () => {
    const { api, calls } = fakeApi(() => ({ id: ID, rev: 4, title: 'Old', body: 'Text' }));
    const { first } = await confirmedRun('update_announcement', { announcement_id: ID, title: 'New' }, api);
    expect(first.will).toMatchObject({ now: { title: 'Old', body: 'Text' }, becomes: { title: 'New' } });
    expect(writes(calls)).toMatchObject([{ method: 'PATCH', body: { rev: 4, title: 'New' } }]);
  });

  it('a deletion says that attachments will not come back', async () => {
    const { api, calls } = fakeApi(() => ({ title: 'T', body: 'B', attachments: [{ name: 'plan.pdf' }] }));
    const first = await run('delete_announcement', { announcement_id: ID }, api);
    expect(first.will).toMatchObject({ attachments_lost: ['plan.pdf'] });
    expect(writes(calls)).toEqual([]);
  });

  it('a reply to be deleted is shown first, and one that is not there is refused', async () => {
    const { api, calls } = fakeApi(() => ({ title: 'Q', replies: [{ id: ID, body: 'Wrong room', author: { display_name: 'Bo' } }] }));
    const { first } = await confirmedRun('delete_reply', { discussion_id: ID, reply_id: ID }, api);
    expect(first.will).toMatchObject({ topic: 'Q', reply: { body: 'Wrong room', author: 'Bo' } });
    expect(writes(calls)).toMatchObject([{ method: 'DELETE', path: `/discussions/${ID}/replies/${ID}` }]);
    const none = fakeApi(() => ({ title: 'Q', replies: [] }));
    await expect(run('delete_reply', { discussion_id: ID, reply_id: ID }, none.api)).rejects.toThrow('no such reply');
  });

  it('keeps student numbers of classmates and staff out of a discussion', async () => {
    const { api } = fakeApi(() => ({
      id: ID,
      title: 'Q',
      replies: [{ id: 'r', body: 'x', author: { display_name: 'Ann', staff: false, student_no: 'S123' } }],
    }));
    const found = await run('get_discussion', { discussion_id: ID }, api);
    expect(JSON.stringify(found)).not.toContain('S123');
    expect(found.results).toMatchObject([{ author: 'Ann' }]);
  });
});
