import { d1 } from '../pg';
/** School export formats (SDD §22.43, P1-10): chosen columns, headings and encoding, remembered per teacher and per course. */
import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import worker from '../../src/index';
import { encodeBig5 } from '../../src/lib/big5';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { addMember, bearer, createUser } from '../helpers/fixtures';
import { liveCourse, type LiveCourse } from '../helpers/live';

const quiet = () => testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue });

async function exportCsv(lc: LiveCourse, params: unknown) {
  const created = await call('POST', `/courses/${lc.cid}/exports`, {
    body: { kind: 'weighted_grades', params },
    headers: lc.staffHeaders,
    env: quiet(),
  });
  expect(created.status, await created.clone().text()).toBe(202);
  const { id } = await created.json<{ id: string }>();
  const batch = createMessageBatch('unicou-export', [
    { id: crypto.randomUUID(), timestamp: new Date(), attempts: 1, body: { type: 'export', job_id: id } },
  ]);
  await worker.queue(batch, env, createExecutionContext());
  const dl = await call('GET', `/exports/${id}/download`, { headers: lc.staffHeaders });
  expect(dl.status, await dl.clone().text()).toBe(200);
  const list = await (
    await call('GET', `/courses/${lc.cid}/exports`, { headers: lc.staffHeaders })
  ).json<{ results: { id: string; params: { unencodable?: string[] } }[] }>();
  return {
    bytes: new Uint8Array(await dl.arrayBuffer()),
    type: dl.headers.get('Content-Type'),
    job: list.results.find((j) => j.id === id),
  };
}

async function named(lc: LiveCourse, names: string[]) {
  for (const [i, name] of names.entries()) {
    const id = lc.students[i]?.id;
    await d1.prepare(`UPDATE users SET display_name = ? WHERE id = ?`).bind(name, id).run();
    await d1
      .prepare(`UPDATE course_members SET student_no = ? WHERE course_id = ? AND user_id = ?`)
      .bind(`B00${i + 1}`, lc.cid, id)
      .run();
  }
}

const layout = {
  columns: [
    { key: 'text', title: '課號', value: '=CS101' },
    { key: 'student_no', title: 'STUDENT_ID' },
    { key: 'name' },
    { key: 'homework:gone', title: '已刪除的作業' },
    { key: 'total', title: '成績' },
  ],
};

describe('school export format', () => {
  it('writes exactly the chosen columns in order, without a BOM when asked, formula-safe', async () => {
    const lc = await liveCourse(2);
    await named(lc, ['王小明', '陳十方']);
    const { bytes, type } = await exportCsv(lc, { layout: { ...layout, encoding: 'utf-8' } });
    expect(type).toBe('text/csv; charset=utf-8');
    expect(bytes[0]).not.toBe(0xef);
    expect(new TextDecoder().decode(bytes).split('\r\n')).toEqual([
      '課號,STUDENT_ID,姓名,已刪除的作業,成績',
      "'=CS101,B001,王小明,,",
      "'=CS101,B002,陳十方,,",
      '',
    ]);
    const bom = await exportCsv(lc, { layout: { ...layout, header: false } });
    expect([...bom.bytes.slice(0, 3)]).toEqual([0xef, 0xbb, 0xbf]);
    expect(new TextDecoder().decode(bom.bytes)).not.toContain('STUDENT_ID');
  });

  it('writes Big5 and reports the characters it cannot hold', async () => {
    const lc = await liveCourse(2);
    await named(lc, ['王小明', '陳\u{20000}方']);
    const { bytes, type, job } = await exportCsv(lc, { layout: { columns: [{ key: 'name' }], encoding: 'big5' } });
    expect(type).toBe('text/csv; charset=big5');
    expect(new TextDecoder('big5').decode(bytes)).toBe('姓名\r\n王小明\r\n陳?方\r\n');
    expect(job?.params.unencodable).toEqual(['\u{20000}']);
    // The character for "ten" has two Big5 codes; the standard one is A4 51.
    expect([...encodeBig5('中十', new Set())]).toEqual([0xa4, 0xa4, 0xa4, 0x51]);
  });

  it('refuses a layout on other kinds and unknown fields', async () => {
    const lc = await liveCourse(1);
    const post = (body: unknown) => call('POST', `/courses/${lc.cid}/exports`, { body, headers: lc.staffHeaders, env: quiet() });
    expect(await errCode(await post({ kind: 'attendance', params: { layout } }))).toBe('common.errValidation');
    expect(await errCode(await post({ kind: 'weighted_grades', params: { layout: { columns: [] } } }))).toBe('common.errValidation');
  });

  it('is remembered per teacher, with a course-wide one for the others', async () => {
    const lc = await liveCourse(1);
    const ta = await createUser();
    await addMember(lc.cid, ta, 'ta');
    const taHeaders = await bearer(ta);
    const path = `/courses/${lc.cid}/export-layouts/weighted_grades`;
    interface Saved {
      available: { key: string }[];
      mine: { columns: unknown[]; encoding: string } | null;
      course: { encoding: string } | null;
    }
    const empty = await (await call('GET', path, { headers: lc.staffHeaders })).json<Saved>();
    expect(empty.available.map((c) => c.key).slice(0, 3)).toEqual(['seat_no', 'student_no', 'name']);
    expect(empty.available.map((c) => c.key)).toContain('total');
    expect(empty).toMatchObject({ mine: null, course: null });

    await call('PUT', path, { headers: lc.staffHeaders, body: { scope: 'course', layout: { ...layout, encoding: 'big5' } } });
    await call('PUT', path, { headers: lc.staffHeaders, body: { scope: 'mine', layout } });
    const owner = await (await call('GET', path, { headers: lc.staffHeaders })).json<Saved>();
    expect(owner.mine?.encoding).toBe('utf-8-bom');
    expect(owner.course?.encoding).toBe('big5');
    const other = await (await call('GET', path, { headers: taHeaders })).json<Saved>();
    expect(other.mine).toBeNull();
    expect(other.course?.encoding).toBe('big5');

    const cleared = await (await call('PUT', path, { headers: lc.staffHeaders, body: { scope: 'mine', layout: null } })).json<Saved>();
    expect(cleared.mine).toBeNull();
    expect(cleared.course).not.toBeNull();
  });
});
