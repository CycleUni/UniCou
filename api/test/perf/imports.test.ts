/** Statements the school import routes send to Postgres (SDD §22.116); see course.test.ts. None of them grows with the rows. */
import { describe, expect, it } from 'vitest';
import { setQueryProbe } from '../../src/db';
import { call } from '../helpers/app';
import { bearer, createSchool, createUser } from '../helpers/fixtures';
import { at, checked, ok, quietRunner, type RunJson, type Who } from '../helpers/imports';
import { noHints } from '../helpers/statements';

noHints();

async function counted(w: Who, method: string, path: string, body?: unknown): Promise<number> {
  const sent: string[] = [];
  setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
  try {
    const res = await call(method, path, { headers: w.h, env: w.env, ...(body === undefined ? {} : { body }) });
    expect(res.status, await res.clone().text()).toBeLessThan(300);
    return sent.length;
  } finally {
    setQueryProbe(undefined);
  }
}

describe('statements per request', () => {
  it('school imports', async () => {
    const schoolId = await createSchool();
    const admin = await createUser({ role: 'admin', adminScope: 'school', schoolId });
    const w: Who = { env: quietRunner().env, schoolId, h: await bearer(admin) };
    const rows = Array.from({ length: 300 }, (_, i) => ({
      course_code: `C${i % 30}`,
      course_title: 'C',
      role: i < 30 ? ('teacher' as const) : ('student' as const),
      email: `perf${i}@example.edu`,
    }));
    const seen: Record<string, number> = {};
    seen.start = await counted(w, 'POST', at(w), { term: '1151', file_name: 'r.csv', rows: rows.length });
    const [run] = (await ok<{ results: RunJson[] }>(w, 'GET', at(w))).results;
    const one = at(w, `/${run?.id}`);
    seen.rows = await counted(w, 'PUT', `${one}/rows`, { rows: rows.map((r, i) => ({ n: i + 1, ...r })) });
    seen.check = await counted(w, 'POST', `${one}/check`);
    seen.cancel = await counted(w, 'POST', `${one}/cancel`);
    const ready = await checked(w, '1151', rows);
    seen.list = await counted(w, 'GET', at(w));
    seen.get = await counted(w, 'GET', at(w, `/${ready.id}`));
    seen.course = await counted(w, 'GET', at(w, `/${ready.id}/courses/C1`));
    seen.apply = await counted(w, 'POST', at(w, `/${ready.id}/apply`));
    seen.problems = await counted(w, 'GET', at(w, `/${ready.id}/problems?part=people`));
    seen.overview = await counted(w, 'GET', '/admin/overview');
    seen.terms = await counted(w, 'GET', `/admin/schools/${schoolId}/terms`);
    console.log(`statements school imports: ${JSON.stringify(seen)}`);
    expect(seen).toMatchObject({ start: 2, rows: 2, check: 2, cancel: 2, list: 2, get: 2, course: 2, apply: 2 });
    expect({ problems: seen.problems, overview: seen.overview, terms: seen.terms }).toEqual({ problems: 2, overview: 2, terms: 2 });
  });
});
