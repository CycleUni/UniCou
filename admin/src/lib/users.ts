import { api, type AdminSchool, type AdminUser, type Me } from './api';
import { badge, confirmDialog, guarded, h, roleLabel, toast } from './ui';

export const userBadges = (u: AdminUser): HTMLElement[] => [
  badge(roleLabel(u.role, u.admin_scope), 'normal'),
  ...(u.teacher_status === 'pending' ? [badge('待審教師', 'brick')] : []),
  ...(u.is_banned ? [badge('停權', 'danger')] : []),
  ...(!u.is_active ? [badge('停用', 'danger')] : []),
  ...(!u.activated ? [badge('未啟用', 'muted')] : []),
];

export const patchUser = (u: AdminUser, body: Record<string, unknown>) =>
  api<AdminUser>('PATCH', `/admin/users/${u.id}`, { expected_updated_at: u.updated_at, ...body });

/** School admins cannot touch any admin account (backend enforces it too). */
export const canManage = (me: Me, u: AdminUser): boolean => u.id !== me.id && (me.admin_scope === 'platform' || u.role !== 'admin');

export function editDialog(me: Me, u: AdminUser, schools: AdminSchool[], onSaved: () => void): void {
  const platform = me.admin_scope === 'platform';
  const dlg = h('dialog', { class: 'dlg' });
  const role = h('select', { name: 'role' }) as HTMLSelectElement;
  const roles: [string, string][] = [['student', '學生'], ['ta', '助教'], ['teacher', '教師'], ...(platform ? ([['admin', '管理員']] as [string, string][]) : [])];
  for (const [v, l] of roles) role.append(h('option', { value: v }, l));
  role.value = u.role;
  const scope = h('select', { name: 'scope' }, h('option', { value: 'platform' }, '平台管理員（全部權限）'), h('option', { value: 'school' }, '校方（限制權限）')) as HTMLSelectElement;
  scope.value = u.admin_scope;
  const scopeRow = h('label', { class: 'f' }, '管理員類型', scope);
  const sync = () => (scopeRow.hidden = !platform || role.value !== 'admin');
  role.addEventListener('change', sync);
  sync();
  // Which school the account belongs to; only platform admins assign it (users can also pick their own in the App).
  const school = h('select', { name: 'school' }, h('option', { value: '' }, '未指定'), ...schools.map((s) => h('option', { value: s.id }, s.name))) as HTMLSelectElement;
  school.value = u.school?.id ?? '';
  const schoolRow = h('label', { class: 'f' }, '所屬學校', school);
  schoolRow.hidden = !platform;
  const active = h('input', { type: 'checkbox' }) as HTMLInputElement;
  active.checked = u.is_active;
  const banned = h('input', { type: 'checkbox' }) as HTMLInputElement;
  banned.checked = u.is_banned;
  const save = h('button', { class: 'btn primary', type: 'button' }, '儲存') as HTMLButtonElement;
  const close = () => {
    dlg.close();
    dlg.remove();
  };
  save.addEventListener('click', () =>
    guarded(save, async () => {
      const body: Record<string, unknown> = {};
      if (role.value !== u.role) body.role = role.value;
      if (role.value === 'admin' && platform && (scope.value !== u.admin_scope || role.value !== u.role)) body.admin_scope = scope.value;
      if (platform && school.value !== (u.school?.id ?? '')) body.school_id = school.value === '' ? null : school.value;
      if (active.checked !== u.is_active) body.is_active = active.checked;
      if (banned.checked !== u.is_banned) body.is_banned = banned.checked;
      if (Object.keys(body).length === 0) return close();
      if ((body.is_banned === true || body.is_active === false) && !(await confirmDialog(`停用或停權會立即登出「${u.display_name}」的所有裝置，確定？`))) return;
      await patchUser(u, body);
      toast('已儲存');
      close();
      onSaved();
    }).catch(() => onSaved()),
  );
  dlg.append(
    h('h3', { style: 'margin:0 0 4px' }, u.display_name),
    h('p', { class: 'muted', style: 'margin:0 0 12px' }, u.email),
    h(
      'div',
      { class: 'form' },
      h('label', { class: 'f' }, '角色', role),
      scopeRow,
      schoolRow,
      h('label', { class: 'row' }, active, '帳號啟用'),
      h('label', { class: 'row' }, banned, '停權'),
      h('div', { class: 'row end' }, h('button', { class: 'btn', type: 'button', onclick: close }, '取消'), save),
    ),
  );
  dlg.addEventListener('cancel', close);
  document.body.append(dlg);
  dlg.showModal();
}
