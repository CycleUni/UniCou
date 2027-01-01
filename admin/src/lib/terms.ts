/** A school's terms in the console (SDD §22.117): the list and the form that adds or edits one. */
import { api } from './api';
import { t } from './i18n';
import { badge, errText, h, toast } from './ui';

export interface SchoolTerm {
  code: string;
  name: string;
  first_day: string;
  last_day: string;
  current: boolean;
}

export function termRows(terms: readonly SchoolTerm[], edit: (term: SchoolTerm) => void): HTMLTableRowElement[] {
  return terms.map((term) => {
    const td = (label: string, ...content: (Node | string)[]) => h('td', { 'data-label': label }, ...content);
    return h(
      'tr',
      {},
      td(t('代碼'), term.code),
      td(t('名稱'), term.name, ...(term.current ? [' ', badge(t('目前'), 'success')] : [])),
      td(t('開始日'), term.first_day),
      td(t('結束日'), term.last_day),
      h('td', { class: 'actions' }, h('button', { class: 'btn small', type: 'button', onclick: () => edit(term) }, t('編輯'))),
    );
  });
}

let seq = 0;

/** The form in a dialog; resolves to the terms after saving, or null when cancelled. What the API refuses is said in the dialog. */
export function termDialog(school: string, term: SchoolTerm | null): Promise<SchoolTerm[] | null> {
  return new Promise((resolve) => {
    const id = `term-dlg-${++seq}`;
    const input = (attrs: Record<string, string | number | boolean>, value: string) => {
      const el = h('input', { required: true, ...attrs }) as HTMLInputElement;
      el.value = value;
      return el;
    };
    const code = input({ name: 'code', maxlength: 20, pattern: '[A-Za-z0-9_\\-]{1,20}', placeholder: '1151' }, term?.code ?? '');
    const name = input({ name: 'name', maxlength: 40 }, term?.name ?? '');
    const first = input({ name: 'first_day', type: 'date' }, term?.first_day ?? '');
    const last = input({ name: 'last_day', type: 'date' }, term?.last_day ?? '');
    const error = h('p', { class: 'error', role: 'alert' });
    const save = h('button', { class: 'btn primary', type: 'submit' }, t('儲存')) as HTMLButtonElement;
    const dlg = h('dialog', { class: 'dlg', 'aria-labelledby': id });
    const finish = (v: SchoolTerm[] | null) => {
      dlg.close();
      dlg.remove();
      resolve(v);
    };
    const form = h(
      'form',
      { class: 'form' },
      h('h2', { id, class: 'section' }, term === null ? t('新增學期') : t('編輯學期')),
      h('label', { class: 'f' }, t('代碼'), code),
      h('label', { class: 'f' }, t('名稱'), name),
      h('label', { class: 'f' }, t('開始日'), first),
      h('label', { class: 'f' }, t('結束日'), last),
      error,
      h('div', { class: 'row end' }, h('button', { class: 'btn', type: 'button', onclick: () => finish(null) }, t('取消')), save),
    );
    form.addEventListener('submit', async (e) => {
      e.preventDefault();
      error.textContent = '';
      save.disabled = true;
      const body = { code: code.value.trim(), name: name.value.trim(), first_day: first.value, last_day: last.value };
      try {
        const path = `/admin/schools/${school}/terms`;
        const saved = await api<{ results: SchoolTerm[] }>(
          term === null ? 'POST' : 'PUT',
          term === null ? path : `${path}/${encodeURIComponent(term.code)}`,
          body,
        );
        toast(t('已儲存'));
        finish(saved.results);
      } catch (err) {
        error.textContent = errText(err);
        save.disabled = false;
      }
    });
    dlg.append(form);
    dlg.addEventListener('cancel', () => finish(null));
    document.body.append(dlg);
    dlg.showModal();
  });
}
