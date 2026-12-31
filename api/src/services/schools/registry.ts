/**
 * UniAuth's shared school registry, mirrored into `schools` (SDD §22.42; AUTH_BACKEND=uniauth only).
 *
 * A local school keeps its own id: everything of UniCou's points at it, and so does everything UniCou adds to a school
 * (class periods, roster source, staff rules), none of which a sync touches. `schools.uniauth_id` is the link; the other
 * `uniauth_*` columns and the name of a linked school belong to the registry.
 *
 * A registry school without a local row is linked to an existing one only when exactly one fits — the same name, else a
 * school sign-in domain in common — and gets a new row otherwise. A platform admin can correct the link.
 */
import { callAuth, READ_RETRIES } from '../../lib/uniauthCall';
import { eq, sql, type SQL } from 'drizzle-orm';
import { createDb, platformSettings, schools, schoolSso, runBatch, type Database } from '../../db';
import type { Env } from '../../env';
import { bumpVersions } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { inList } from '../../lib/sql';
import type { UniAuthSchool } from '../../lib/uniauth';
import { now } from '../../lib/time';
import { writeTogether } from '../../lib/writeTogether';
import { oneWrite } from '../courses/oneWrite';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { SCHOOL_LINKS_NS } from '../admin/staff';
import { unwrapAuth } from '../accounts/uniauth';
import { SCHOOL_PERIODS_NS } from '../periods/periods';

const VERSION_KEY = 'uniauth.schools_version';
/** The limit of a school name here (schemas/schools.ts). */
const NAME_MAX = 60;
const CHUNK = 50;

export type SchoolRow = typeof schools.$inferSelect;

const domainsOf = (r: UniAuthSchool): string[] => [...new Set([r.emailDomain, ...r.emailDomains].map((d) => d.toLowerCase()))];
const normName = (s: string) => s.trim().toLowerCase().replaceAll('臺', '台').replace(/\s+/g, ' ');
const displayName = (r: UniAuthSchool) =>
  Array.from(r.translations['zh-TW']?.name?.trim() || r.name.trim())
    .slice(0, NAME_MAX)
    .join('');

function parseList(raw: string | null): string[] {
  if (raw === null) return [];
  try {
    const v: unknown = JSON.parse(raw);
    return Array.isArray(v) ? v.filter((x): x is string => typeof x === 'string') : [];
  } catch {
    return [];
  }
}

const mirrored = (r: UniAuthSchool) => ({
  uniauthId: r.id,
  uniauthDomainsJson: JSON.stringify(domainsOf(r)),
  uniauthStudentDomain: r.studentEmailDomain.toLowerCase(),
  uniauthActive: r.isActive,
});

export interface SyncReport {
  version: number;
  created: number;
  linked: number;
  updated: number;
}

/** Write [records] onto the local rows, linking or creating as needed. Safe to repeat. */
async function applyRecords(env: Env, records: UniAuthSchool[]): Promise<Omit<SyncReport, 'version'>> {
  const report = { created: 0, linked: 0, updated: 0 };
  if (records.length === 0) return report;
  const db = createDb(env.UNICOU_DB);
  const locals = await db.select({ id: schools.id, name: schools.name, uniauthId: schools.uniauthId }).from(schools);
  const ssoDomains = new Map(
    (await db.select({ id: schoolSso.schoolId, domains: schoolSso.emailDomainsJson }).from(schoolSso)).map((r) => [
      r.id,
      parseList(r.domains),
    ]),
  );
  const byUniauth = new Map(locals.flatMap((l) => (l.uniauthId === null ? [] : [[l.uniauthId, l] as const])));
  const unlinked = locals.filter((l) => l.uniauthId === null);
  const taken = new Map(locals.map((l) => [l.name.toLowerCase(), l.id]));

  // Which unlinked local school each new registry school could be.
  const candidates = new Map<string, string[]>();
  for (const r of records) {
    if (byUniauth.has(r.id) || !r.isActive) continue;
    const names = new Set([r.name, ...Object.values(r.translations).flatMap((t) => (t.name ? [t.name] : []))].map(normName));
    let found = unlinked.filter((l) => names.has(normName(l.name)));
    if (found.length === 0) {
      const domains = new Set(domainsOf(r));
      found = unlinked.filter((l) => ssoDomains.get(l.id)?.some((d) => domains.has(d)));
    }
    candidates.set(
      r.id,
      found.map((l) => l.id),
    );
  }
  const claims = new Map<string, number>();
  for (const ids of candidates.values()) for (const id of ids) claims.set(id, (claims.get(id) ?? 0) + 1);

  const t = now();
  const statements = [];
  for (const r of records) {
    const linkedRow = byUniauth.get(r.id);
    const [only, ...others] = candidates.get(r.id) ?? [];
    const match =
      linkedRow ?? (only !== undefined && others.length === 0 && claims.get(only) === 1 ? locals.find((l) => l.id === only) : undefined);
    const wanted = displayName(r);
    if (match !== undefined) {
      // The registry's name, unless another school here already has it.
      const holder = taken.get(wanted.toLowerCase());
      const name = holder === undefined || holder === match.id ? wanted : match.name;
      taken.set(name.toLowerCase(), match.id);
      statements.push(
        db
          .update(schools)
          .set({ ...mirrored(r), name, updatedAt: t })
          .where(eq(schools.id, match.id)),
      );
      report[linkedRow === undefined ? 'linked' : 'updated']++;
    } else if (r.isActive) {
      const id = uuidv7();
      const suffix = ` (${r.id})`;
      const name = taken.has(wanted.toLowerCase())
        ? Array.from(wanted)
            .slice(0, Math.max(0, NAME_MAX - suffix.length))
            .join('') + suffix
        : wanted;
      taken.set(name.toLowerCase(), id);
      // A concurrent sync may have made the row already: then this one is a no-op.
      statements.push(
        db
          .insert(schools)
          .values({ id, name, ...mirrored(r), createdAt: t, updatedAt: t })
          .onConflictDoNothing(),
      );
      report.created++;
    }
  }
  for (let i = 0; i < statements.length; i += CHUNK) {
    const [first, ...rest] = statements.slice(i, i + CHUNK);
    if (first !== undefined) await runBatch(db, [first, ...rest]);
  }
  if (statements.length > 0) await bumpVersions(env, [SCHOOL_PERIODS_NS, SCHOOL_LINKS_NS]);
  return report;
}

