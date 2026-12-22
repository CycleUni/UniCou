#!/usr/bin/env node
/**
 * What a page asks for while nobody touches it: with a healthy API, with one answering 500, and with no connection.
 * The same method + path more than 3 times in 10 s is a finding (exit code 1).
 *
 *   node scripts/e2e/retries.mjs [--only <regexp>] [--idle 15]
 */
import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { closeBrowser, Person, sleep } from './lib/browser.mjs';
import { OUT } from './lib/env.mjs';
import { buildCourse } from './lib/fixture.mjs';

const arg = (name, dflt) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : dflt;
};
const only = new RegExp(arg('only', '.'));
const idle = Number(arg('idle', '15')) * 1000;

const people = {};
for (const who of ['teacher', 'ta', 'student', 'student2', 'student3']) people[who] = await Person.open(who);
const i = await buildCourse(people, 'zh');
const c = `/courses/${i.cid}`;
const pages = {
  teacher: [
    '/home', '/courses', '/timetable', '/notifications', '/me/profile', '/me/calendar', '/me/notifications', '/me/school', '/me/periods',
    `${c}/live`, `${c}/activities`, `${c}/activities/${i.exam}/grading`, `${c}/attendance`, `${c}/attendance/summary`, `${c}/assignments`,
    `${c}/assignments/${i.hw}`, `${c}/announcements`, `${c}/announcements/${i.note}`, `${c}/discussions`, `${c}/discussions/${i.topic}`,
    `${c}/roster`, `${c}/roster/groups`, `${c}/stats`, `${c}/stats/exports`, `${c}/settings`,
  ],
  student: [
    '/home', '/study', `${c}/live`, `${c}/attendance`, `${c}/attendance/check-in`, `${c}/exams`, `${c}/exam/${i.exam}`, `${c}/assignments`,
    `${c}/assignments/${i.hw}`, `${c}/stats`, `${c}/hub/grades`,
  ],
};
const findings = [];
const table = [];
try {
  for (const [who, list] of Object.entries(pages)) {
    for (const path of list) {
      const name = `${who} ${path.replace(/[0-9a-f-]{36}/g, ':id')}`;
      if (!only.test(name)) continue;
      const row = { page: name };
      for (const mode of ['healthy', 'http-500', 'offline']) {
        // A page of its own load: nothing is cached from the page before. The session itself still works.
        const p = people[who];
        p.fault = null;
        await p.load('/');
        await p.settle();
        if (mode !== 'healthy')
          p.fault = { kind: mode === 'offline' ? 'abort' : 'status', match: (m, u) => m === 'GET' && !/\/(config|me|status)$/.test(u) };
        const since = Date.now();
        await p.go(path);
        await sleep(idle);
        const counted = new Map();
        for (const r of p.requests) if (r.t >= since) counted.set(r.key, (counted.get(r.key) ?? 0) + 1);
        row[mode] = [...counted.values()].reduce((a, b) => a + b, 0);
        for (const r of p.repeats(since)) findings.push({ page: name, mode, request: r.key.replace(/[0-9a-f-]{36}/g, ':id'), in10s: r.most, total: r.total });
        p.fault = null;
      }
      table.push(row);
      console.log(`${row.page}: healthy ${row.healthy}, 500 ${row['http-500']}, offline ${row.offline} requests in ${idle / 1000} s`);
    }
  }
} finally {
  await closeBrowser();
  mkdirSync(OUT, { recursive: true });
  writeFileSync(join(OUT, 'retries.json'), JSON.stringify({ findings, table }, null, 2));
}
for (const f of findings) console.log(`FINDING ${f.page} [${f.mode}] ${f.request}: ${f.in10s} in 10 s (${f.total} in all)`);
process.exitCode = findings.length ? 1 : 0;
