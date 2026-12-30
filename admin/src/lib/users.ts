import { type Access, isPlatform, isSuper, type SchoolRef } from './access';
import { api, type AdminUser } from './api';
import { t } from './i18n';
import { badge, confirmDialog, guarded, h, roleLabel, toast } from './ui';

export const MASKED_EMAIL = '••••••••';

/** E-mail addresses are masked across the console unless a super admin opts in (per page load), as in UniBooks. */
export const canRevealEmail = (access: Access): boolean => isSuper(access);
export const shownEmail = (email: string | null | undefined, revealed: boolean): string => (revealed ? (email ?? '') : MASKED_EMAIL);

export const userBadges = (u: AdminUser): HTMLElement[] => [
  badge(roleLabel(u.role, u.admin_scope), 'normal'),
  ...(u.is_banned ? [badge(t('停權'), 'danger')] : []),
  ...(!u.is_active ? [badge(t('停用'), 'danger')] : []),
  ...(!u.activated ? [badge(t('未啟用'), 'muted')] : []),
  ...(u.google_linked ? [badge('Google', 'muted')] : []),
];

export const patchUser = (u: AdminUser, body: Record<string, unknown>) =>
  api<AdminUser>('PATCH', `/admin/users/${u.id}`, { expected_updated_at: u.updated_at, ...body });

/** Only a super admin touches platform admins, and schools' administrators no admin account (backend enforces it too). */
export const canManage = (access: Access, myId: string, u: AdminUser): boolean =>
  u.id !== myId && (isSuper(access) || (isPlatform(access) && u.admin_scope === 'school') || u.role !== 'admin');

/**
 * `schools` is null when the list could not be loaded, which is not the same as there being none. `uniauth`: schools'
 * administrators are named there, so only an account that still is one here keeps that type.
 */
export function editDialog(access: Access, u: AdminUser, schools: SchoolRef[] | null, onSaved: () => void, emailRevealed = false, uniauth = false): void {
  const platform = isPlatform(access);
  const superAdmin = isSuper(access);
  const schoolAdmin = !uniauth || (u.role === 'admin' && u.admin_scope === 'school');
  const dlg = h('dialog', { class: 'dlg' });
  const role = h('select', { name: 'role' }) as HTMLSelectElement;
  const roles: [string, string][] = [['student', t('學生')], ['ta', t('助教')], ['teacher', t('教師')], ...(platform && (superAdmin || schoolAdmin) ? ([['admin', t('管理員')]] as [string, string][]) : [])];
  for (const [v, l] of roles) role.append(h('option', { value: v }, l));
  role.value = u.role;
  const scope = h('select', { name: 'scope' }, ...(superAdmin ? [h('option', { value: 'super' }, t('超級管理員（最高權限）')), h('option', { value: 'platform' }, t('平台管理員（全部學校）'))] : []), ...(schoolAdmin ? [h('option', { value: 'school' }, t('校方（限制權限）'))] : [])) as HTMLSelectElement;
  scope.value = u.admin_scope;
  if (scope.selectedIndex < 0) scope.value = 'platform';
  const scopeRow = h('label', { class: 'f' }, t('管理員類型'), scope);
  const sync = () => (scopeRow.hidden = !platform || role.value !== 'admin');
  role.addEventListener('change', sync);
  sync();
  // Which school the account belongs to; only platform admins assign it (users can also pick their own in the App).
  const school = h('select', { name: 'school' }, h('option', { value: '' }, t('未指定')), ...(schools ?? []).map((s) => h('option', { value: s.id }, s.name))) as HTMLSelectElement;
  // A school the list does not hold stays visible as the current choice; without it the box would read "none".
  if (u.school && !schools?.some((s) => s.id === u.school?.id)) school.append(h('option', { value: u.school.id, disabled: true }, u.school.name));
  school.value = u.school?.id ?? '';
  const current = school.value;
  const schoolRow = h('label', { class: 'f' }, t('所屬學校'), school, schools === null ? h('span', { class: 'muted' }, t('無法載入學校清單，請重新整理頁面後再改派。')) : null);
  schoolRow.hidden = !platform;
  const active = h('input', { type: 'checkbox' }) as HTMLInputElement;
  active.checked = u.is_active;
  const banned = h('input', { type: 'checkbox' }) as HTMLInputElement;
  banned.checked = u.is_banned;
  const save = h('button', { class: 'btn primary', type: 'button' }, t('儲存')) as HTMLButtonElement;
  const close = () => {
    dlg.close();
    dlg.remove();
  };
  save.addEventListener('click', () =>
    guarded(save, async () => {
      const body: Record<string, unknown> = {};
      if (role.value !== u.role) body.role = role.value;
      if (role.value === 'admin' && platform && (scope.value !== u.admin_scope || role.value !== u.role)) body.admin_scope = scope.value;
      if (platform && school.value !== current) body.school_id = school.value === '' ? null : school.value;
      if (active.checked !== u.is_active) body.is_active = active.checked;
      if (banned.checked !== u.is_banned) body.is_banned = banned.checked;
      if (Object.keys(body).length === 0) return close();
      if ((body.is_banned === true || body.is_active === false) && !(await confirmDialog(t('停用或停權後，「{name}」的所有裝置將立即登出，待審的教師申請也會撤回。確定要繼續嗎？', { name: u.display_name })))) return;
      await patchUser(u, body);
      toast(t('已儲存'));
      close();
      onSaved();
    }).catch(() => onSaved()),
  );
  dlg.append(
    h('h3', { class: 'm-title' }, u.display_name),
    h('p', { class: 'muted m-sub' }, shownEmail(u.email, emailRevealed)),
    h('p', { class: 'muted m-id' }, u.id),
    h(
      'div',
      { class: 'form' },
      h('label', { class: 'f' }, t('角色'), role),
      scopeRow,
      schoolRow,
      h(
        'div',
        { class: 'check-field' },
        h('label', { class: 'row' }, active, t('帳號啟用')),
        h('p', { class: 'muted help-text' }, t('關閉後會立即登出且無法登入，待審的教師申請也會撤回。用於已離校或暫時不用的帳號。')),
      ),
      h(
        'div',
        { class: 'check-field' },
        h('label', { class: 'row' }, banned, t('停權')),
        h('p', { class: 'muted help-text' }, t('停權後會立即登出且無法登入，待審的教師申請也會撤回。用於違規或濫用。')),
      ),
      h('div', { class: 'row end' }, h('button', { class: 'btn', type: 'button', onclick: close }, t('取消')), save),
    ),
  );
  dlg.addEventListener('cancel', close);
  document.body.append(dlg);
  dlg.showModal();
}
