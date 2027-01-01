/** School imports in tests: runs driven step by step, without the Durable Object's own alarm. */
import { expect } from 'vitest';
import type { Env } from '../../src/env';
import { stepRun } from '../../src/services/schools/imports/runner';
import type { SyncRow } from '../../src/services/schools/rosterSync';
import { call, testEnv } from './app';
import { bearer, createUser } from './fixtures';

/** A runner that only remembers whom it was woken for. */
export function quietRunner(overrides: Partial<Env> = {}) {
  const woken: string[] = [];
  const namespace = {
    idFromName: (name: string) => name,
    get: () => ({
      wake: (id: string) => {
        woken.push(id);
        return Promise.resolve();
      },
    }),
  };
  return { woken, env: testEnv({ ...overrides, UNICOU_IMPORT_RUNNER: namespace as unknown as Env['UNICOU_IMPORT_RUNNER'] }) };
}

/** Steps until the run waits for a person or is over. */
export async function drive(env: Env, runId: string): Promise<void> {
  for (let i = 0; i < 200; i++) {
    const { next } = await stepRun(env, runId);
    if (next === null) return;
    if (next > Date.now() + 1000) throw new Error('the step failed and is to be tried later');
  }
  throw new Error('the run does not end');
}

export interface Who {
  env: Env;
  h: Record<string, string>;
  schoolId: string;
}

export interface RunJson {
  id: string;
  status: string;
  held: string[];
  counts: Record<string, number> | null;
  error: string | null;
  progress?: { done: number; total: number };
  courses?: CourseJson[];
  next_cursor?: number | null;
}

export interface CourseJson {
  code: string;
  title: string;
  course_id: string | null;
  state: string;
  added: number;
  removed: number;
  errors: string[];
  row_errors: number;
  over_share: boolean;
  result: string | null;
  result_added: number | null;
  result_removed: number | null;
  result_errors: number | null;
}

/** A new administrator of [schoolId], importing with a runner that only remembers. */
export async function importer(schoolId: string): Promise<Who> {
  const admin = await createUser({ role: 'admin', adminScope: 'school', schoolId });
  return { env: quietRunner().env, schoolId, h: await bearer(admin) };
}

export const at = (w: Who, tail = '') => `/admin/schools/${w.schoolId}/imports${tail}`;

export async function ok<T>(w: Who, method: string, path: string, body?: unknown, status = 200): Promise<T> {
  const res = await call(method, path, { headers: w.h, env: w.env, ...(body === undefined ? {} : { body }) });
  expect(res.status, await res.clone().text()).toBe(status);
  return res.json<T>();
}

/** A run with [rows] sent and checked. */
export async function checked(w: Who, term: string, rows: SyncRow[]): Promise<RunJson> {
  const run = await ok<RunJson>(w, 'POST', at(w), { term, file_name: 'roster.csv', rows: rows.length }, 201);
  const numbered = rows.map((r, i) => ({ n: i + 1, ...r }));
  for (let i = 0; i < numbered.length; i += 500) await ok(w, 'PUT', at(w, `/${run.id}/rows`), { rows: numbered.slice(i, i + 500) });
  await ok(w, 'POST', at(w, `/${run.id}/check`));
  await drive(w.env, run.id);
  return ok<RunJson>(w, 'GET', at(w, `/${run.id}`));
}

export async function applied(w: Who, run: RunJson, body: { accept_held?: boolean } = {}): Promise<RunJson> {
  await ok(w, 'POST', at(w, `/${run.id}/apply`), body);
  await drive(w.env, run.id);
  return ok<RunJson>(w, 'GET', at(w, `/${run.id}`));
}
