#!/usr/bin/env node
/**
 * One school day through the real UI: a teacher, a TA and two students, each in a browser of their own. Every step checks
 * what the people see afterwards; a step that fails takes screenshots and the run goes on.
 *
 *   node scripts/e2e/journeys.mjs [--lang zh|en|zh,en] [--until <step>] [--only <regexp>]
 *
 * --only runs the steps whose name matches, after the ones every step needs (sign in, course, join).
 *
 * Also a failure: a console error, a request answered 4xx / 5xx, a request to another host. Printed only: the same method +
 * path more than 3 times within 10 s. Exit code 1 if anything failed; details in <E2E_OUT>/journeys-<lang>.json.
 */
import { randomUUID } from 'node:crypto';
import { mkdirSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { closeBrowser, Person, sleep, until } from './lib/browser.mjs';
import { API, DATABASE_URL, OUT } from './lib/env.mjs';

// An ES module since postgres 4: `require` answers with its namespace.
const { default: postgres } = createRequire(`${API}/package.json`)('postgres');

const arg = (name, dflt) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : dflt;
};
const TEXT = {
  zh: { course: '測試日：統計學', q: '平均數又稱為什麼？', a: '算術平均', b: '中位數', note: '週五停課一次', noteBody: '補課時間另行公告。', hw: '第一次作業', topic: '期末考範圍', reply: '請問包含第五章嗎？', written: '因為樣本會變動', feedback: '說明清楚', exam: '小考一', own: '社團練習', set: '自己的題目', range: '寒假工作坊', open: '讀書會', next: '下學期的課' },
  en: { course: 'Test day: Statistics', q: 'What is the mean also called?', a: 'Average', b: 'Median', note: 'No class on Friday', noteBody: 'A make-up class will be announced.', hw: 'Homework one', topic: 'What the final covers', reply: 'Is chapter five included?', written: 'Because samples vary', feedback: 'Well explained', exam: 'Quiz one', own: 'Club practice', set: 'My own set', range: 'Winter workshop', open: 'Reading group', next: 'Course of next term' },
};
const accountsName = { student: '林同學' }; // api/scripts/seed-local.mjs

const only = arg('only') && new RegExp(arg('only'));
const always = /^(sign in|course: the teacher creates one and|join):?/;

