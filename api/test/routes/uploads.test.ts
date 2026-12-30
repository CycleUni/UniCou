import { d1 } from '../pg';
/** C-SYS-04 two-step uploads: ticket → streamed PUT (sniffed, write-once) → download token → private file. */
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { POLICY } from '../../src/lib/policy';
import { clearPhotoLocation } from '../../src/lib/photoLocation';
import { putUpload } from '../../src/services/files/uploads';
import { phoneJpeg } from '../helpers/jpeg';
import { API, APP_ORIGIN, call, errCode, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, clock, liveCourse } from '../helpers/live';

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
    expect(await d1.prepare(`SELECT status, size_bytes FROM files WHERE id = ?`).bind(t.file_id).first()).toEqual({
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

  it('a photo is stored without the place it was taken, in one piece or in small chunks (SDD §22.76)', async () => {
    const lc = await liveCourse(1);
    const h = await bearer(lc.students[0] ?? lc.teacher);
    const photo = phoneJpeg(true, 5000);
    const expected = photo.slice();
    clearPhotoLocation(expected);
    expect(expected).not.toEqual(photo);
    for (const chunk of [photo.length, 7]) {
      const t = await (
        await ticket(h, { purpose: 'answer_image', course_id: lc.cid, content_type: 'image/jpeg', size: photo.length })
      ).json<{ file_id: string; upload_token: string }>();
      let at = 0;
      const body = new ReadableStream<Uint8Array>({
        pull(c) {
          if (at >= photo.length) c.close();
          else c.enqueue(photo.slice(at, (at += chunk)));
        },
      });
      const req = new Request(`${API}/api/v1/uploads/${t.file_id}`, {
        method: 'PUT',
        body,
        headers: { Authorization: `Upload ${t.upload_token}`, 'Content-Type': 'image/jpeg', 'Content-Length': String(photo.length) },
      });
      expect((await putUpload(testEnv(), t.file_id, req, {})).size).toBe(photo.length);
      const row = await d1.prepare(`SELECT r2_key FROM files WHERE id = ?`).bind(t.file_id).first<{ r2_key: string }>();
      const stored = await testEnv().UNICOU_R2_FILES.get(row?.r2_key ?? '');
      expect(new Uint8Array((await stored?.arrayBuffer()) ?? new ArrayBuffer(0))).toEqual(expected);
    }
  });

  it('the edge copy (off in tests, on elsewhere) never changes what the client is told: private, five minutes (SDD §22.76)', async () => {
    const lc = await liveCourse(1);
    const h = await bearer(lc.students[0] ?? lc.teacher);
    const t = await (
      await ticket(h, { purpose: 'answer_image', course_id: lc.cid, content_type: 'image/png', size: PNG.byteLength })
    ).json<{ file_id: string; upload_token: string }>();
    expect((await put(t.file_id, t.upload_token, PNG, 'image/png')).status).toBe(201);
    const dl = await (await call('POST', `/uploads/${t.file_id}/download-url`, { headers: h })).json<{ url: string }>();
    const read = () => call('GET', dl.url.replace('/api/v1', ''), { headers: h, env: testEnv({ ENVIRONMENT: 'development' }) });
    const first = await read();
    expect(new Uint8Array(await first.arrayBuffer())).toEqual(PNG);
    // Gone from R2: the second answer can only be the edge copy.
    const row = await d1.prepare(`SELECT r2_key FROM files WHERE id = ?`).bind(t.file_id).first<{ r2_key: string }>();
    await testEnv().UNICOU_R2_FILES.delete(row?.r2_key ?? '');
    const second = await read();
    expect(second.status).toBe(200);
    expect(new Uint8Array(await second.arrayBuffer())).toEqual(PNG);
    for (const res of [first, second]) {
      expect(res.headers.get('Cache-Control')).toBe('private, max-age=300');
      expect(res.headers.get('Content-Security-Policy')).toBe('sandbox');
      expect(res.headers.get('X-Content-Type-Options')).toBe('nosniff');
    }
    // The copy is no way around the signed link.
    expect((await call('GET', `/files/${t.file_id}?t=nonsense`, { env: testEnv({ ENVIRONMENT: 'development' }) })).status).toBe(404);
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

  it('a refused upload says what still fits: the smaller of the own share and what is left in the course', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0] ?? lc.teacher;
    const holds = (owner: { id: string }, size: number) => {
      const id = crypto.randomUUID();
      return d1
        .prepare(
          `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at)
           VALUES (?, ?, ?, 'answer_image', ?, 'image/png', ?, 'committed', 1, 1)`,
        )
        .bind(id, owner.id, lc.cid, id, size)
        .run();
    };
    const refused = async () => {
      const res = await ticket(await bearer(student), {
        purpose: 'answer_image',
        course_id: lc.cid,
        content_type: 'image/png',
        size: 1000,
      });
      expect(res.status).toBe(413);
      return (await res.json<{ error: { max_bytes: number } }>()).error.max_bytes;
    };
    await holds(lc.teacher, POLICY.UPLOAD_COURSE_QUOTA_BYTES - 300);
    expect(await refused()).toBe(300);
    await holds(lc.teacher, 500);
    expect(await refused()).toBe(0);
    // Room in the course, none of one's own.
    await d1.prepare('DELETE FROM files WHERE course_id = ?').bind(lc.cid).run();
    await holds(student, POLICY.UPLOAD_USER_COURSE_QUOTA_BYTES - 200);
    expect(await refused()).toBe(200);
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
    await d1.prepare(`UPDATE courses SET visible_to_students = 0 WHERE id = ?`).bind(lc.cid).run();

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

  const enc = (t: string) => new TextEncoder().encode(t);
  const cat = (...parts: Uint8Array[]) => Uint8Array.from(parts.flatMap((x) => [...x]));

  async function uploadAs(purpose: string, ct: string, bytes: Uint8Array, name: string) {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const t = await (
      await ticket(await bearer(st), { purpose, course_id: lc.cid, content_type: ct, size: bytes.byteLength, name })
    ).json<{ file_id: string; upload_token: string }>();
    return { lc, st, t, put: await put(t.file_id, t.upload_token, bytes, ct) };
  }

  it('polyglot: PNG magic followed by HTML/script is sniffed as PNG and served inline only as image/png + nosniff + CSP sandbox', async () => {
    const polyglot = cat(PNG, enc('<html><script>fetch("/api/v1/me")</script><svg onload=alert(1)>'));
    const { lc, st, t, put: res } = await uploadAs('answer_image', 'image/png', polyglot, 'x.html');
    expect(res.status).toBe(201);
    const dl = await (await call('POST', `/uploads/${t.file_id}/download-url`, { headers: await bearer(st) })).json<{ url: string }>();
    const file = await app.request(`${API}${dl.url}`, {}, testEnv());
    expect(file.status).toBe(200);
    // The stored type is the sniffed/declared image type, never what the file name or the body's tail suggests.
    expect(file.headers.get('Content-Type')).toBe('image/png');
    expect(file.headers.get('X-Content-Type-Options')).toBe('nosniff');
    expect(file.headers.get('Content-Security-Policy')).toBe('sandbox');
    expect(file.headers.get('Content-Disposition')).toContain('filename="x.html"');
    expect(new Uint8Array(await file.arrayBuffer())).toEqual(polyglot);
    expect((await call('POST', `/uploads/${t.file_id}/download-url`, { headers: lc.staffHeaders })).status).toBe(200);
  });

  it('HTML / SVG content cannot be uploaded as an image: wrong magic is rejected, svg is not an allowed type', async () => {
    for (const body of [
      '<!doctype html><script>1</script>',
      '<svg xmlns="http://www.w3.org/2000/svg" onload="1"/>',
      '  \n<?xml version="1.0"?><svg/>',
    ]) {
      const { t, put: res } = await uploadAs('answer_image', 'image/png', enc(body), 'a.png');
      expect(await errCode(res), body).toBe('upload.errContentMismatch');
      const row = await d1.prepare(`SELECT status FROM files WHERE id = ?`).bind(t.file_id).first<{ status: string }>();
      expect(row?.status).toBe('pending');
    }
    const lc = await liveCourse(1);
    const h = await bearer(lc.students[0] ?? lc.teacher);
    for (const ct of ['image/svg+xml', 'text/html'])
      expect(await errCode(await ticket(h, { purpose: 'answer_image', course_id: lc.cid, content_type: ct, size: 10 }))).toBe(
        'upload.errTypeNotAllowed',
      );
  });

  it('homework HTML / SVG (any type allowed) is never rendered: octet-stream attachment + nosniff + CSP sandbox', async () => {
    for (const [ct, body] of [
      ['text/html', '<html><script>1</script></html>'],
      ['image/svg+xml', '<svg xmlns="http://www.w3.org/2000/svg" onload="1"/>'],
    ] as const) {
      const bytes = enc(body);
      const { lc, t, put: res } = await uploadAs('assignment_submission', ct, bytes, 'page.html');
      expect(res.status).toBe(201);
      const dl = await (await call('POST', `/uploads/${t.file_id}/download-url`, { headers: lc.staffHeaders })).json<{ url: string }>();
      const file = await app.request(`${API}${dl.url}`, {}, testEnv());
      expect(file.headers.get('Content-Type')).toBe('application/octet-stream');
      expect(file.headers.get('Content-Disposition')).toMatch(/^attachment;/);
      expect(file.headers.get('X-Content-Type-Options')).toBe('nosniff');
      expect(file.headers.get('Content-Security-Policy')).toBe('sandbox');
    }
  });

  it('a download URL issued before the student was removed from the course keeps working until it expires; no new URL is issued (current behaviour)', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const t = await (
      await ticket(await bearer(st), { purpose: 'answer_image', course_id: lc.cid, content_type: 'image/png', size: PNG.byteLength })
    ).json<{ file_id: string; upload_token: string }>();
    await put(t.file_id, t.upload_token, PNG, 'image/png');
    const dl = await (await call('POST', `/uploads/${t.file_id}/download-url`, { headers: await bearer(st) })).json<{ url: string }>();
    const url = `${API}${dl.url}`;

    await d1
      .prepare(`UPDATE course_members SET status = 'removed', removed_at = ? WHERE course_id = ? AND user_id = ?`)
      .bind(clock(), lc.cid, st.id)
      .run();

    // serveFile verifies only the signed token (bound to file + user + 5 min TTL); it does not re-check membership.
    expect((await app.request(url, {}, testEnv())).status).toBe(200);
    expect((await app.request(url, { headers: await bearer(st) }, testEnv())).status).toBe(200);
    // But the removed member can no longer obtain a fresh URL, nor upload to the course.
    expect((await call('POST', `/uploads/${t.file_id}/download-url`, { headers: await bearer(st) })).status).toBe(404);
    expect(
      (await ticket(await bearer(st), { purpose: 'answer_image', course_id: lc.cid, content_type: 'image/png', size: PNG.byteLength }))
        .status,
    ).toBe(404);
    // After the TTL the old URL is dead as well.
    advance(POLICY.DOWNLOAD_TOKEN_TTL + 1000);
    expect((await app.request(url, {}, testEnv())).status).toBe(404);
  });
});
