/** The ticket for a picture: what is asked for, and what the app is told to do with it. */
import { afterEach, describe, expect, it, vi } from 'vitest';
import { MCP_ALL_SCOPES, type McpCallInput, type McpGatewayRpc } from '../../api/src/mcp/contract';
import { apiFor, failure } from '../src/tools/api';
import { TOOLS } from '../src/tools';
import { readable, type Row } from '../src/tools/shape';

const ID = '3f0c1a52-6d6e-4b8a-9a53-0f3f5a0c7e11';
const TICKET = 'aaa.bbb-_.ccc';

function fakeApi() {
  const calls: McpCallInput[] = [];
  const body = { file_id: ID, upload_url: `/api/v1/uploads/${ID}`, upload_token: TICKET, expires_in: 900, max_bytes: 10 };
  const gateway = {
    call: (_ticket: string, input: McpCallInput) => {
      calls.push(input);
      return Promise.resolve({ ok: true, data: { status: 201, body } });
    },
  } as unknown as McpGatewayRpc;
  return { calls, api: apiFor(gateway, 'ticket', MCP_ALL_SCOPES, undefined, 'https://unicou.app', Promise.resolve(true)) };
}
const run = (args: Row, api: ReturnType<typeof fakeApi>['api']) => {
  const tool = TOOLS.find((t) => t.name === 'request_picture_upload');
  if (!tool) throw new Error('no tool');
  return tool.run(tool.input.parse(args), api);
};
const png = { content_type: 'image/png', size: 10, name: 'fig 1.png' };

afterEach(() => {
  vi.restoreAllMocks();
});

describe('a ticket for a picture', () => {
  it('says where, with what and until when, as a line ready to run', async () => {
    const answer = await run({ purpose: 'question_set', ...png }, fakeApi().api);
    const url = `https://unicou.app/api/v1/uploads/${ID}`;
    expect(answer).toMatchObject({
      ...{ file_id: ID, method: 'PUT', upload_url: url },
      headers: [`Authorization: Upload ${TICKET}`, 'Content-Type: image/png'],
      curl: `curl -sS -X PUT -H "Authorization: Upload ${TICKET}" -H "Content-Type: image/png" -T "PATH_TO_PICTURE" "${url}"`,
    });
    expect((readable(answer) as Row).expires_at).toMatch(/\+08:00$/);
    expect(answer.next).toContain('add it in UniCou');
    expect(answer.secret).toContain('exactly this file');
  });

  it('is asked for by what the picture is for; a course is named only where there is one', async () => {
    const { api, calls } = fakeApi();
    await run({ purpose: 'question_set', course_id: ID, ...png }, api);
    await run({ purpose: 'course_question', course_id: ID, ...png }, api);
    await run({ purpose: 'course_option', course_id: ID, ...png }, api);
    expect(calls.map((c) => [c.method, c.path, c.body])).toEqual([
      ['POST', '/uploads', { purpose: 'set_media', ...png }],
      ['POST', '/uploads', { purpose: 'item_media', course_id: ID, ...png }],
      ['POST', '/uploads', { purpose: 'option_media', course_id: ID, ...png }],
    ]);
    await expect(run({ purpose: 'course_question', ...png }, api)).rejects.toThrow('course_id');
    for (const wrong of [{ purpose: 'set_media' }, { purpose: 'answer_image' }, { content_type: 'application/pdf' }, { size: 0 }])
      await expect(async () => run({ purpose: 'question_set', ...png, ...wrong }, api)).rejects.toThrow();
    expect(calls).toHaveLength(3);
  });

  it('is not logged', async () => {
    const lines = vi.spyOn(console, 'log').mockImplementation(() => undefined);
    await run({ purpose: 'question_set', ...png }, fakeApi().api);
    expect(lines).not.toHaveBeenCalled();
  });

  it('refusals say what to do', () => {
    const say = (status: number, error: Row) => failure(status, { error }).message;
    expect(say(413, { code: 'common.errPayloadTooLarge', max_bytes: 0 })).toContain('uploads are still open');
    expect(say(413, { code: 'common.errPayloadTooLarge', max_bytes: 65536 })).toContain('at most 65536 bytes');
    expect(say(409, { code: 'common.errLimitReached', what: 'set_media_files', max: 500 })).toContain('set_media_files (at most 500)');
  });
});
