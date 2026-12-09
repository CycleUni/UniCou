/** C-SYS-04 two-step uploads: ticket → streamed PUT (sniffed, write-once) → download token → private file. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { POLICY } from '../../src/lib/policy';
import { API, APP_ORIGIN, call, errCode, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { liveCourse } from '../helpers/live';

const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d, 0x49, 0x48, 0x44, 0x52, 1, 2, 3, 4]);

async function ticket(headers: Record<string, string>, body: Record<string, unknown>) {
  return call('POST', '/uploads', { body, headers });
}

function put(fid: string, token: string, body: Uint8Array, ct: string, extra: Record<string, string> = {}) {
  return app.request(
    `${API}/api/v1/uploads/${fid}`,
    {
      method: 'PUT',
      body,
      headers: {
        Authorization: `Upload ${token}`,
        'Content-Type': ct,
        'Content-Length': String(body.byteLength),
        Origin: APP_ORIGIN,
        ...extra,
      },
    },
    testEnv(),
  );
}

describe('uploads', () => {
  it('ticket → PUT → committed → download URL → file with private, sandboxed headers', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const t = await (
      await ticket(await bearer(st), {
        purpose: 'answer_image',
        course_id: lc.cid,
        content_type: 'image/png',
        size: PNG.byteLength,
        name: '作答.png',
      })
    ).json<{
      file_id: string;
      upload_token: string;
      upload_url: string;
    }>();
    expect(t.upload_url).toBe(`/api/v1/uploads/${t.file_id}`);
    const res = await put(t.file_id, t.upload_token, PNG, 'image/png');
    expect(res.status).toBe(201);
    expect(await env.UNICOU_DB.prepare(`SELECT status, size_bytes FROM files WHERE id = ?`).bind(t.file_id).first()).toEqual({
      status: 'committed',
      size_bytes: PNG.byteLength,
    });

    // write-once: a replayed PUT is 409
    expect(await errCode(await put(t.file_id, t.upload_token, PNG, 'image/png'))).toBe('upload.errAlreadyUploaded');

    const dl = await (await call('POST', `/uploads/${t.file_id}/download-url`, { headers: await bearer(st) })).json<{ url: string }>();
    const file = await app.request(`${API}${dl.url}`, {}, testEnv());
    expect(file.status).toBe(200);
    expect(file.headers.get('Content-Type')).toBe('image/png');
    expect(file.headers.get('Cache-Control')).toBe('private, max-age=300');
    expect(file.headers.get('Content-Security-Policy')).toBe('sandbox');
    expect(file.headers.get('X-Content-Type-Options')).toBe('nosniff');
    expect(file.headers.get('Content-Disposition')).toContain(`filename*=UTF-8''${encodeURIComponent('作答.png')}`);
    expect(new Uint8Array(await file.arrayBuffer())).toEqual(PNG);
  });

  it('rejects content that does not match the declared type, and oversize / wrong-type tickets', async () => {
    const lc = await liveCourse(1);
    const h = await bearer(lc.students[0] ?? lc.teacher);
    const t = await (
      await ticket(h, { purpose: 'answer_image', course_id: lc.cid, content_type: 'image/jpeg', size: PNG.byteLength })
    ).json<{ file_id: string; upload_token: string }>();
    expect(await errCode(await put(t.file_id, t.upload_token, PNG, 'image/jpeg'))).toBe('upload.errContentMismatch'); // PNG bytes declared as JPEG
    expect(await errCode(await ticket(h, { purpose: 'answer_image', course_id: lc.cid, content_type: 'image/gif', size: 10 }))).toBe(
      'upload.errTypeNotAllowed',
    );
    const big = await ticket(h, {
      purpose: 'answer_image',
      course_id: lc.cid,
      content_type: 'image/png',
      size: POLICY.IMAGE_MAX_BYTES + 1,
    });
    expect(big.status).toBe(413);
  });

  it('enforces the token: wrong file, wrong type header, more bytes than ticketed, missing token', async () => {
    const lc = await liveCourse(1);
    const h = await bearer(lc.students[0] ?? lc.teacher);
    const a = await (
      await ticket(h, { purpose: 'answer_image', course_id: lc.cid, content_type: 'image/png', size: PNG.byteLength })
    ).json<{ file_id: string; upload_token: string }>();
    const b = await (
      await ticket(h, { purpose: 'answer_image', course_id: lc.cid, content_type: 'image/png', size: PNG.byteLength })
    ).json<{ file_id: string; upload_token: string }>();
    expect(await errCode(await put(b.file_id, a.upload_token, PNG, 'image/png'))).toBe('upload.errTokenInvalid');
    expect(await errCode(await put(a.file_id, a.upload_token, PNG, 'image/webp'))).toBe('upload.errContentMismatch');
    const longer = new Uint8Array([...PNG, 9, 9]);
    expect((await put(a.file_id, a.upload_token, longer, 'image/png')).status).toBe(413);
    const none = await app.request(
      `${API}/api/v1/uploads/${a.file_id}`,
      { method: 'PUT', body: PNG, headers: { 'Content-Type': 'image/png', 'Content-Length': '20' } },
      testEnv(),
    );
    expect(await errCode(none)).toBe('upload.errTokenInvalid');
  });

  it('purpose decides who may upload; homework accepts any type and downloads as an attachment', async () => {
    const lc = await liveCourse(1);
    const sh = await bearer(lc.students[0] ?? lc.teacher);
    expect((await ticket(sh, { purpose: 'item_media', course_id: lc.cid, content_type: 'image/png', size: 10 })).status).toBe(403);
    expect(
      (await ticket(lc.staffHeaders, { purpose: 'answer_image', course_id: lc.cid, content_type: 'image/png', size: 10 })).status,
    ).toBe(403);
    const outsider = await liveCourse(0);
    expect(
      (await ticket(outsider.staffHeaders, { purpose: 'item_media', course_id: lc.cid, content_type: 'image/png', size: 10 })).status,
    ).toBe(404);

    const zip = new Uint8Array([0x50, 0x4b, 3, 4, 1, 2, 3]);
    const t = await (
      await ticket(sh, {
        purpose: 'assignment_submission',
        course_id: lc.cid,
        content_type: 'application/zip',
        size: zip.byteLength,
        name: 'hw.zip',
      })
    ).json<{ file_id: string; upload_token: string }>();
    expect((await put(t.file_id, t.upload_token, zip, 'application/zip')).status).toBe(201);
    const dl = await (await call('POST', `/uploads/${t.file_id}/download-url`, { headers: lc.staffHeaders })).json<{ url: string }>();
    const file = await app.request(`${API}${dl.url}`, {}, testEnv());
    expect(file.headers.get('Content-Type')).toBe('application/octet-stream');
    expect(file.headers.get('Content-Disposition')).toMatch(/^attachment;/);
  });

  it('personal files are visible only to their owner and staff; tokens are file-bound', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    const t = await (
      await ticket(await bearer(a ?? lc.teacher), {
        purpose: 'answer_image',
        course_id: lc.cid,
        content_type: 'image/png',
        size: PNG.byteLength,
      })
    ).json<{ file_id: string; upload_token: string }>();
    await put(t.file_id, t.upload_token, PNG, 'image/png');
    expect((await call('POST', `/uploads/${t.file_id}/download-url`, { headers: await bearer(b ?? lc.teacher) })).status).toBe(404);
    expect((await call('POST', `/uploads/${t.file_id}/download-url`, { headers: lc.staffHeaders })).status).toBe(200);
    const dl = await (await call('POST', `/uploads/${t.file_id}/download-url`, { headers: lc.staffHeaders })).json<{ url: string }>();
    const other = crypto.randomUUID();
    const res = await app.request(`${API}/api/v1/files/${other}?${dl.url.split('?')[1] ?? ''}`, {}, testEnv());
    expect(res.status).toBe(404);
    expect((await app.request(`${API}/api/v1/files/${t.file_id}?t=garbage`, {}, testEnv())).status).toBe(404);
  });

  it('a download URL is bound to the user it was issued to when the fetch carries credentials (anonymous fetch still works)', async () => {
    const lc = await liveCourse(2);
    const [a] = lc.students;
    const t = await (
      await ticket(await bearer(a ?? lc.teacher), {
        purpose: 'answer_image',
        course_id: lc.cid,
        content_type: 'image/png',
        size: PNG.byteLength,
      })
    ).json<{ file_id: string; upload_token: string }>();
    await put(t.file_id, t.upload_token, PNG, 'image/png');
    const dl = await (await call('POST', `/uploads/${t.file_id}/download-url`, { headers: lc.staffHeaders })).json<{ url: string }>();
    const url = `${API}${dl.url}`;
    // Issued to the teacher: the teacher (and anonymous image loaders) may fetch it; another signed-in user may not.
    expect((await app.request(url, { headers: lc.staffHeaders }, testEnv())).status).toBe(200);
    expect((await app.request(url, {}, testEnv())).status).toBe(200);
    expect((await app.request(url, { headers: await bearer(a ?? lc.teacher) }, testEnv())).status).toBe(404);
  });

  it('a course hidden from students hides its files from them too (T-CRS-06)', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const t = await (
      await ticket(await bearer(st), { purpose: 'answer_image', course_id: lc.cid, content_type: 'image/png', size: PNG.byteLength })
    ).json<{ file_id: string; upload_token: string }>();
    await put(t.file_id, t.upload_token, PNG, 'image/png');
    await env.UNICOU_DB.prepare(`UPDATE courses SET visible_to_students = 0 WHERE id = ?`).bind(lc.cid).run();

    expect((await call('POST', `/uploads/${t.file_id}/download-url`, { headers: await bearer(st) })).status).toBe(404);
    const again = await ticket(await bearer(st), {
      purpose: 'answer_image',
      course_id: lc.cid,
      content_type: 'image/png',
      size: PNG.byteLength,
    });
    expect(again.status).toBe(404);
    expect((await call('POST', `/uploads/${t.file_id}/download-url`, { headers: lc.staffHeaders })).status).toBe(200);
  });
});
