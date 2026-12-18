/**
 * Statements each request of an App start and of a check-in sends to Postgres. Through Hyperdrive every statement counts toward the
 * daily query allowance (free plan: 100,000 a day, BEGIN and COMMIT included), so these are pinned: a change that sends more fails
 * here and has to raise the number on purpose. The numbers are printed too (`statements …`), for the load estimate in the docs.
 */
import { describe, expect, it } from 'vitest';
import { setQueryProbe } from '../src/db';
import { call } from './helpers/app';
import { bearer } from './helpers/fixtures';
import { checkIn, liveCourse, openSheet } from './helpers/live';

interface Count {
  status: number;
  statements: number;
  writes: number;
}

async function counted(name: string, send: () => Promise<Response>): Promise<Count> {
  const sent: string[] = [];
  setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
  try {
    const res = await send();
    await res.arrayBuffer();
    const writes = sent.filter((q) => /^\s*(insert|update|delete)\b/i.test(q)).length;
    console.log(`statements ${name}: ${sent.length} (${writes} writes)`);
    return { status: res.status, statements: sent.length, writes };
  } finally {
    setQueryProbe(undefined);
  }
}

describe('statements per request', () => {
  it('an App start as a student, opening a course and checking in stay within their budget', async () => {
    const lc = await liveCourse(2);
    const [student = lc.teacher] = lc.students;
    const headers = await bearer(student);
    const sheet = await openSheet(lc);
    const runs: [string, () => Promise<Response>, number][] = [
      ['GET /status', () => call('GET', '/status'), 2],
      ['GET /me', () => call('GET', '/me', { headers }), 8],
      ['GET /me/home', () => call('GET', '/me/home', { headers }), 24],
      ['GET /me/timetable?friends=1', () => call('GET', '/me/timetable?friends=1', { headers }), 16],
      ['POST /me/live/ticket', () => call('POST', '/me/live/ticket', { headers }), 6],
      ['GET /courses/{cid}?open=true', () => call('GET', `/courses/${lc.cid}?open=true`, { headers }), 24],
      ['POST /attendance/{id}/check-in', () => checkIn(lc, student, sheet.id), 12],
    ];
    for (const [name, send, budget] of runs) {
      const n = await counted(name, send);
      expect.soft({ name, status: n.status }).toEqual({ name, status: 200 });
      expect.soft({ name, statements: Math.min(n.statements, budget) }).toEqual({ name, statements: n.statements });
    }
  });
});
