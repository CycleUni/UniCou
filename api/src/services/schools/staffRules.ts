/**
 * Who counts as staff of a school (SDD §22.42). A school mailbox alone proves nothing — students have one too — so only
 * two things make a teacher without a reviewer: the school's sign-in calling the person a teacher, or, for a school whose
 * students have their own mail domain and whose platform admin switched it on, an address on a staff domain.
 */
import { eq } from 'drizzle-orm';
import { createDb, schools, runBatch } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import type { SchoolRow } from './registry';

/**
 * Affiliation values that make a teacher unless the school has its own list. Teaching roles only: "staff" and its Chinese equivalent
 * include office staff, and "employee" and "member" also cover students.
 */
export const DEFAULT_STAFF_AFFILIATIONS = ['faculty', 'teacher', '教師', '專任教師', '兼任教師'];
/** Anyone also described as one of these is not promoted: a student assistant is often "staff" too. */
const STUDENT_AFFILIATIONS = new Set(['student', '學生']);

function parseList(raw: string | null): string[] | null {
  if (raw === null) return null;
  try {
    const v: unknown = JSON.parse(raw);
    return Array.isArray(v) ? v.filter((x): x is string => typeof x === 'string') : [];
  } catch {
    return [];
  }
}

export const schoolDomains = (school: SchoolRow): string[] => parseList(school.uniauthDomainsJson) ?? [];
export const staffAffiliations = (school: SchoolRow): string[] | null => parseList(school.staffAffiliationsJson);

/** [affiliation] is what the school sent: one value or several joined with ";" or ",", possibly scoped (faculty@x.edu). */
export function isStaffAffiliation(affiliation: string | undefined, school: SchoolRow): boolean {
  const values = (affiliation ?? '')
    .split(/[;,|]/)
    .map((v) => (v.split('@')[0] ?? '').trim().toLowerCase())
    .filter((v) => v !== '');
  if (values.some((v) => STUDENT_AFFILIATIONS.has(v))) return false;
  const staff = new Set((staffAffiliations(school) ?? DEFAULT_STAFF_AFFILIATIONS).map((v) => v.toLowerCase()));
  return values.some((v) => staff.has(v));
}

const under = (domain: string, base: string) => domain === base || domain.endsWith(`.${base}`);
const domainOf = (email: string) => email.slice(email.lastIndexOf('@') + 1).toLowerCase();

/**
 * The address is on one of the school's domains and not on its students' (the more specific domain decides, so
 * students on a subdomain of the staff one, or the other way round, are told apart).
 */
export function isSchoolEmail(email: string, school: SchoolRow): boolean {
  const domain = domainOf(email);
  const student = school.uniauthStudentDomain ?? '';
  const best = schoolDomains(school)
    .filter((d) => d !== student && under(domain, d))
    .sort((a, b) => b.length - a.length)[0];
  if (best === undefined) return false;
  return !(student !== '' && under(domain, student) && student.length > best.length);
}

/**
 * The address is on any domain of the school's, the students' included: whom a roster may make a teacher (SDD §22.20). Many who teach
 * are graduate students too, and the school may speak for its own people, only not for anybody else's.
 */
export function onSchoolDomain(email: string, school: SchoolRow): boolean {
  const domain = domainOf(email);
  return [...schoolDomains(school), school.uniauthStudentDomain ?? ''].some((d) => d !== '' && under(domain, d));
}

/** The school's domains can tell staff from students at all: it names a student domain and has another one. */
export function canTellStaffByDomain(school: SchoolRow): boolean {
  const student = school.uniauthStudentDomain ?? '';
  return school.uniauthId !== null && student !== '' && schoolDomains(school).some((d) => d !== student);
}

/**
 * The rule that approves an application by the address alone. Stricter than [isSchoolEmail]: the domain must be one of
 * the staff domains exactly, since an unlisted subdomain could be anyone's (alumni, a lab, a club).
 */
export function staffEmailApproves(email: string, school: SchoolRow): boolean {
  if (!school.autoApproveStaffDomain || school.uniauthActive !== true || !canTellStaffByDomain(school)) return false;
  return schoolDomains(school).includes(domainOf(email)) && isSchoolEmail(email, school);
}

export interface TeacherRules {
  auto_approve_staff_domain: boolean;
  /** null = the built-in list. */
  staff_affiliations: string[] | null;
}

/** PUT /admin/schools/{id}/teacher-rules (platform admins). */
export async function setTeacherRules(env: Env, actorId: string, schoolId: string, rules: TeacherRules, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [school] = await db.select().from(schools).where(eq(schools.id, schoolId)).limit(1);
  if (!school) throw new AppError('common.errNotFound');
  if (rules.auto_approve_staff_domain && !canTellStaffByDomain(school))
    throw new AppError('common.errValidation', { extra: { fields: { auto_approve_staff_domain: 'schools.validation.noStudentDomain' } } });
  await runBatch(db, [
    db
      .update(schools)
      .set({
        autoApproveStaffDomain: rules.auto_approve_staff_domain,
        staffAffiliationsJson: rules.staff_affiliations === null ? null : JSON.stringify(rules.staff_affiliations),
        updatedAt: now(),
        updatedBy: actorId,
      })
      .where(eq(schools.id, schoolId)),
    auditInsert(db, { actorId, action: 'school.teacher_rules', targetType: 'school', targetId: schoolId, details: { ...rules }, ...meta }),
  ]);
}
