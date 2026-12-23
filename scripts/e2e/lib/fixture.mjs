/** A course with something on every page (through the API, as its own people), for the screenshots and the retry check. */
import { randomUUID } from 'node:crypto';
import { until } from './browser.mjs';

const idem = () => ({ 'Idempotency-Key': randomUUID() });
const TEXT = {
  zh: {
    title: '測試課程：行銷管理與消費者行為研究專題（跨院選修）',
    q: '下列何者最符合「行銷」的定義？請選出一個最適當的敘述。',
    opts: ['創造、溝通並傳遞價值給顧客的一系列過程', '只有廣告', '銷售人員的工作內容', '市場調查與統計分析方法的總稱，包含質性與量化研究'],
    text: '請用一句話說明你對品牌聯想的看法。',
    answers: ['品牌讓人想到品質與信任', '我會想到廣告上的代言人', '價格、包裝與使用經驗'],
    note: '下週小考範圍與教室異動公告（請務必詳閱並於週三前回覆）',
    body: '範圍：第 1 章到第 3 章。\n請攜帶學生證，並提前十分鐘到教室。',
    hw: '期中報告：品牌案例分析（含書面報告與簡報檔）',
    topic: '關於期末專題分組與題目選擇的討論',
    exam: '第一次小考：行銷導論',
    folder: '第1章 行銷導論',
    archived: '去年的課程（已封存）',
  },
  en: {
    title: 'QA course: Marketing Management and Consumer Behaviour Research Seminar (cross-faculty)',
    q: 'Which of the following statements best describes the definition of marketing used in this course?',
    opts: [
      'Creating, communicating and delivering value to customers through a set of processes',
      'Advertising only',
      'What sales people do',
      'A collective term for market research and statistical analysis, both qualitative and quantitative',
    ],
    text: 'In one sentence, what does brand association mean to you?',
    answers: ['Brands make me think of quality and trust', 'The celebrity in the commercial', 'Price, packaging and experience'],
    note: 'Next week’s quiz: chapters covered and a classroom change (please read and reply by Wednesday)',
    body: 'Chapters 1 to 3.\nBring your student ID and arrive ten minutes early.',
    hw: 'Mid-term report: brand case analysis (written report and slides)',
    topic: 'Final project: forming groups and choosing a topic',
    exam: 'Quiz 1: Introduction to marketing',
    folder: 'Chapter 1: Introduction',
    archived: 'Last year’s course (archived)',
  },
};

