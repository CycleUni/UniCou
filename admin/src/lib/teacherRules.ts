/** Who becomes a teacher of a school without a reviewer (SDD §22.42): one dialog for `/schools` and the teacher review page. */
import { api, type AdminSchool } from './api';
import { t } from './i18n';
import { guarded, h, toast } from './ui';

/** `link`: also which registry school this is (platform admins, `/schools`). */
export function editTeacherRules(s: AdminSchool, { link = false, saved }: { link?: boolean; saved?: () => Promise<void> } = {}): void {
  const rules = s.teacher_rules;
  if (!rules) return;
  const dlg = h('dialog', { class: 'dlg' });
  const close = () => {
    dlg.close();
    dlg.remove();
  };
  const code = h('input', { type: 'text', maxlength: 36, value: s.registry?.id ?? '', placeholder: 'TW-NTU' }) as HTMLInputElement;
  const bySso = h('input', { type: 'checkbox' }) as HTMLInputElement;
  bySso.checked = rules.staff_affiliations === null || rules.staff_affiliations.length > 0;
  const values = h('input', { type: 'text', value: (rules.staff_affiliations ?? []).join(', '), placeholder: 'faculty, teacher, 教師' }) as HTMLInputElement;
  const byDomain = h('input', { type: 'checkbox' }) as HTMLInputElement;
  byDomain.checked = rules.auto_approve_staff_domain;
  byDomain.disabled = !rules.can_auto_approve_by_domain;
  const form = h(
    'form',
    { class: 'form', method: 'dialog' },
    link ? h('label', { class: 'f' }, t('CycleUni 學校代碼（清空＝解除對應）'), code) : null,
    h('label', { class: 'row' }, bySso, t('校園帳號登入的身分別是教師時，自動成為教師')),
    h('label', { class: 'f' }, t('代表教師的身分值（以逗號分隔，留空＝預設值）'), values),
    h('label', { class: 'row' }, byDomain, t('教職員信箱網域的教師申請自動核准')),
    h(
      'p',
      { class: 'muted' },
      rules.can_auto_approve_by_domain
        ? t('僅在學生無法取得這些網域的信箱時開啟（學生網域：{domain}）。', { domain: s.registry?.student_email_domain ?? '' })
        : t('主檔未設定此學校的學生專用網域，無法僅依信箱區分教師與學生。'),
    ),
    h(
      'div',
      { class: 'row end' },
      h('button', { class: 'btn', type: 'button', onclick: close }, t('取消')),
      h('button', { class: 'btn primary', type: 'submit' }, t('儲存')),
    ),
  );
  form.addEventListener('submit', (e) => {
    e.preventDefault();
    void guarded(form.querySelector<HTMLButtonElement>('button[type=submit]'), async () => {
      const id = link ? code.value.trim().toUpperCase() || null : (s.registry?.id ?? null);
      const relinked = id !== (s.registry?.id ?? null);
      if (relinked) await api('PUT', `/admin/schools/${s.id}/uniauth`, { uniauth_id: id });
      const list = values.value.split(/[,，]/).map((v) => v.trim()).filter(Boolean);
      await api('PUT', `/admin/schools/${s.id}/teacher-rules`, {
        // The domain rule was chosen for the school it was linked to before.
        auto_approve_staff_domain: !relinked && byDomain.checked,
        staff_affiliations: !bySso.checked ? [] : list.length > 0 ? list : null,
      });
      close();
      toast(t('已儲存'));
      await saved?.();
    });
  });
  dlg.append(h('h3', { class: 'm-lead' }, s.name), form);
  dlg.addEventListener('cancel', close);
  document.body.append(dlg);
  dlg.showModal();
}
