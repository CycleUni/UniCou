/**
 * A school's terms (`school_terms`, SDD §22.117): the code an import is filed under, a name, the first and last day. A course an import
 * creates gets its term's days. Terms of one school never overlap, so at most one is the current one.
 */
import { sql } from 'drizzle-orm';
import { createDb, raw, rowsOf, runBatch } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import type { TermInput } from '../../schemas/imports';
import type { RequestMeta } from '../admin/audit';
import { dayStart, DEFAULT_REGION, isRegion } from '../courses/terms';

export interface SchoolTerm extends TermInput {
  /** Today is one of its days, in the school's time zone. */
  current: boolean;
}

interface Row {
  region: string | null;
  code: string | null;
  name: string | null;
  first_day: string | null;
  last_day: string | null;
}

/** Newest first. */
export async function listTerms(env: Env, schoolId: string): Promise<SchoolTerm[]> {
  const rows = await rowsOf<Row>(
    createDb(env.UNICOU_DB),
    sql`SELECT s.term_region AS region, t.code, t.name, t.first_day, t.last_day FROM schools s
      LEFT JOIN school_terms t ON t.school_id = s.id WHERE s.id = ${schoolId} ORDER BY t.first_day DESC, t.code`,
  );
  const [first] = rows;
  if (first === undefined) throw new AppError('common.errNotFound');
  const region = isRegion(first.region) ? first.region : DEFAULT_REGION;
  const t = now();
  return rows.flatMap((r) =>
    r.code === null || r.name === null || r.first_day === null || r.last_day === null
      ? []
      : [
          {
            code: r.code,
            name: r.name,
            first_day: r.first_day,
            last_day: r.last_day,
            current: dayStart(region, r.first_day) <= t && t < dayStart(region, r.last_day, 1),
          },
        ],
  );
}

/**
 * Adds a term ([old] null) or changes the one of code [old]. The school's row is locked first, so of two people saving overlapping terms
 * the second sees the first's.
 */
export async function saveTerm(
  env: Env,
  schoolId: string,
  actorId: string,
  old: string | null,
  term: TermInput,
  meta: RequestMeta,
): Promise<SchoolTerm[]> {
  const db = createDb(env.UNICOU_DB);
  const others = sql`SELECT 1 FROM school_terms WHERE school_id = ${schoolId} AND code IS DISTINCT FROM ${old}`;
  const free = sql`NOT EXISTS (${others}
    AND (code = ${term.code} OR (first_day <= ${term.last_day} AND last_day >= ${term.first_day})))`;
  const write =
    old === null
      ? sql`INSERT INTO school_terms (school_id, code, name, first_day, last_day)
          SELECT s.id, ${term.code}, ${term.name}, ${term.first_day}, ${term.last_day} FROM schools s
          WHERE s.id = ${schoolId} AND ${free}
            AND (SELECT count(*) FROM school_terms WHERE school_id = s.id) < ${POLICY.SCHOOL_TERMS_MAX}
          RETURNING code`
      : sql`UPDATE school_terms SET code = ${term.code}, name = ${term.name}, first_day = ${term.first_day}, last_day = ${term.last_day}
          WHERE school_id = ${schoolId} AND code = ${old} AND ${free}
          RETURNING code`;
  const [, written] = await runBatch(db, [
    raw(sql`SELECT id FROM schools WHERE id = ${schoolId} FOR NO KEY UPDATE`),
    raw(sql`WITH w AS (${write}), a AS (
        INSERT INTO audit_events (id, actor_id, action, target_type, target_id, details_json, ip, ua, created_at, school_id)
        SELECT ${uuidv7()}, ${actorId}, ${old === null ? 'school.term_add' : 'school.term_update'}, 'school', ${schoolId},
          ${JSON.stringify({ term: term.code })}, ${meta.ip ?? null}, ${meta.ua?.slice(0, 200) ?? null}, ${now()}, ${schoolId}
        FROM w
      )
      SELECT code FROM w`),
  ]);
  const terms = await listTerms(env, schoolId);
  if ((written as unknown[]).length > 0) return terms;
  // Nothing was written: say why.
  if (old !== null && !terms.some((t) => t.code === old)) throw new AppError('common.errNotFound');
  if (terms.some((t) => t.code !== old && t.code === term.code)) throw new AppError('admin.errTermExists');
  if (terms.some((t) => t.code !== old && t.first_day <= term.last_day && t.last_day >= term.first_day))
    throw new AppError('admin.errTermOverlap');
  throw new AppError('common.errLimitReached');
}
