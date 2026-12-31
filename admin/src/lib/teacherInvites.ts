/** A school's teacher invitation links (SDD §22.114): the dialog of the teacher review page. */
import { api, type TeacherInvite } from './api';
import { t } from './i18n';
import { clear, confirmDialog, fmtTime, guarded, h, toast } from './ui';

/** The App's page for a link. */
export const inviteUrl = (origin: string, token: string) => `${origin}/teacher-invite?key=${token}`;

export async function showTeacherInvites(schoolId: string): Promise<void> {
  const base = `/admin/schools/${schoolId}/teacher-invites`;
  const dlg = h('dialog', { class: 'dlg' });
  const close = () => {
    dlg.close();
    dlg.remove();
  };
  const made = h('div', {});
  const list = h('ul', { class: 'plain' });

  async function load(): Promise<void> {
    const { results } = await api<{ results: TeacherInvite[] }>('GET', base);
    clear(list);
    for (const i of results) {
      const state = i.active ? t('有效至 {time}', { time: fmtTime(i.expires_at) }) : i.ended_at !== null ? t('已結束') : t('已過期');
      const end = h('button', { class: 'btn small danger', type: 'button' }, t('結束')) as HTMLButtonElement;
      end.addEventListener('click', async () => {
        if (!(await confirmDialog(t('結束後，這個連結無法再使用。確定要結束嗎？'), t('結束')))) return;
        await guarded(end, async () => {
          await api('DELETE', `${base}/${i.id}`);
          await load();
        });
      });
      list.append(
        h(
          'li',
          { class: 'row' },
          h(
            'div',
            {},
            state,
            h(
              'div',
              { class: 'sub' },
              [i.created_by?.display_name, fmtTime(i.created_at), t('{n} 人使用', { n: i.used })].filter(Boolean).join('・'),
            ),
          ),
          i.active ? end : null,
        ),
      );
    }
  }

  const create = h('button', { class: 'btn primary', type: 'button' }, t('建立連結')) as HTMLButtonElement;
  create.addEventListener('click', () => {
    void guarded(create, async () => {
      const res = await api<{ token: string }>('POST', base);
      const url = inviteUrl(location.origin, res.token);
      const field = h('input', { type: 'text', readonly: true, value: url }) as HTMLInputElement;
      const copy = h('button', { class: 'btn', type: 'button' }, t('複製'));
      copy.addEventListener('click', () => {
        field.select();
        void navigator.clipboard.writeText(url).then(() => toast(t('已複製')));
      });
      clear(made);
      made.append(h('div', { class: 'row link' }, h('label', { class: 'f' }, t('只顯示這一次'), field), copy));
      await load();
    });
  });

  dlg.append(
    h('h3', { class: 'm-title' }, t('邀請連結')),
    made,
    list,
    h('div', { class: 'row end' }, h('button', { class: 'btn', type: 'button', onclick: close }, t('關閉')), create),
  );
  dlg.addEventListener('cancel', () => dlg.remove());
  document.body.append(dlg);
  dlg.showModal();
  await load();
}
