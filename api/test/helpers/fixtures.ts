/** Test fixtures: users, courses, members, and directly minted tokens. */
import { env } from 'cloudflare:workers';
import type { GlobalRole } from '../../src/services/accounts/users';
import { uuidv7 } from '../../src/lib/ids';
import { signJwt } from '../../src/lib/jwt';
import { nowSeconds } from '../../src/lib/time';

const T = () => Date.now();

export interface TestUser {
  id: string;
  email: string;
  role: GlobalRole;
}

export async function createUser(
  opts: {
    role?: GlobalRole;
    email?: string;
    tokenVersion?: number;
    banned?: boolean;
    active?: boolean;
    activated?: boolean;
    passwordHash?: string | null;
    teacherStatus?: string;
    adminScope?: 'platform' | 'school';
    schoolId?: string | null;
  } = {},
): Promise<TestUser> {
  const id = uuidv7();
  const email = opts.email ?? `${id}@example.edu`;
  const role = opts.role ?? 'student';
  await env.DB.prepare(
    `INSERT INTO users (id, email, display_name, role, admin_scope, school_id, teacher_status, is_active, is_banned, token_version, activated_at, email_verified_at, password_hash, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  )
    .bind(
      id,
      email,
      `User ${id.slice(-4)}`,
      role,
      opts.adminScope ?? 'platform',
      opts.schoolId ?? null,
      opts.teacherStatus ?? (role === 'teacher' ? 'approved' : 'none'),
      opts.active === false ? 0 : 1,
      opts.banned ? 1 : 0,
      opts.tokenVersion ?? 0,
      opts.activated === false ? null : T(),
      opts.activated === false ? null : T(),
      opts.passwordHash ?? null,
      T(),
      T(),
    )
    .run();
  return { id, email, role };
}

/** A school row; `periods` = its own class-period table (omit to inherit the platform default). */
export async function createSchool(name?: string, periods?: { label: string; start_time: string; end_time: string }[]): Promise<string> {
  const id = uuidv7();
  await env.DB.prepare(`INSERT INTO schools (id, name, periods_json, created_at, updated_at) VALUES (?, ?, ?, ?, ?)`)
    .bind(id, name ?? `School ${id.slice(-8)}`, periods ? JSON.stringify(periods) : null, T(), T())
    .run();
  return id;
}

export async function accessToken(
  user: { id: string },
  opts: { tv?: number; authTime?: number; ttl?: number; fam?: string } = {},
): Promise<string> {
  return signJwt(
    env.SECRET_KEY,
    'access',
    user.id,
    { auth_time: opts.authTime ?? nowSeconds(), fam: opts.fam ?? uuidv7(), tv: opts.tv ?? 0 },
    { ttlSeconds: opts.ttl ?? 900 },
  );
}

export async function bearer(user: { id: string }, opts: Parameters<typeof accessToken>[1] = {}): Promise<Record<string, string>> {
  return { Authorization: `Bearer ${await accessToken(user, opts)}` };
}

export async function createCourse(
  owner: { id: string },
  opts: { joinCode?: string | null; visible?: boolean; title?: string } = {},
): Promise<string> {
  const id = uuidv7();
  await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO courses (id, owner_id, title, join_code, visible_to_students, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)`,
    ).bind(id, owner.id, opts.title ?? 'Course', opts.joinCode ?? null, opts.visible === false ? 0 : 1, T(), T()),
    env.DB.prepare(
      `INSERT INTO course_members (course_id, user_id, course_role, joined_via, created_at) VALUES (?, ?, 'owner', 'owner', ?)`,
    ).bind(id, owner.id, T()),
  ]);
  return id;
}

export async function addMember(courseId: string, user: { id: string }, role: 'ta' | 'student', seat?: number): Promise<void> {
  await env.DB.prepare(
    `INSERT INTO course_members (course_id, user_id, course_role, seat_no, joined_via, created_at) VALUES (?, ?, ?, ?, 'manual', ?)`,
  )
    .bind(courseId, user.id, role, role === 'student' ? (seat ?? null) : null, T())
    .run();
}
