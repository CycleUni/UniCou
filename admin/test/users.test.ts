import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { AdminSchool, AdminUser, Me } from '../src/lib/api';
import { editDialog } from '../src/lib/users';

const me = { id: 'me', role: 'admin', admin_scope: 'super' } as Me;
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
async function saveRole(schools: AdminSchool[] | null, u: AdminUser = user): Promise<Record<string, unknown>> {
  const fetch = vi.fn(async () => new Response('{}', { status: 200 }));
  vi.stubGlobal('fetch', fetch);
  editDialog(me, u, schools, () => {});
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
    ['does not hold the school of the user', [{ id: 's2', name: 'South High' }] as AdminSchool[]],
  ])('keeps the current school when the list %s', async (_, schools) => {
    expect(await saveRole(schools)).toEqual({ expected_updated_at: 7, role: 'teacher' });
    editDialog(me, user, schools, () => {});
    expect([chosen().value, chosen().textContent, chosen().disabled]).toEqual(['s1', 'North High', true]);
  });

  it('says that the list could not be loaded', () => {
    editDialog(me, user, null, () => {});
    expect(document.querySelector('dialog')!.textContent).toContain('無法載入學校清單');
    document.body.innerHTML = '';
    editDialog(me, user, [], () => {});
    expect(document.querySelector('dialog')!.textContent).not.toContain('無法載入學校清單');
  });
});