async function storedVersion(env: Env): Promise<number> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ value: platformSettings.valueJson })
    .from(platformSettings)
    .where(eq(platformSettings.key, VERSION_KEY))
    .limit(1);
  const v = Number(row?.value ?? 0);
  return Number.isInteger(v) && v > 0 ? v : 0;
}

/**
 * Fetch what changed since the last sync and apply it. [announced]: the version of a `school.changed` event, always
 * fetched again — UniAuth numbers a change before its rows are written, so an earlier sync may have seen the number
 * without them. [full]: everything.
 */
export async function syncSchoolRegistry(env: Env, opts: { announced?: number; full?: boolean } = {}): Promise<SyncReport> {
  const stored = await storedVersion(env);
  const since = opts.full ? 0 : Math.max(0, Math.min(stored, (opts.announced ?? Infinity) - 1));
  const data = unwrapAuth(await callAuth(() => env.UNICOU_AUTH.listSchools({ since }), { name: 'listSchools', retries: READ_RETRIES }));
  const report = await applyRecords(env, data.schools);
  const version = Math.max(stored, data.version);
  if (version === stored) return { version, ...report };
  const t = now();
  await createDb(env.UNICOU_DB)
    .insert(platformSettings)
    .values({ key: VERSION_KEY, valueJson: String(version), updatedAt: t })
    .onConflictDoUpdate({ target: platformSettings.key, set: { valueJson: String(version), updatedAt: t } });
  return { version, ...report };
}

/** [also]: a write (with a RETURNING) sent in the same statement; the read does not see it. */
async function rowByUniauthId(env: Env, uniauthId: string, also?: (db: Database) => SQL): Promise<SchoolRow | null> {
  const db = createDb(env.UNICOU_DB);
  const from = also === undefined ? db : db.with(db.$with('also', { x: sql`x` }).as(also(db)));
  const [row] = await from.select().from(schools).where(eq(schools.uniauthId, uniauthId)).limit(1);
  return row ?? null;
}

/** The local school for a registry id, fetched from UniAuth when no sync has brought it yet. Null: no such active school. [also]: see rowByUniauthId. */
export async function schoolForUniauthId(env: Env, uniauthId: string, also?: (db: Database) => SQL): Promise<SchoolRow | null> {
  const row = await rowByUniauthId(env, uniauthId, also);
  if (row !== null) return row;
  const record = unwrapAuth(
    await callAuth(() => env.UNICOU_AUTH.getSchool({ id: uniauthId }), { name: 'getSchool', retries: READ_RETRIES }),
  );
  if (record === null || !record.isActive) return null;
  await applyRecords(env, [record]);
  return rowByUniauthId(env, uniauthId);
}

