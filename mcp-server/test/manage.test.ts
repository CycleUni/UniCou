/** The administrator's changes: what is shown before, and what is sent after. */
import { describe, expect, it } from 'vitest';
import { MCP_ALL_SCOPES, type McpCallInput, type McpGatewayRpc } from '../../api/src/mcp/contract';
import { TOOLS } from '../src/tools';
import { apiFor } from '../src/tools/api';
import type { Row } from '../src/tools/shape';

const ID = '3f0c1a52-6d6e-4b8a-9a53-0f3f5a0c7e11';

function fakeApi(answer: (input: McpCallInput) => unknown, status = 200) {
  const calls: McpCallInput[] = [];
  const gateway = {
    call: (_ticket: string, input: McpCallInput) => {
      calls.push(input);
      return Promise.resolve({ ok: true, data: { status, body: answer(input) } });
    },
  } as unknown as McpGatewayRpc;
  const writes = () => calls.filter((c) => c.method !== 'GET');
  return { calls, writes, api: apiFor(gateway, 'ticket', MCP_ALL_SCOPES, undefined, 'https://unicou.app', Promise.resolve(true)) };
}

async function run(name: string, args: Row, api: ReturnType<typeof fakeApi>['api']) {
  const tool = TOOLS.find((t) => t.name === name);
  if (!tool) throw new Error(`no tool ${name}`);
  return tool.run(tool.input.parse(args), api);
}

const user = { id: ID, display_name: 'Lin', role: 'student', is_banned: false, is_active: true, school: null, updated_at: 7 };

describe('update_user', () => {
  it('names the person and both values first, then sends only what changes with the lock', async () => {
    const { api, writes } = fakeApi(() => user);
    const first = await run('update_user', { user_id: ID, suspended: true }, api);
    expect(first).toMatchObject({
      needs_confirmation: true,
      will: { person: { display_name: 'Lin' }, changes: [{ field: 'suspended', now: false, then: true }] },
    });
    expect(writes()).toEqual([]);
    await run('update_user', { user_id: ID, suspended: true, confirm: first.confirm }, api);
    expect(writes()).toMatchObject([{ method: 'PATCH', body: { is_banned: true, expected_updated_at: 7 } }]);
    expect(Object.keys(writes()[0]?.body ?? {})).toEqual(['is_banned', 'expected_updated_at']);
  });

  it('offers no role, and leaves an administrator alone', async () => {
    const tool = TOOLS.find((t) => t.name === 'update_user');
    const parsed = tool?.input.parse({ user_id: ID, role: 'admin', admin_scope: 'super' });
    expect(parsed).not.toHaveProperty('role');
    expect(parsed).not.toHaveProperty('admin_scope');
    const { api, writes } = fakeApi(() => ({ ...user, role: 'admin' }));
    await expect(run('update_user', { user_id: ID, suspended: true }, api)).rejects.toThrow('administrator');
    expect(writes()).toEqual([]);
  });
});

describe('what cannot be done is said before asking', () => {
  it.each([
    ['approve_teacher_application', { application_id: ID }, { status: 'approved' }, 'already approved'],
    ['admin_assign_course_teacher', { course_id: ID, email: 'a@b.tw' }, { owner: { deleted: false } }, 'still has its teacher'],
    ['delete_school', { school_id: ID }, { results: [{ id: ID, member_count: 3 }] }, '3 accounts'],
    ['remove_site_notice', {}, { notice: null }, 'no site notice'],
    ['disable_reported_share', { report_id: ID }, { target: { shared: false } }, 'already off'],
  ])('%s', async (name, args, body, message) => {
    const { api, writes } = fakeApi(() => body);
    await expect(run(name, args, api)).rejects.toThrow(message);
    expect(writes()).toEqual([]);
  });
});

it('publishes a notice with its end as the API takes it', async () => {
  const { api, writes } = fakeApi(() => ({ notice: null }));
  const args = { message_zh: '維護', ends_at: '2026-09-14T09:00:00+08:00' };
  const first = await run('set_site_notice', args, api);
  expect(first).toMatchObject({ needs_confirmation: true, will: { notice_now: null } });
  await run('set_site_notice', { ...args, confirm: first.confirm }, api);
  expect(writes()[0]?.body).toEqual({ level: 'info', message_zh: '維護', ends_at: Date.UTC(2026, 8, 14, 1) });
});

it('says to reconnect when the sign-in is too old', async () => {
  const { api } = fakeApi(() => ({ error: { code: 'auth.errRecentSignInRequired' } }), 401);
  await expect(run('get_report', { report_id: ID }, api)).rejects.toThrow('reconnect');
});

it('shows the applicant address only to a connection that may read addresses', async () => {
  const application = { status: 'pending', user: { display_name: 'Lin', email: 'MAIL' } };
  const shown = async (scopes: string[]) => {
    const calls = fakeApi(() => application);
    const api = { ...calls.api, scopes };
    return JSON.stringify(await run('approve_teacher_application', { application_id: ID }, api));
  };
  expect(await shown(['admin:manage'])).not.toContain('MAIL');
  expect(await shown(['admin:manage', 'admin:people'])).toContain('MAIL');
});
