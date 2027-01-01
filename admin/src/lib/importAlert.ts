/** The overview's line about a school import that waits for a person (held) or gave up (failed), with its link (SDD §22.117). */
import { t } from './i18n';
import { detailHref } from './importRuns';
import { h } from './ui';

export function importAlert(school: string, run: { id: string; status: 'held' | 'failed' }): HTMLElement {
  return h(
    'div',
    { class: run.status === 'failed' ? 'alert bad' : 'alert', role: 'alert' },
    run.status === 'failed' ? t('校務資料匯入失敗。') : t('校務資料匯入已暫停，等待確認。'),
    ' ',
    h('a', { href: detailHref(school, run.id) }, t('查看')),
  );
}