/** "Sign in with your school" buttons: the schools UniAuth can sign in, under their ids here. */
export async function uniauthSsoSchools(env: Env): Promise<{ id: string; name: string; button_label: string | null }[]> {
  const r = await callAuth(() => env.UNICOU_AUTH.listSsoSchools(), { name: 'listSsoSchools', retries: READ_RETRIES });
  const listed = unwrapAuth(r);
  if (listed.length === 0) return [];
  const ids = listed.map((s) => s.id);
  const rows = await createDb(env.UNICOU_DB).select().from(schools).where(inList(schools.uniauthId, ids));
  const known = new Map(rows.map((row) => [row.uniauthId, row]));
  const out: { id: string; name: string; button_label: string | null }[] = [];
  for (const s of listed) {
    const row = known.get(s.id) ?? (await schoolForUniauthId(env, s.id));
    if (row !== null) out.push({ id: row.id, name: row.name, button_label: s.buttonLabel });
  }
  return out;
}

/** True when nothing here refers to the school and UniCou has added nothing to it: a row a sync made, safe to drop. */
async function isBare(env: Env, row: SchoolRow): Promise<boolean> {
  if (row.periodsJson !== null || row.staffAffiliationsJson !== null || row.autoApproveStaffDomain) return false;
  const [used] = await createDb(env.UNICOU_DB).execute(
    sql`SELECT 1 AS x WHERE EXISTS (SELECT 1 FROM users WHERE school_id = ${row.id})
       OR EXISTS (SELECT 1 FROM courses WHERE school_id = ${row.id})
       OR EXISTS (SELECT 1 FROM teacher_applications WHERE school_id = ${row.id})
       OR EXISTS (SELECT 1 FROM school_sso WHERE school_id = ${row.id})
       OR EXISTS (SELECT 1 FROM school_roster_sources WHERE school_id = ${row.id})
       OR EXISTS (SELECT 1 FROM school_roster_syncs WHERE school_id = ${row.id})
       OR EXISTS (SELECT 1 FROM import_sources WHERE school_id = ${row.id})
       OR EXISTS (SELECT 1 FROM import_runs WHERE school_id = ${row.id})
       OR EXISTS (SELECT 1 FROM school_terms WHERE school_id = ${row.id})`,
  );
  return used === undefined;
}

/**
 * PUT /admin/schools/{id}/uniauth: say which registry school this one is (null: none). A row a sync made for that
 * registry school is removed when nothing uses it; one in use is refused (409 admin.errSchoolInUse).
 */
export async function linkSchool(env: Env, actorId: string, schoolId: string, uniauthId: string | null, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [target] = await db.select().from(schools).where(eq(schools.id, schoolId)).limit(1);
  if (!target) throw new AppError('common.errNotFound');
  const audit = () =>
    auditInsert(db, {
      actorId,
      action: 'school.link',
      targetType: 'school',
      targetId: schoolId,
      details: { uniauth_id: uniauthId },
      ...meta,
    });
  const t = now();
  if (uniauthId === null) {
    // An unlinked school is offered in the picker again, whatever the registry said (GET /schools is cached per this version).
    await oneWrite(
      db,
      [
        db
          .update(schools)
          .set({
            uniauthId: null,
            uniauthDomainsJson: null,
            uniauthStudentDomain: null,
            uniauthActive: null,
            autoApproveStaffDomain: false,
            updatedAt: t,
            updatedBy: actorId,
          })
          .where(eq(schools.id, schoolId)),
        audit(),
      ],
      { bump: [SCHOOL_PERIODS_NS, SCHOOL_LINKS_NS] },
    );
    return;
  }
  const record = unwrapAuth(
    await callAuth(() => env.UNICOU_AUTH.getSchool({ id: uniauthId }), { name: 'getSchool', retries: READ_RETRIES }),
  );
  if (record === null) throw new AppError('common.errValidation', { extra: { fields: { uniauth_id: 'schools.validation.unknown' } } });
  const holder = await rowByUniauthId(env, uniauthId);
  const drop = holder !== null && holder.id !== schoolId ? holder : null;
  if (drop !== null && !(await isBare(env, drop))) throw new AppError('admin.errSchoolInUse');
  const wanted = displayName(record);
  const [clash] = await db
    .select({ id: schools.id })
    .from(schools)
    .where(sql`lower(${schools.name}) = ${wanted.toLowerCase()}`)
    .limit(1);
  const name = clash === undefined || clash.id === schoolId || clash.id === drop?.id ? wanted : target.name;
  const update = db
    .update(schools)
    .set({
      ...mirrored(record),
      name,
      // The rule was switched on looking at the previous school's domains.
      ...(target.uniauthId === uniauthId ? {} : { autoApproveStaffDomain: false }),
      updatedAt: t,
      updatedBy: actorId,
    })
    .where(eq(schools.id, schoolId));
  if (drop === null) await writeTogether(db, [update, audit()]);
  // In order: the row dropped holds the registry id the other one takes.
  else await runBatch(db, [db.delete(schools).where(eq(schools.id, drop.id)), update, audit()]);
  await bumpVersions(env, [SCHOOL_PERIODS_NS, SCHOOL_LINKS_NS]);
}