async function run(lang) {
  // Names of this run only: an earlier run may have left the same course or set.
  const stamp = Date.now().toString(36).slice(-4);
  const x = { ...TEXT[lang] };
  for (const k of ['course', 'set', 'range', 'open', 'next']) x[k] = `${x[k]} ${stamp}`;
  const steps = [];
  const people = {};
  const s = {}; // what later steps need: the course, codes, ids
  let stop = false;
  const step = async (name, fn) => {
    if (stop || (only && !only.test(name) && !always.test(name))) return;
    const t = Date.now();
    try {
      await fn();
      steps.push({ name, ok: true, ms: Date.now() - t });
    } catch (e) {
      const shots = [];
      for (const [who, p] of Object.entries(people)) shots.push(await p.shot(`journeys-${lang}/${steps.length + 1}-${who}`).catch(() => who));
      const texts = {};
      for (const [who, p] of Object.entries(people)) texts[who] = await p.text().catch(() => '');
      steps.push({ name, ok: false, ms: Date.now() - t, error: e.message, shots, texts });
      // A dialog left open must not fail the steps after it.
      for (const p of Object.values(people)) for (let i = 0; i < 2; i++) await p.page.keyboard.press('Escape').catch(() => {});
    }
    const r = steps.at(-1);
    if (!r.ok && steps.length <= 2) stop = true; // nothing works without the accounts and the course
    console.log(`${r.ok ? 'ok  ' : 'FAIL'} [${lang}] ${name} (${(r.ms / 1000).toFixed(1)} s)${r.ok ? '' : `\n     ${r.error}`}`);
    if (name === arg('until')) stop = true;
  };
  const C = (path = '') => `/courses/${s.cid}${path}`;

  try {
    await step('sign in: a wrong password is refused, the right one opens the home page', async () => {
      const p = await Person.open('teacher', { lang, signIn: false });
      people.teacher = p;
      await p.see(p.t('loginTitle'), { timeout: 30_000 });
      await p.type(null, 'teacher@unicou.test', { nth: 0 });
      await p.type(null, 'not-the-password', { nth: 1 });
      await p.page.keyboard.press('Enter');
      await until('the refusal', () => p.problems.some((m) => /HTTP 401 POST .*login/.test(m)));
      await sleep(800);
      if (p.path() !== '/login') throw new Error(`left the sign-in page: ${p.path()}`);
      p.problems.length = 0;
      await p.signIn();
      for (const who of ['student', 'student2', 'ta']) people[who] = await Person.open(who, { lang, size: who === 'ta' ? [1024, 768] : [390, 844] });
    });
    const { teacher, student, student2, ta } = people;

    await step('course: the teacher creates one and finishes the set-up', async () => {
      await teacher.go('/courses');
      await newCourse(teacher);
      await teacher.type(teacher.t('courseFieldTitle'), x.course);
      await teacher.button(teacher.t('save'));
      await until('the set-up page', () => /^\/courses\/[^/]+\/setup$/.test(teacher.path()));
      s.cid = teacher.path().split('/')[2];
      await teacher.settle();
      await teacher.button(teacher.t('courseSetupDone'));
      await until('the course', () => teacher.path().startsWith(C()) && !teacher.path().endsWith('/setup'));
      await teacher.see(x.course, { exact: false });
      s.code = (await teacher.api('GET', C())).join_code;
    });

    await step('join: two students join by code; a wrong code says so', async () => {
      await student.go('/courses/join');
      await student.type(student.t('courseJoinCode'), 'ZZZZZZ');
      await student.type(student.t('joinStudentNo'), 'S1');
      await student.button(student.t('courseJoinAction'));
      await until('the refusal', () => student.problems.some((m) => /HTTP 404 POST .*join/.test(m)));
      student.problems.length = 0;
      for (const [i, p] of [student, student2].entries()) {
        if (p.path() !== '/courses/join') await p.go('/courses/join');
        await p.type(p.t('courseJoinCode'), s.code);
        await p.type(p.t('joinStudentNo'), `S20${i}`);
        await p.button(p.t('courseJoinAction'));
        await until('the course', () => p.path().startsWith(C()));
      }
      await teacher.go(C('/roster'));
      await teacher.see('S200', { exact: false });
      await teacher.see('S201', { exact: false });
      await teacher.api('POST', C('/tas'), { email: 'ta@unicou.test' });
    });

    await step('roster: a list of student numbers is read in the browser and confirms the chosen students', async () => {
      const file = { name: 'roster.csv', mimeType: 'text/csv', buffer: Buffer.from(`\uFEFF學號,姓名\nS200,${accountsName.student}\nS201,Somebody else\nS299,Not here yet`) };
      const uploads = [];
      teacher.page.on('request', (r) => r.url().endsWith('/roster-imports') && uploads.push(r.postData()));
      await teacher.go(C('/roster/import'));
      await teacher.upload(teacher.t('importPick'), file);
      // Not see(): it would wait on the example's text box, which goes away with the first page.
      await until('the comparison', async () => (await teacher.text()).includes(teacher.t('matchBanner')));
      await teacher.see(teacher.t('matchTotalNotJoined', { n: 1 }), { exact: false });
      await teacher.shot(`journeys-${lang}/roster-match`);
      if (uploads.length !== 1 || JSON.parse(uploads[0]).rows?.length !== 3) throw new Error('the file itself was uploaded');
      await teacher.button(teacher.t('matchConfirmButton', { n: 1 }));
      await teacher.see(teacher.t('matchDone', { n: 1 }), { exact: false });
      const { results } = await teacher.api('GET', C('/members?role=student'));
      const states = results.map((m) => `${m.student_no} ${m.student_no_state}`).sort().join();
      if (states !== 'S200 confirmed,S201 claimed') throw new Error(states);
    });

    await step('timetable: the class time set by the teacher is in the student’s timetable', async () => {
      const weekday = new Date().getDay();
      await teacher.api('PUT', C('/meetings'), { meetings: [{ weekday, period_from: 2, period_to: 3, location: 'R204' }] });
      await student.load('/timetable');
      await student.see(x.course, { exact: false });
      await student.see('R204', { exact: false });
    });

    await step('attendance: a check-in without a code', async () => {
      await student.go(C('/live'));
      await teacher.go(C('/attendance'));
      await openSheet(teacher, false);
      await student.button(student.t('liveGoCheckIn'));
      await student.button(student.t('attCheckIn'));
      await student.see(new RegExp(student.t('attCheckedInAt', { time: '\\d' }).replace('\\d', '\\d')), { exact: false });
      await teacher.see(/1/, {});
      await closeSheet(teacher);
    });

    await step('attendance: a wrong code is refused, the code on the projector is taken', async () => {
      await student.go(C('/live'));
      await openSheet(teacher, true);
      await teacher.button(teacher.t('attShowCode'));
      const read = async () => (await teacher.text()).match(/(?:^|\n)((?:\d\s?){6})(?:\n|$)/)?.[1].replace(/\D/g, '');
      const code = await until('a six-digit code', read);
      await student.button(student.t('liveGoCheckIn'));
      const wrong = code === '000000' ? '111111' : '000000';
      await student.type(null, wrong).catch(() => {}); // sent at the sixth digit, so the field may be empty again
      await until('the refusal', () => student.problems.some((m) => /HTTP 4\d\d POST .*check-in/.test(m)));
      student.problems.length = 0;
      await sleep(500);
      await student.type(null, await read()).catch(() => {});
      await student.see(new RegExp(student.t('attCheckedInAt', { time: '\\d' })), { exact: false });
      await teacher.go(C('/attendance'));
      await closeSheet(teacher);
    });

    await step('questions: the teacher writes one in the bank', async () => {
      await teacher.go(C('/activities'));
      await teacher.button(teacher.t('actNew'));
      await teacher.type(new RegExp(`^${teacher.t('actPrompt')}`), x.q);
      await teacher.type(/A$/, x.a);
      await teacher.type(/B$/, x.b);
      await teacher.tap(teacher.t('actMarkCorrect'), { nth: 0, exact: false });
      await teacher.button(teacher.t('save'));
      await until('the saved question', async () => (await teacher.api('GET', C('/activities?limit=20'))).results.length === 1);
      s.q = (await teacher.api('GET', C('/activities?limit=20'))).results[0].id;
      await teacher.see(x.q, { exact: false });
    });

    await step('questions: a CSV file is previewed and imported', async () => {
      const head = lang === 'en' ? 'Type,Question,Option 1,Option 2,Correct answer' : '題型,題目,選項1,選項2,正確答案';
      const rows = [`single,CSV 1,${x.a},${x.b},1`, `multi,CSV 2,${x.a},${x.b},"1,2"`];
      await teacher.go(C('/activities'));
      await teacher.button(teacher.t('qimpTitle'));
      await teacher.upload(teacher.t('qimpPick'), { name: 'questions.csv', mimeType: 'text/csv', buffer: Buffer.from(`\uFEFF${[head, ...rows].join('\n')}`) });
      await teacher.see(teacher.t('qimpValid', { n: 2 }), { exact: false });
      await teacher.button(teacher.t('qimpConfirm', { n: 2 }));
      await teacher.see(teacher.t('qimpDone', { n: 2 }), { exact: false });
      await teacher.button(teacher.t('qimpBack'));
      await teacher.see('CSV 2', { exact: false });
    });

    await step('live question: open, answer, close, reveal', async () => {
      await student.go(C('/live'));
      await student2.go(C('/live'));
      await teacher.go(C(`/live/${s.q}`));
      await teacher.button(teacher.t('actPlay'));
      for (const [p, option] of [
        [student, x.b],
        [student2, x.a],
      ]) {
        await p.tap(option, { exact: false });
        await p.button(p.t('liveSubmit'));
        await p.see(p.t('liveAnswered'), { exact: false });
      }
      await teacher.confirmed(teacher.t('liveStop'));
      // Stopping goes back to the bank, where the row settles by itself.
      await teacher.see(teacher.t('actStatusClosed'), { exact: false, timeout: 30_000 });
      await teacher.go(C(`/live/${s.q}`));
      await teacher.confirmed(teacher.t('liveReveal'), teacher.t('liveRevealConfirm'));
      await student.go(C(`/activities/${s.q}`)).catch(() => {});
      await until('the answer is public', async () => (await student.api('GET', `/activities/${s.q}`)).revealed === true);
    });

    await step('exam: two students take it and hand in', async () => {
      const exam = await teacher.api(
        'POST',
        C('/activities'),
        {
          kind: 'exam',
          title: x.exam,
          duration_sec: 1800,
          items: [
            { type: 'single', prompt: x.q, points: 60, options: [{ label: x.a, is_correct: true }, { label: x.b, is_correct: false }] },
            { type: 'text', prompt: `${x.q} (2)`, points: 40 },
          ],
        },
        { 'Idempotency-Key': randomUUID() },
      );
      s.exam = exam.id;
      await teacher.go(C(`/live/${s.exam}`));
      await teacher.button(teacher.t('actPlay'));
      for (const p of [student, student2]) {
        await p.go(C(`/exam/${s.exam}`));
        // The entry page first: the questions come only after Start.
        await p.tap(p.t('examEntryStart'), { wait: 15_000 });
        await p.tap(p === student ? x.a : x.b, { exact: false, wait: 15_000 });
        await p.reveal(p.t('liveTextHint'), { exact: false }).catch(() => {});
        await p.type(null, x.written);
        await p.button(p.t('examReview'));
        await p.button(p.t('examSubmit'));
        await until('handed in', async () => (await p.text()).includes(p.t('examSubmittedAt', { time: '' }).trim().split(' ')[0]));
      }
    });

    await step('exam: the teacher closes, grades the written answer and publishes; the student sees the score', async () => {
      await teacher.load(C(`/live/${s.exam}`));
      await teacher.settle();
      await teacher.confirmed(teacher.t('liveStop'), teacher.t('examStopTitle'));
      await until('closed', async () => (await teacher.api('GET', `/activities/${s.exam}`)).status === 'closed', { timeout: 30_000, every: 1000 });
      await teacher.go(C(`/activities/${s.exam}/grading`));
      await teacher.see(x.written, { exact: false });
      await teacher.button(teacher.t('gradingFullMarks'));
      await teacher.button(teacher.t('gradingSaveN', { n: 1 }));
      await teacher.see(teacher.t('gradingSaved', { n: 1 }), { exact: false });
      await teacher.go(C(`/live/${s.exam}`));
      await teacher.confirmed(teacher.t('liveReveal'), teacher.t('liveRevealConfirm'));
      await student.load(C(`/exam/${s.exam}`));
      await student.see(/100/, { exact: false });
    });

    await step('assignment: created and published, handed in with a file, graded, the score published', async () => {
      await teacher.go(C('/assignments/new'));
      await teacher.type(teacher.t('hwTitle'), x.hw);
      await teacher.toggle(teacher.t('hwScored'), true);
      await teacher.reveal(teacher.t('hwMaxScore'), { exact: false }).catch(() => {});
      await teacher.type(new RegExp(teacher.t('hwMaxScore')), '100');
      await teacher.button(teacher.t('hwPublish'));
      await until('the assignment', async () => (s.hw = (await teacher.api('GET', C('/assignments'))).results?.[0]?.id));
      await student.go(C(`/assignments/${s.hw}`));
      await student.upload(student.t('hwAddFile'), { name: 'homework.pdf', mimeType: 'application/pdf', buffer: Buffer.from('%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n') });
      await student.see('homework.pdf', { exact: false });
      await student.see(student.t('hwStagedTag'), { exact: false });
      await student.button(student.t('hwSubmit'));
      await student.see(student.t('hwSubmitted'), { exact: false });
      await teacher.load(C(`/assignments/${s.hw}`));
      await teacher.tap('S200', { exact: false });
      await teacher.type(null, '87', { only: 'input' });
      await teacher.type(null, x.feedback, { only: 'textarea' });
      await teacher.button(teacher.t('save'));
      await sleep(800);
      await teacher.load(C(`/assignments/${s.hw}`));
      await teacher.confirmed(teacher.t('hwRelease'));
      await teacher.see(teacher.t('hwReleased'), { exact: false });
      await student.load(C(`/assignments/${s.hw}`));
      await student.see(/87/, {});
      await student.see(x.feedback, { exact: false });
    });

    await step('announcement: posted, listed for the student and in the notifications', async () => {
      await teacher.go(C('/announcements/new'));
      await teacher.type(teacher.t('annFieldTitle'), x.note);
      await teacher.type(teacher.t('annFieldBody'), x.noteBody);
      await teacher.button(teacher.t('annPost'));
      await until('the announcement', async () => (await teacher.api('GET', C('/announcements'))).results.length === 1);
      await student.go(C('/announcements'));
      await student.tap(x.note, { exact: false });
      await student.see(x.noteBody, { exact: false });
      await student2.load('/notifications');
      await student2.see(x.note, { exact: false });
    });

    await step('discussion: the teacher opens a topic, a student replies, the TA reads it', async () => {
      await teacher.go(C('/discussions'));
      await teacher.button(teacher.t('discNew'));
      await teacher.type(teacher.t('discFieldTitle'), x.topic);
      await teacher.button(teacher.t('discCreate'));
      await until('the topic', async () => (s.topic = (await teacher.api('GET', C('/discussions'))).results?.[0]?.id));
      await student.go(C(`/discussions/${s.topic}`));
      await student.type(null, x.reply);
      await student.page.keyboard.press('Enter');
      await sleep(600);
      if (!(await student.api('GET', `/discussions/${s.topic}`)).replies.length) await student.button(student.t('discSend'));
      await ta.go(C(`/discussions/${s.topic}`));
      // The reply itself is a selectable text the tree does not read out: its author is there, its words come from the API.
      await ta.see(accountsName.student, { exact: false });
      const replies = (await ta.api('GET', `/discussions/${s.topic}`)).replies;
      if (!replies.some((r) => r.body === x.reply)) throw new Error('the reply is not stored');
    });

    await step('study: the question answered wrong comes back for review', async () => {
      await student.load('/study');
      await student.see(student.t('studyCounts', { scheduled: 1, learned: 0 }), { exact: false });
      // The review is due tomorrow: let a day pass, in the database.
      const sql = postgres(DATABASE_URL, { max: 1 });
      await sql`UPDATE responses SET submitted_at = submitted_at - 172800000 WHERE activity_id = ${s.q}`;
      await sql.end();
      await student.load('/study');
      await student.button(student.t('studyStart'));
      await student.tap(x.a, { exact: false });
      await student.button(student.t('studyCheck'));
      await student.see(student.t('studyRight'), { exact: false });
    });

    await step('question sets: a student imports a file, practises it, and only the missed question comes back', async () => {
      await student.load('/questions?tab=sets');
      await student.button(student.t('qsetImport'));
      await until('the import page', () => student.path() === '/questions/import');
      await student.upload(student.t('qimpPick'), setFile(lang, x));
      await student.see(student.t('qimpValid', { n: 2 }), { exact: false });
      await student.type(student.t('qsetName'), `${x.set} S`);
      await student.button(student.t('qimpConfirm', { n: 2 }));
      await student.button(student.t('qsetOpen'));
      await student.button(student.t('qsetPracticeAll', { n: 2 }));
      for (const [prompt, pick, verdict] of [['SET 1', x.a, 'studyRight'], ['SET 2', x.b, 'studyWrong']]) {
        await student.see(prompt, { exact: false });
        await student.tap(pick, { exact: false });
        await student.button(student.t('studyCheck'));
        await student.see(student.t(verdict), { exact: false });
        await student.button(student.t(prompt === 'SET 1' ? 'studyNext' : 'qsetFinish'));
      }
      await student.see(student.t('qsetResult', { right: 1, scored: 2 }), { exact: false });
      await student.see(student.t('qsetSaved'), { exact: false });
      await student.load('/questions?tab=sets'); // from the server, not from memory
      await student.tap(x.set, { exact: false });
      await student.button(student.t('qsetPracticeWrong', { n: 1 }));
      await student.see('SET 2', { exact: false });
      const sets = await teacher.api('GET', '/me/question-sets');
      if (JSON.stringify(sets).includes(`${x.set} S`)) throw new Error('the teacher sees the set of a student');
    });

    await step('question sets: the teacher uploads one and adds it to the course', async () => {
      const bank = async () => (await teacher.api('GET', C('/activities?limit=50'))).results.map((r) => r.prompt ?? r.title).filter((t) => /^SET /.test(t)).length;
      if (await bank()) throw new Error('already in the bank');
      await teacher.load('/questions');
      const mine = teacher.node(teacher.t('questionsMine'), { role: 'button' });
      if (await mine.count()) await teacher.button(teacher.t('questionsMine'));
      await teacher.button(teacher.t('qsetImport'));
      await teacher.upload(teacher.t('qimpPick'), setFile(lang, x));
      await teacher.type(teacher.t('qsetName'), x.set);
      await teacher.button(teacher.t('qimpConfirm', { n: 2 }));
      await teacher.button(teacher.t('qsetAddToCourse'));
      await teacher.see(teacher.t('qsetSelected', { n: 2 }), { exact: false });
      await teacher.button(teacher.t('qsetAddToCourse'));
      await teacher.choose(teacher.t('qsetCourse'), x.course);
      await teacher.button(teacher.t('qsetAdd', { n: 2 }));
      await teacher.see(teacher.t('qsetAdded', { n: 2, course: x.course }), { exact: false });
      await teacher.button(teacher.t('qsetOpenBank'));
      await until('the bank', () => teacher.path() === C('/activities'));
      await teacher.see('SET 1', { exact: false });
      if ((await bank()) !== 2) throw new Error(`${await bank()} questions in the bank, not 2`);
    });

    await step('course dates: one with days of its own, one with no end', async () => {
      const made = async (title) => (await teacher.api('GET', '/courses?limit=50')).results.find((c) => c.title === title);
      const create = async (title, mode) => {
        await teacher.load('/courses');
        await teacher.settle(); // the buttons move when the account's name arrives
        await newCourse(teacher);
        await teacher.type(teacher.t('courseFieldTitle'), title);
        await teacher.choose(teacher.t('courseDateMode'), teacher.t(mode));
      };
      await create(x.range, 'courseDateModeRange');
      for (const field of ['courseStartDate', 'courseEndDate']) {
        await teacher.button(teacher.t(field), { exact: false });
        await teacher.button(teacher.t('confirm')); // the day the picker opens on
      }
      await teacher.button(teacher.t('save'));
      const range = await until('the course with dates', () => made(x.range));
      if (range.date_mode !== 'range' || !range.starts_at || !(range.ends_at > range.starts_at)) throw new Error(JSON.stringify(range));
      await create(x.open, 'courseDateModeOpen');
      await teacher.button(teacher.t('save'));
      const open = await until('the open course', () => made(x.open));
      if (open.date_mode !== 'open' || open.ends_at) throw new Error(JSON.stringify(open));
    });

    await step('timetable: names the current term; a course of the next one is under the next term only', async () => {
      const { terms } = await teacher.api('GET', '/config');
      const { region } = await teacher.api('GET', C());
      const { current, next } = terms.find((t) => t.id === (region ?? 'tw'));
      const made = await teacher.api('POST', '/courses', { title: x.next, semester: next.code }, { 'Idempotency-Key': randomUUID() });
      const id = made.id ?? made.course?.id;
      await teacher.api('PUT', `/courses/${id}/meetings`, { meetings: [{ weekday: 1, period_from: 2, period_to: 3, location: 'N101' }] });
      await teacher.api('PUT', C('/meetings'), { meetings: [{ weekday: new Date().getDay(), period_from: 2, period_to: 3, location: 'R204' }] });
      await teacher.load('/timetable');
      await teacher.see(teacher.t('courseTermCurrent', { term: current.code }), { exact: false });
      await teacher.see(x.course, { exact: false });
      if (await teacher.node(x.next, { exact: false }).count()) throw new Error('the next term’s course is in this term');
      await teacher.choose(teacher.t('timetableTerm'), teacher.t('courseTermNext', { term: next.code }));
      await teacher.see(x.next, { exact: false });
      await teacher.gone(x.course, { exact: false });
    });

    await step('settings: language and theme switch at once and survive a reload', async () => {
      const other = lang === 'zh' ? 'en' : 'zh';
      const label = { zh: '繁體中文', en: 'English' };
      await student2.go('/me/language');
      await student2.tap(label[other]);
      student2.lang = other;
      await student2.see(student2.t('languageTitle'), { exact: false });
      await student2.load('/me');
      await student2.see(student2.t('appearanceTitle'), { exact: false });
      await student2.go('/me/language');
      await student2.tap(label[lang]);
      student2.lang = lang;
      await student2.see(student2.t('languageTitle'), { exact: false });
      await student2.go('/me/appearance');
      const ground = async () => (await student2.page.screenshot({ clip: { x: 4, y: 500, width: 1, height: 1 } })).toString('base64');
      const light = await ground();
      await student2.tap(student2.t('appearanceDark'));
      await until('a dark page', async () => (await ground()) !== light);
      await student2.tap(student2.t('appearanceLight'));
      await until('a light page', async () => (await ground()) === light);
    });

    await step('calendar: a subscription address is made, serves the timetable, and stops when switched off', async () => {
      await student.api('DELETE', '/me/calendar-feed');
      await student.go('/me/calendar');
      await student.button(student.t('calendarFeedEnable'));
      await student.button(student.t('calendarFeedCopy')); // shown right after it is made, and never again
      const url = await until('the address', async () => (await student.page.evaluate(() => navigator.clipboard.readText())).match(/^https?:\S+\.ics$/)?.[0]);
      const path = new URL(url.replace(/^webcal/, 'http')).pathname;
      const get = () => student.page.evaluate(async (u) => { const r = await fetch(u, { headers: { 'X-E2E': '1' } }); return [r.status, await r.text()]; }, path);
      const [status, ics] = await get();
      if (status !== 200 || !ics.includes('BEGIN:VEVENT')) throw new Error(`feed: ${status}, ${ics.length} characters`);
      await student.confirmed(student.t('calendarFeedDisable'), student.t('confirm'));
      await student.see(student.t('calendarFeedEnable'), { role: 'button' });
      const [after] = await get();
      if (after !== 404 && after !== 410) throw new Error(`the feed still answers ${after}`);
    });

    await step('archive: the course becomes read-only for everyone', async () => {
      await teacher.go(C('/settings'));
      await teacher.confirmed(teacher.t('courseArchive'));
      await until('archived', async () => (await teacher.api('GET', C())).archived_at);
      await student.load(C('/announcements'));
      await student.see(student.t('courseArchivedBanner'), { exact: false });
      await teacher.go('/courses/archived');
      await teacher.see(x.course, { exact: false });
    });

    await step('sign out: back at the sign-in page, and the course is no longer reachable', async () => {
      await teacher.go('/me');
      await teacher.confirmed(teacher.t('logout'), teacher.t('logout'), { at: [160, 600] });
      await until('the sign-in page', () => teacher.path() === '/login');
      await teacher.load(C());
      await teacher.see(teacher.t('loginTitle'));
      teacher.problems = teacher.problems.filter((m) => !/HTTP 401 /.test(m)); // the reload asks who is signed in: nobody
    });
  } finally {
    const problems = Object.entries(people).flatMap(([who, p]) => [
      ...p.problems.map((m) => `${who}: ${m}`),
      ...p.external.map((u) => `${who}: another host was asked for: ${u}`),
    ]);
    // Busy moments, not failures: several people act within these seconds. Compare them between two versions.
    const busy = Object.entries(people).flatMap(([who, p]) => p.repeats().map((r) => `${who}: ${r.key} ${r.most}× in 10 s (${r.total} in all)`));
    const total = Object.fromEntries(Object.entries(people).map(([who, p]) => [who, p.requests.length]));
    mkdirSync(OUT, { recursive: true });
    writeFileSync(join(OUT, `journeys-${lang}.json`), JSON.stringify({ steps, problems, busy, requests: total }, null, 2));
    for (const m of problems) console.log(`PROBLEM [${lang}] ${m}`);
    for (const m of busy) console.log(`busy [${lang}] ${m}`);
    const failed = steps.filter((r) => !r.ok).length;
    console.log(`[${lang}] ${steps.length - failed} of ${steps.length} steps passed, ${problems.length} problems, API requests ${JSON.stringify(total)}`);
    if (failed || problems.length) process.exitCode = 1;
    for (const p of Object.values(people)) await p.close();
  }
}

