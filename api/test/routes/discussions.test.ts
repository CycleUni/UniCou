/** Discussion board and messages to the teacher (SDD §22.24; T-FBK-04, S-FBK-03, T-FBK-02 一對一回覆). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

async function setup() {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher, { title: 'Physics' });
  const student = await createUser();
  const other = await createUser();
  await addMember(cid, student, 'student', 1);
  await addMember(cid, other, 'student', 2);
  await env.UNICOU_DB.prepare(`UPDATE course_members SET student_no = 'B1234' WHERE course_id = ? AND user_id = ?`)
    .bind(cid, student.id)
    .run();
  return { teacher, cid, student, other, th: await bearer(teacher), sh: await bearer(student), oh: await bearer(other) };
}

interface Topic {
  id: string;
  title: string;
  body: string;
  replies_open: boolean;
  reply_count: number;
  last_reply_at: number | null;
  edited: boolean;
  replies?: Reply[];
}
interface Reply {
  id: string;
  body: string;
  mine: boolean;
  author: { id: string; display_name: string | null; staff: boolean; student_no?: string | null };
}

async function topic(
  s: Awaited<ReturnType<typeof setup>>,
  body: Record<string, unknown> = { title: '一分鐘心得', body: '寫下今天學到的' },
) {
  const res = await call('POST', `/courses/${s.cid}/discussions`, { headers: s.th, body });
  expect(res.status, await res.clone().text()).toBe(201);
  return res.json<Topic>();
}

describe('discussion topics', () => {
  it('staff open a topic; students reply; the list counts replies; staff see student numbers, classmates do not', async () => {
    const s = await setup();
    const t = await topic(s);
    expect(t).toMatchObject({ title: '一分鐘心得', replies_open: true, reply_count: 0, last_reply_at: null, edited: false });

    const r1 = await call('POST', `/discussions/${t.id}/replies`, { headers: s.sh, body: { body: '  學到了牛頓定律 ' } });
    expect(r1.status, await r1.clone().text()).toBe(201);
    expect(await r1.json<Reply>()).toMatchObject({ body: '學到了牛頓定律', mine: true, author: { id: s.student.id, staff: false } });
    await call('POST', `/discussions/${t.id}/replies`, { headers: s.oh, body: { body: '我也是' } });

    const list = await (await call('GET', `/courses/${s.cid}/discussions`, { headers: s.sh })).json<{ results: Topic[] }>();
    expect(list.results).toHaveLength(1);
    expect(list.results[0]).toMatchObject({ id: t.id, reply_count: 2 });
    expect(list.results[0]?.last_reply_at).toBeTypeOf('number');

    const asStaff = await (await call('GET', `/discussions/${t.id}`, { headers: s.th })).json<Topic>();
    expect(asStaff.replies?.map((r) => r.body)).toEqual(['學到了牛頓定律', '我也是']);
    expect(asStaff.replies?.[0]?.author.student_no).toBe('B1234');

    const asClassmate = await (await call('GET', `/discussions/${t.id}`, { headers: s.oh })).json<Topic>();
    expect(asClassmate.replies?.[0]?.author).not.toHaveProperty('student_no');
    expect(asClassmate.replies?.map((r) => r.mine)).toEqual([false, true]);
  });

  it('students cannot open topics; empty replies are refused', async () => {
    const s = await setup();
    expect((await call('POST', `/courses/${s.cid}/discussions`, { headers: s.sh, body: { title: 'x' } })).status).toBe(403);
    const t = await topic(s);
    const res = await call('POST', `/discussions/${t.id}/replies`, { headers: s.sh, body: { body: '   ' } });
    expect(res.status).toBe(400);
  });

  it('a closed topic refuses student replies, staff may still reply; closing is not an edit', async () => {
    const s = await setup();
    const t = await topic(s);
    const closed = await (await call('PATCH', `/discussions/${t.id}`, { headers: s.th, body: { replies_open: false } })).json<Topic>();
    expect(closed).toMatchObject({ replies_open: false, edited: false });
    const res = await call('POST', `/discussions/${t.id}/replies`, { headers: s.sh, body: { body: 'late' } });
    expect(res.status).toBe(409);
    expect(await errCode(res)).toBe('discuss.errClosed');
    expect((await call('POST', `/discussions/${t.id}/replies`, { headers: s.th, body: { body: '已截止' } })).status).toBe(201);
  });

  it('authors delete their own replies, staff any; classmates cannot', async () => {
    const s = await setup();
    const t = await topic(s);
    const mine = await (await call('POST', `/discussions/${t.id}/replies`, { headers: s.sh, body: { body: 'a' } })).json<Reply>();
    const theirs = await (await call('POST', `/discussions/${t.id}/replies`, { headers: s.oh, body: { body: 'b' } })).json<Reply>();
    expect((await call('DELETE', `/discussions/${t.id}/replies/${theirs.id}`, { headers: s.sh })).status).toBe(403);
    expect((await call('DELETE', `/discussions/${t.id}/replies/${mine.id}`, { headers: s.sh })).status).toBe(204);
    expect((await call('DELETE', `/discussions/${t.id}/replies/${theirs.id}`, { headers: s.th })).status).toBe(204);
    const after = await (await call('GET', `/discussions/${t.id}`, { headers: s.th })).json<Topic>();
    expect(after.replies).toEqual([]);
    expect(after.reply_count).toBe(0);
  });

  it('a deleted topic is gone from the list and returns 404', async () => {
    const s = await setup();
    const t = await topic(s);
    expect((await call('DELETE', `/discussions/${t.id}`, { headers: s.th })).status).toBe(204);
    expect((await call('GET', `/discussions/${t.id}`, { headers: s.sh })).status).toBe(404);
    const list = await (await call('GET', `/courses/${s.cid}/discussions`, { headers: s.th })).json<{ results: Topic[] }>();
    expect(list.results).toEqual([]);
  });

  it('an edit of the title marks the topic edited', async () => {
    const s = await setup();
    const t = await topic(s);
    await new Promise((r) => setTimeout(r, 5));
    const e = await (await call('PATCH', `/discussions/${t.id}`, { headers: s.th, body: { title: '新標題' } })).json<Topic>();
    expect(e).toMatchObject({ title: '新標題', edited: true });
  });
});

interface Thread {
  open: boolean;
  messages: { body: string; from_student: boolean; mine: boolean }[];
}
interface Threads {
  open: boolean;
  threads: { student: { id: string; student_no: string | null }; last: { body: string }; count: number; awaiting_reply: boolean }[];
}

describe('messages to the teacher', () => {
  it('students cannot write until the teacher opens messages', async () => {
    const s = await setup();
    const own = await (await call('GET', `/courses/${s.cid}/messages/${s.student.id}`, { headers: s.sh })).json<Thread>();
    expect(own).toMatchObject({ open: false, messages: [] });
    const res = await call('POST', `/courses/${s.cid}/messages/${s.student.id}`, { headers: s.sh, body: { body: '老師好' } });
    expect(res.status).toBe(409);
    expect(await errCode(res)).toBe('discuss.errMessagesClosed');

    expect(
      await (await call('PUT', `/courses/${s.cid}/messages/open`, { headers: s.th, body: { open: true } })).json<{ open: boolean }>(),
    ).toEqual({ open: true });
    expect((await call('POST', `/courses/${s.cid}/messages/${s.student.id}`, { headers: s.sh, body: { body: '老師好' } })).status).toBe(
      201,
    );
  });

  it('a student and the teacher talk in one thread; the thread awaits a reply until staff answer', async () => {
    const s = await setup();
    await call('PUT', `/courses/${s.cid}/messages/open`, { headers: s.th, body: { open: true } });
    await call('POST', `/courses/${s.cid}/messages/${s.student.id}`, { headers: s.sh, body: { body: '作業看不懂' } });

    let threads = await (await call('GET', `/courses/${s.cid}/messages`, { headers: s.th })).json<Threads>();
    expect(threads.threads).toHaveLength(1);
    expect(threads.threads[0]).toMatchObject({
      student: { id: s.student.id, student_no: 'B1234' },
      last: { body: '作業看不懂' },
      count: 1,
      awaiting_reply: true,
    });

    expect((await call('POST', `/courses/${s.cid}/messages/${s.student.id}`, { headers: s.th, body: { body: '下課來找我' } })).status).toBe(
      201,
    );
    threads = await (await call('GET', `/courses/${s.cid}/messages`, { headers: s.th })).json<Threads>();
    expect(threads.threads[0]).toMatchObject({ count: 2, awaiting_reply: false, last: { body: '下課來找我' } });

    const own = await (await call('GET', `/courses/${s.cid}/messages/${s.student.id}`, { headers: s.sh })).json<Thread>();
    expect(own.messages).toMatchObject([
      { body: '作業看不懂', from_student: true, mine: true },
      { body: '下課來找我', from_student: false, mine: false },
    ]);
  });

  it("students cannot read or write a classmate's thread; staff can reply even while closed", async () => {
    const s = await setup();
    expect((await call('GET', `/courses/${s.cid}/messages/${s.other.id}`, { headers: s.sh })).status).toBe(404);
    expect((await call('POST', `/courses/${s.cid}/messages/${s.other.id}`, { headers: s.sh, body: { body: 'x' } })).status).toBe(404);
    expect((await call('GET', `/courses/${s.cid}/messages`, { headers: s.sh })).status).toBe(403);
    expect((await call('POST', `/courses/${s.cid}/messages/${s.other.id}`, { headers: s.th, body: { body: '請來找我' } })).status).toBe(
      201,
    );
    // Staff cannot open a thread with someone who is not a student of the course.
    expect((await call('POST', `/courses/${s.cid}/messages/${s.teacher.id}`, { headers: s.th, body: { body: 'x' } })).status).toBe(404);
  });
});
