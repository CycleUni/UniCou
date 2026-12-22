#!/usr/bin/env node
/**
 * Every page of the App × language × window size, as PNGs, plus what went wrong while showing them.
 *
 *   node scripts/e2e/screens.mjs [--lang zh,en] [--sizes 360x740,390x844,768x1024,1440x900] [--only <regexp>] [--dark] [--record]
 *
 * --record also writes what the API answered to app/test/fixtures/layout/<lang>-<role>.json, the data of the widget-test
 * layout matrix (app/test/layout). Run it for a new page, then `flutter test test/layout`.
 */
import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { closeBrowser, Person, sleep } from './lib/browser.mjs';
import { OUT, ROOT } from './lib/env.mjs';
import { buildCourse, openLive } from './lib/fixture.mjs';

const arg = (name, dflt) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : dflt;
};
const langs = arg('lang', 'zh,en').split(',');
const sizes = arg('sizes', '360x740,390x844,768x1024,1440x900')
  .split(',')
  .map((s) => s.split('x').map(Number));
const only = new RegExp(arg('only', '.'));
const dark = process.argv.includes('--dark');
const record = process.argv.includes('--record');
const theme = dark ? 'dark' : 'light';

const account = ['profile', 'privacy', 'security', 'school', 'periods', 'notifications', 'calendar', 'language', 'appearance'];
const shared = [
  ['home', '/home'],
  ['courses', '/courses'],
  ['courses-archived', '/courses/archived'],
  ['timetable', '/timetable'],
  ['me', '/me'],
  ...account.map((s) => [`me-${s}`, `/me/${s}`]),
  ['notifications', '/notifications'],
];
/** name → path (under the course). */
const teacherCourse = (i) => [
  ['live', '/live'],
  ['live-open', `/live/${i.text}`],
  ['projector', `/live/${i.text}/projector`],
  ['projector-choice', `/live/${i.single}/projector`],
  ['feedback-projector', '/live/feedback'],
  ['qa', '/live/qa'],
  ['qa-projector', '/live/qa-projector'],
  ['remote', '/live/remote'],
  ['activities', '/activities'],
  ['activity-new', '/activities/new'],
  ['activity-import', '/activities/import'],
  ['activity-single', `/activities/${i.single}`],
  ['activity-set', `/activities/${i.set}`],
  ['activity-peer', `/activities/${i.peer}`],
  ['activity-exam-new', `/activities/${i.exam2}`],
  ['activity-exam', `/activities/${i.exam}`],
  ['review', `/activities/${i.single}/review`],
  ['item-analysis', `/activities/${i.single}/item-analysis`],
  ['exam-grading', `/activities/${i.exam}/grading`],
  ['exam-stats', `/activities/${i.exam}/exam-stats`],
  ['exam-corrections', `/activities/${i.exam}/corrections`],
  ['exam-patterns', `/activities/${i.exam}/answer-patterns`],
  ['exam-monitor', `/activities/${i.exam}/monitor`],
  ['exam-windows', `/activities/${i.exam2}/windows`],
  ['exam-seb', `/activities/${i.exam2}/seb`],
  ['attendance', '/attendance'],
  ['attendance-open', `/attendance/${i.openSheet}`],
  ['attendance-code', `/attendance/${i.openSheet}/code`],
  ['attendance-closed', `/attendance/${i.sheet}`],
  ['attendance-summary', '/attendance/summary'],
  ['attendance-schedules', '/attendance/schedules'],
  ['assignments', '/assignments'],
  ['assignment-new', '/assignments/new'],
  ['assignment', `/assignments/${i.hw}`],
  ['assignment-edit', `/assignments/${i.hw}/edit`],
  ['assignment-feedback-first', `/assignments/${i.hw}/feedback-first`],
  ['announcements', '/announcements'],
  ['announcement-new', '/announcements/new'],
  ['announcement', `/announcements/${i.note}`],
  ['announcement-edit', `/announcements/${i.note}/edit`],
  ['discussions', '/discussions'],
  ['discussion', `/discussions/${i.topic}`],
  ['message', `/discussions/messages/${i.student}`],
  ['roster', '/roster'],
  ['roster-import', '/roster/import'],
  ['roster-enrolment', '/roster/enrolment'],
  ['roster-groups', '/roster/groups'],
  ['roster-tas', '/roster/tas'],
  ['stats', '/stats'],
  ['stats-attendance', '/stats/attendance'],
  ['stats-exports', '/stats/exports'],
  ['stats-gradebook', '/stats/gradebook'],
  ['stats-alerts', '/stats/alerts'],
  ['stats-early-warning', '/stats/early-warning'],
  ['stats-class-report', '/stats/class-report'],
  ['settings', '/settings'],
  ['hub', '/hub'],
  ['setup', '/setup'],
];
const studentCourse = (i) => [
  ['live', '/live'],
  ['live-open', `/live/${i.text}`],
  ['live-closed', `/live/${i.single}`],
  ['qa', '/live/qa'],
  ['attendance', '/attendance'],
  ['check-in', `/attendance/check-in`],
  ['attendance-mine', '/attendance/mine'],
  ['assignments', '/assignments'],
  ['assignment', `/assignments/${i.hw}`],
  ['exams', '/exams'],
  ['exam-result', `/exam/${i.exam}`],
  ['exam-open', `/exam/${i.exam2}`],
  ['announcements', '/announcements'],
  ['announcement', `/announcements/${i.note}`],
  ['discussions', '/discussions'],
  ['discussion', `/discussions/${i.topic}`],
  ['stats', '/stats'],
  ['settings', '/settings'],
  ['hub', '/hub'],
  ['hub-grades', '/hub/grades'],
  ['hub-activities', '/hub/activities'],
  ['hub-stats', '/hub/stats'],
];