/** [people]: { teacher, ta, student, student2, student3 } of signed-in Persons. */
export async function buildCourse({ teacher, ta, student, student2, student3 }, lang) {
  const x = TEXT[lang];
  const students = [student, student2, student3];
  const c = await teacher.api('POST', '/courses', { title: x.title, description: x.body });
  const cid = c.id;
  const C = `/courses/${cid}`;
  const at = (new Date().getDay() + 7) % 7;
  await teacher.api('PUT', `${C}/meetings`, {
    meetings: [
      { weekday: at, period_from: 2, period_to: 3, location: lang === 'en' ? 'Humanities Building, Room 1204' : '人文大樓 1204 教室' },
      { weekday: (at + 2) % 7, period_from: 5, period_to: 6, location: null },
    ],
  });
  for (const [i, s] of students.entries()) await s.api('POST', '/courses/join', { code: c.join_code, student_no: `S11300${i + 1}` });
  await teacher.api('POST', `${C}/tas`, { email: 'ta@unicou.test' });
  const folder = await teacher.api('POST', `${C}/folders`, { name: x.folder });
  await teacher.api('POST', `${C}/groups/auto`, { group_count: 2 });

  // Questions: every kind, one settled with answers, one open.
  const item = (type, extra = {}) => ({ type, prompt: x.q, ...extra });
  const choice = (type = 'single') => item(type, { options: x.opts.map((label, i) => ({ label, is_correct: i === 0 })) });
  const make = (b) => teacher.api('POST', `${C}/activities`, { folder_id: folder.id, ...b }, idem());
  const single = await make({ title: x.q.slice(0, 40), items: [choice()], tags: ['mid-term', 'ch1'] });
  const text = await make({ items: [{ type: 'text', prompt: x.text }] });
  await make({ items: [choice('multi')], status: 'draft' });
  await make({ items: [item('image')] });
  await make({
    items: [
      item('numeric', {
        prompt: 'v = {{a}} m/s, t = 3 s. $s = v t$ = ?',
        numeric: {
          variables: [{ name: 'a', min: 1, max: 9, step: 1, decimals: 0 }],
          formula: 'a * 3',
          tolerance: { mode: 'abs', value: 0.1 },
        },
      }),
    ],
  });
  await make({ items: [item('ordering', { ordering: { steps: x.opts.map((t) => ({ text: t.slice(0, 40) })) } })] });
  const set = await make({ kind: 'set', title: `${x.folder} ×2`, items: [choice(), { type: 'text', prompt: x.text }] });
  const peer = await make({
    kind: 'peer',
    folder_id: null,
    title: lang === 'en' ? 'Group presentation peer review' : '分組報告互評',
    peer: { mode: 'inter', criteria: [{ name: lang === 'en' ? 'Clarity' : '表達清楚' }, { name: lang === 'en' ? 'Teamwork' : '團隊合作' }] },
  });
  const detail = (aid) => teacher.api('GET', `/activities/${aid}`);
  const closed = (aid) => until('activity closed', async () => (await detail(aid)).status === 'closed', { timeout: 30_000, every: 500 });

  await teacher.api('POST', `/activities/${single.id}/open`, {});
  const it = (await detail(single.id)).items[0];
  for (const [i, s] of students.entries())
    await s.api('POST', `/activities/${single.id}/responses`, { item_id: it.id, answer: { options: [it.options[i === 0 ? 0 : i].id] } }, idem());
  await teacher.api('POST', `/activities/${single.id}/close`, {});
  await closed(single.id);
  await teacher.api('PATCH', `/activities/${single.id}/live`, { revealed: true });

  // Exam: a choice and a written question, two hand-ins, graded by hand and released.
  const exam = await make({
    kind: 'exam',
    title: x.exam,
    duration_sec: 1800,
    items: [
      { ...choice(), points: 60 },
      { type: 'text', prompt: x.text, points: 40 },
    ],
  });
  await teacher.api('POST', `/activities/${exam.id}/open`, {});
  const ex = (await detail(exam.id)).items;
  for (const [i, s] of [student, student2].entries())
    await s.api(
      'POST',
      `/activities/${exam.id}/submission`,
      { answers: [{ item_id: ex[0].id, answer: { options: [ex[0].options[i].id] } }, { item_id: ex[1].id, answer: { text: x.answers[i] } }] },
      idem(),
    );
  await teacher.api('POST', `/activities/${exam.id}/close`, { force: true });
  await closed(exam.id);
  const written = (await teacher.api('GET', `/activities/${exam.id}/responses?view=console&limit=100&item=${ex[1].id}`)).results;
  await teacher.api('PATCH', `/responses/${written[0].response_id}/grade`, { score: 32.5, rev: written[0].grade_rev ?? 0 });
  await teacher.api('PATCH', `/activities/${exam.id}/live`, { revealed: true });

  // A second exam nobody has taken, and an open text question with answers.
  const exam2 = await make({
    kind: 'exam',
    title: `${x.exam} (2)`,
    duration_sec: 3600,
    items: [
      { ...choice(), points: 50 },
      { ...choice('multi'), points: 50 },
    ],
  });

  // Attendance: a closed sheet, and one open with a code.
  const sheet = await teacher.api('POST', `${C}/attendance`, { mode: 'quick', code_required: false, on_time_min: 5, late_min: 5 });
  await student.api('POST', `/attendance/${sheet.id}/check-in`, {}, idem());
  await teacher.api('POST', `/attendance/${sheet.id}/close`, {});
  await until('sheet closed', async () => (await teacher.api('GET', `/attendance/${sheet.id}`)).status === 'closed', { every: 500 });
  // Content.
  const note = await teacher.api('POST', `${C}/announcements`, { title: x.note, body: x.body }, idem());
  await teacher.api('POST', `${C}/announcements`, { title: x.folder, body: x.text }, idem());
  const hw = await teacher.api(
    'POST',
    `${C}/assignments`,
    { title: x.hw, body: x.body, due_at: Date.now() + 5 * 864e5, max_score: 100, status: 'published' },
    idem(),
  );
  const topic = await teacher.api('POST', `${C}/discussions`, { title: x.topic, body: x.text }, idem());
  await student.api('POST', `/discussions/${topic.id}/replies`, { body: x.answers[0] }, idem());
  await student2.api('POST', `/discussions/${topic.id}/replies`, { body: x.answers[2] }, idem());
  // An archived course.
  const old = await teacher.api('POST', '/courses', { title: x.archived });
  await student.api('POST', '/courses/join', { code: old.join_code, student_no: 'S113001' });
  await teacher.api('POST', `/courses/${old.id}/archive`, {});

  const members = (await teacher.api('GET', `${C}/members?limit=100`)).results;
  const ids = {
    cid,
    single: single.id,
    text: text.id,
    set: set.id,
    peer: peer.id,
    exam: exam.id,
    exam2: exam2.id,
    sheet: sheet.id,
    note: note.id,
    hw: hw.id,
    topic: topic.id,
    old: old.id,
    student: members.find((m) => m.email === 'student@unicou.test').user_id,
  };
  void ta;
  return ids;
}

/** Opens what makes the live pages busy: an open question with answers, and a sheet with a code. */
export async function openLive({ teacher, student, student2, student3 }, ids, lang) {
  await teacher.api('POST', `/activities/${ids.text}/open`, {});
  const item = (await teacher.api('GET', `/activities/${ids.text}`)).items[0];
  for (const [i, s] of [student2, student3].entries())
    await s.api('POST', `/activities/${ids.text}/responses`, { item_id: item.id, answer: { text: TEXT[lang].answers[i] } }, idem());
  void student;
  const sheet = await teacher.api('POST', `/courses/${ids.cid}/attendance`, {
    mode: 'quick',
    code_required: true,
    on_time_min: 60,
    late_min: 60,
  });
  ids.openSheet = sheet.id;
}