/** Two single-choice questions; the first option is right in both. */
function setFile(lang, x) {
  const head = lang === 'en' ? 'Type,Question,Option 1,Option 2,Correct answer' : '題型,題目,選項1,選項2,正確答案';
  const rows = ['SET 1', 'SET 2'].map((q) => `single,${q},${x.a},${x.b},1`);
  return { name: 'set.csv', mimeType: 'text/csv', buffer: Buffer.from(`\uFEFF${[head, ...rows].join('\n')}`) };
}

/** The + button, and its "Create course" where it is a menu. */
async function newCourse(p) {
  await p.button(new RegExp(p.t('courseCreate')));
  await p.settle();
  if (!(await p.node(p.t('courseFieldTitle'), { role: 'textbox', exact: false }).count())) await p.tap(p.t('courseCreate'), { nth: 0 });
}

async function openSheet(p, code) {
  await p.go(p.path().replace(/\/attendance.*$/, '/attendance'));
  await p.button(p.t('attStart'));
  await p.settle();
  await p.toggle(p.t('attCodeRequired'), code);
  await p.button(p.t('attOpenNow'));
  await p.see(p.t('attClose'), { role: 'button' });
}
async function closeSheet(p) {
  await p.confirmed(p.t('attClose'));
  await p.gone(p.t('attClose'), { role: 'button', timeout: 30_000 });
  await p.see(p.t('attStart'), { role: 'button', timeout: 30_000 });
}

try {
  for (const lang of arg('lang', 'zh').split(',')) await run(lang);
} finally {
  await closeBrowser();
}