/** Random ids → the same few on every recording, so a new recording changes only what changed; no tickets are kept. */
function stable(text) {
  const seen = new Map();
  return text.replace(/eyJ[\w-]+\.[\w-]+\.[\w-]+/g, 'ticket').replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/g, (id) => {
    if (!seen.has(id)) seen.set(id, `00000000-0000-7000-8000-${String(seen.size + 1).padStart(12, '0')}`);
    return seen.get(id);
  });
}

const report = [];
const started = Date.now();
try {
  for (const lang of langs) {
    const people = {};
    for (const who of ['teacher', 'ta', 'student', 'student2', 'student3']) people[who] = await Person.open(who, { lang, dark });
    const ids = await buildCourse(people, lang);
    await openLive(people, ids, lang);
    await people.teacher.api('POST', `/activities/${ids.exam}/publish`, {}).catch(() => {});
    const course = (list) => list.map(([n, p]) => [`c-${n}`, `/courses/${ids.cid}${p}`]);
    const plan = [
      [people.teacher, 'teacher', [...shared, ['faq', '/help/teacher'], ...course(teacherCourse(ids))]],
      [people.student, 'student', [...shared, ['join', '/courses/join'], ['study', '/study'], ...course(studentCourse(ids))]],
    ];
    const guest = await Person.open('guest', { lang, dark, signIn: false });
    plan.push([guest, 'guest', [['login', '/login']]]);
    for (const [p, role, pages] of plan) {
      if (record && role !== 'guest') {
        p.recorded = { routes: {}, snapshot: null };
        p.recorded.routes['GET /me'] = await p.api('GET', '/me');
        await p.load('/home');
        await p.settle();
      }
      for (const [name, path] of pages) {
        if (!only.test(`${role}/${name}`)) continue;
        const from = p.problems.length;
        const entry = { lang, theme, role, name, path };
        try {
          await p.go(path);
          if (p.path() !== path) entry.landed = p.path();
          for (const [w, h] of sizes) {
            await p.page.setViewportSize({ width: w, height: h });
            await sleep(350);
            await p.shot(`screens/${lang}-${theme}/${w}/${role}-${name}`);
          }
        } catch (e) {
          entry.error = e.message;
        }
        const problems = p.problems.slice(from);
        if (problems.length) entry.problems = problems;
        if (entry.error || entry.landed || entry.problems) report.push(entry);
      }
      if (p.recorded) {
        const dir = join(ROOT, 'app/test/fixtures/layout');
        mkdirSync(dir, { recursive: true });
        const data = { recorded_at: Date.now(), pages: Object.fromEntries(pages), ...p.recorded };
        writeFileSync(join(dir, `${lang}-${role}.json`), `${stable(JSON.stringify(data, null, 1))}\n`);
      }
    }
    for (const p of [...Object.values(people), guest]) await p.close();
  }
} finally {
  await closeBrowser();
  mkdirSync(OUT, { recursive: true });
  writeFileSync(join(OUT, `screens-${theme}.json`), JSON.stringify(report, null, 2));
}
for (const r of report) console.log(`${r.lang} ${r.role}/${r.name}: ${[r.error, r.landed && `→ ${r.landed}`, ...(r.problems ?? [])].filter(Boolean).join(' | ')}`);
console.log(`done in ${Math.round((Date.now() - started) / 1000)} s; ${report.length} pages with notes; ${OUT}/screens`);
