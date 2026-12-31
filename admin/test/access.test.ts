import { describe, expect, it } from 'vitest';
import {
  type Access,
  chooseSchool,
  isPlatform,
  isSuper,
  may,
  pageOf,
  pageOpen,
  PAGES,
  schoolsFor,
  signInHref,
  staffHref,
  switchHref,
  withSchool,
} from '../src/lib/access';

const platform: Access = { platform: true, super: false, schools: [] };
const person: Access = {
  platform: false,
  super: false,
  schools: [
    { id: 's1', name: 'One', uniauth_id: null, permissions: ['unicou.school.view', 'unicou.school.audit'] },
    { id: 's2', name: 'Two', uniauth_id: 'TW-2', permissions: ['unicou.school.view', 'unicou.school.teaching'] },
  ],
};

describe('who may do what', () => {
  it('knows the platform and its top tier', () => {
    expect([isPlatform(platform), isSuper(platform), isSuper({ ...platform, super: true }), isPlatform(person)]).toEqual([true, false, true, false]);
  });

  it('gives a platform admin every school, and others what their school gives', () => {
    expect(may(platform, 'unicou.school.teaching', null)).toBe(true);
    expect(may(person, 'unicou.school.teaching', 's2')).toBe(true);
    expect(may(person, 'unicou.school.teaching', 's1')).toBe(false);
    expect(may(person, 'unicou.school.teaching', null)).toBe(false);
    expect(may(person, 'unicou.school.view', 'other')).toBe(false);
    expect(schoolsFor(person, 'unicou.school.audit').map((s) => s.id)).toEqual(['s1']);
  });

  it('opens a page by its rule', () => {
    expect(pageOpen(person, 'audit', 's1')).toBe(true);
    expect(pageOpen(person, 'audit', 's2')).toBe(false);
    expect(pageOpen(person, 'reports', 's2')).toBe(false);
    expect(pageOpen(platform, 'reports', null)).toBe(true);
    expect(pageOpen(person, 'account', null)).toBe(true);
  });

  it('has a rule for every page of the console', () => {
    const files = Object.keys(import.meta.glob('../src/pages/**/*.astro'))
      .map((f) => f.replace('../src/pages/', '').replace(/\.astro$/, '').replace(/(^|\/)index$/, ''))
      .filter((p) => p !== 'login');
    expect(files.sort()).toEqual(Object.keys(PAGES).sort());
  });
});

describe('the school in the address', () => {
  it('is the address’s, else the last used, else the first of a person’s schools', () => {
    expect(chooseSchool(person, 's2', 's1')).toBe('s2');
    expect(chooseSchool(person, 'gone', 's2')).toBe('s2');
    expect(chooseSchool(person, null, 'gone')).toBe('s1');
    expect(chooseSchool({ ...person, schools: [] }, 's1', null)).toBeNull();
  });

  it('is the address’s or none for a platform admin, never a school that does not exist', () => {
    expect(chooseSchool(platform, null, 's1')).toBeNull();
    expect(chooseSchool(platform, 's9', null, [{ id: 's1' }])).toBeNull();
    expect(chooseSchool(platform, 's1', null, [{ id: 's1' }])).toBe('s1');
    expect(chooseSchool(platform, 's9', null, null)).toBe('s9');
  });

  it('is carried by links', () => {
    expect(withSchool('/admin/users/', 's 1')).toBe('/admin/users/?school_id=s+1');
    expect(withSchool('/admin/courses/detail/?id=c&school_id=s1', 's2')).toBe('/admin/courses/detail/?id=c&school_id=s2');
    expect(withSchool('/admin/users/?school_id=s1', null)).toBe('/admin/users/');
  });

  it('drops what belonged to the old school when it changes', () => {
    expect(switchHref('/admin/users/', 's2')).toBe('/admin/users/?school_id=s2');
    expect(switchHref('/admin/courses/detail/', 's2')).toBe('/admin/courses/?school_id=s2');
    expect(switchHref('/admin/settings/periods/', null)).toBe('/admin/settings/periods/');
  });

  it('names pages and UniAuth’s page of a school', () => {
    expect(pageOf('/admin/settings/periods/', '/admin')).toBe('settings/periods');
    expect(pageOf('/admin/', '/admin')).toBe('');
    expect(staffHref('https://cycleuni.com/account/', 'TW-NTU')).toBe('https://cycleuni.com/account/admin/school-staff?school=TW-NTU');
    expect(signInHref('https://cycleuni.com/account/', 'TW-NTU')).toBe('https://cycleuni.com/account/admin/school-sign-in?school=TW-NTU');
  });
});

describe('no page or module asks the account for a right', () => {
  const sources = import.meta.glob(['../src/**/*.ts', '../src/**/*.astro'], { query: '?raw', import: 'default', eager: true }) as Record<string, string>;

  it('only shows its role as text', () => {
    const found = Object.entries(sources).flatMap(([file, text]) =>
      [...text.replaceAll('roleLabel(me.role, me.admin_scope)', '').matchAll(/(?<![\w.])(me|user)\??\.(role|admin_scope)\b|\badmin_scope\s*[!=]==|\bme\.school\b(?!\?\.name)/g)].map(
        (m) => `${file}: ${m[0]}`,
      ),
    );
    // users.ts compares the account being edited (`u`), which is data, not the reader's right.
    expect(found.filter((f) => !f.startsWith('../src/lib/users.ts: admin_scope'))).toEqual([]);
  });
});
