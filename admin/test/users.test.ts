import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { Access, SchoolRef } from '../src/lib/access';
import type { AdminUser } from '../src/lib/api';
import { editDialog } from '../src/lib/users';

const access: Access = { platform: true, super: true, schools: [] };
const user = { id: 'u', role: 'student', admin_scope: 'school', school: { id: 's1', name: 'North High' }, display_name: 'Amy', email: 'a@x', is_active: true, is_banned: false, updated_at: 7 } as unknown as AdminUser;

beforeEach(() => {
  document.body.innerHTML = '';
  HTMLDialogElement.prototype.showModal = function (this: HTMLDialogElement) {
    this.setAttribute('open', '');
  };
  HTMLDialogElement.prototype.close = function (this: HTMLDialogElement) {
    this.removeAttribute('open');
  };
});

/** Opens the dialog, changes the role and saves; returns what was sent. */
async function saveRole(schools: SchoolRef[] | null, u: AdminUser = user): Promise<Record<string, unknown>> {
  const fetch = vi.fn(async () => new Response('{}', { status: 200 }));
  vi.stubGlobal('fetch', fetch);
  editDialog(access, u, schools, () => {});
  const role = document.querySelector<HTMLSelectElement>('select[name=role]')!;
  role.value = 'teacher';
  document.querySelector<HTMLButtonElement>('dialog button.primary')!.click();
  await vi.waitFor(() => expect(fetch).toHaveBeenCalled());
  const [, init] = fetch.mock.calls[0] as unknown as [string, RequestInit];
  return JSON.parse(init.body as string) as Record<string, unknown>;
}

const chosen = () => document.querySelector<HTMLSelectElement>('select[name=school]')!.selectedOptions[0]!;

describe('editDialog and the school list', () => {
  it.each([
    ['could not be loaded', null],
    ['does not hold the school of the user', [{ id: 's2', name: 'South High' }] as SchoolRef[]],
  ])('keeps the current school when the list %s', async (_, schools) => {
    expect(await saveRole(schools)).toEqual({ expected_updated_at: 7, role: 'teacher' });
    editDialog(access, user, schools, () => {});
    expect([chosen().value, chosen().textContent, chosen().disabled]).toEqual(['s1', 'North High', true]);
  });

  it('says that the list could not be loaded', () => {
    editDialog(access, user, null, () => {});
    expect(document.querySelector('dialog')!.textContent).toContain('無法載入學校清單');
    document.body.innerHTML = '';
    editDialog(access, user, [], () => {});
    expect(document.querySelector('dialog')!.textContent).not.toContain('無法載入學校清單');
  });
});

describe('editDialog and who names school administrators', () => {
  const offered = (who: Access, u: AdminUser, uniauth: boolean) => {
    document.body.innerHTML = '';
    editDialog(who, u, [], () => {}, false, uniauth);
    const values = (name: string) => [...document.querySelector<HTMLSelectElement>(`select[name=${name}]`)!.options].map((o) => o.value);
    return { role: values('role'), scope: values('scope') };
  };
  const plain = { ...user, admin_scope: 'platform' } as AdminUser;
  const left = { ...user, role: 'admin' } as AdminUser;
  const platform: Access = { ...access, super: false };

  it('offers no school administrator with UniAuth, where they are named', () => {
    expect(offered(access, plain, false).scope).toEqual(['super', 'platform', 'school']);
    expect(offered(access, plain, true).scope).toEqual(['super', 'platform']);
    // A platform admin then has no administrator to make at all.
    expect(offered(platform, plain, true).role).toEqual(['student', 'ta', 'teacher']);
    expect(offered(platform, plain, false).role).toContain('admin');
  });

  it('keeps one left over from before, to be turned back', () => {
    expect(offered(platform, left, true)).toEqual({ role: ['student', 'ta', 'teacher', 'admin'], scope: ['school'] });
  });
});
