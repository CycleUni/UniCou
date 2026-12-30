/**
 * Reports of content and people (SDD §22.63). Everything shown here was written by users, about other users: it only ever becomes text
 * nodes (h()), and class `user-text` keeps its line breaks and stops direction marks in it from reordering the text around it.
 */
import { BASE, type AdminReport, type AdminReportDetail, type ReportedItem, type ReportKind, type ReportReason } from './api';
import { t, type Msg } from './i18n';
import { badge, fmtTime, h } from './ui';

export const KIND: Record<ReportKind, Msg> = { reply: '討論留言', question: '提問牆提問', user: '個人', question_set: '分享的題目集' };
export const REASON: Record<ReportReason, Msg> = { spam: '垃圾訊息或廣告', harassment: '騷擾或霸凌', inappropriate: '不當內容', other: '其他' };

const userText = (text: string, extra = '') => h('div', { class: `user-text ${extra}`.trim() }, text);
const inline = (text: string) => h('bdi', {}, text);

export const statusBadge = (r: Pick<AdminReport, 'status'>): HTMLElement =>
  r.status === 'open' ? badge(t('未處理'), 'brick') : badge(t('已處理#檢舉'), 'success');

const handledBy = (r: AdminReport): string => t('{name}・{time}', { name: r.resolved_by?.display_name ?? '—', time: fmtTime(r.resolved_at) });

const courseLink = (c: NonNullable<AdminReport['course']>): HTMLElement =>
  h('a', { href: `${BASE}/courses/detail/?id=${encodeURIComponent(c.id)}` }, inline(c.title ?? c.id));

/** The list's cell: what was reported and whose it is. */
function summary(r: AdminReport): HTMLElement {
  const gone = () => h('div', { class: 'muted' }, t('內容已不存在'));
  const whose = (name: string | null) => (name ? h('div', { class: 'sub' }, inline(name)) : null);
  switch (r.kind) {
    case 'reply':
      return r.target === null
        ? gone()
        : h('div', {}, r.target.removed ? badge(t('已刪除'), 'muted') : null, userText(r.target.body, 'excerpt'), whose(r.target.author.display_name));
    case 'question':
      return h('div', { class: 'muted' }, t('匿名提問（內容不在後台顯示）'));
    case 'user':
      return r.target === null ? gone() : h('div', {}, inline(r.target.display_name), r.target.username ? h('div', { class: 'sub' }, inline(`@${r.target.username}`)) : null);
    case 'question_set':
      return h(
        'div',
        {},
        r.target.removed ? h('span', { class: 'muted' }, t('題目集已刪除')) : userText(r.target.title || t('無標題'), 'excerpt'),
        r.target.shared ? badge(t('分享中'), 'brick') : null,
        whose(r.target.owner.display_name),
      );
  }
}

/** A row of the list. Who reported is not in it: that takes opening the report, which is audited. */
export function reportRow(r: AdminReport): HTMLTableRowElement {
  return h(
    'tr',
    {},
    h('td', {}, t(KIND[r.kind])),
    h('td', {}, summary(r)),
    h('td', {}, h('div', {}, t(REASON[r.reason]), r.note ? userText(r.note, 'sub excerpt') : null)),
    h('td', {}, r.course ? courseLink(r.course) : '—'),
    h('td', {}, fmtTime(r.created_at)),
    h('td', {}, h('div', {}, statusBadge(r), r.status === 'resolved' ? h('div', { class: 'sub' }, inline(handledBy(r))) : null)),
    h('td', { class: 'actions' }, h('a', { class: 'btn small', href: `${BASE}/reports/detail/?id=${encodeURIComponent(r.id)}` }, t('查看'))),
  );
}

/** One question of a reported set as it is now, answers included: they can be what was reported. */
function item(it: ReportedItem): HTMLElement {
  return h(
    'li',
    {},
    userText(it.prompt),
    it.chapter !== null || it.tags.length > 0 ? h('div', { class: 'sub' }, inline([it.chapter, ...it.tags].filter((v) => v !== null).join('、'))) : null,
    it.options.length > 0
      ? h(
          'ul',
          {},
          ...it.options.map((o) =>
            h(
              'li',
              {},
              inline(o.label),
              o.is_correct ? h('span', {}, ' ', badge(t('正確答案'), 'success')) : null,
              o.misconception ? h('div', { class: 'sub' }, inline(t('迷思概念：{text}', { text: o.misconception }))) : null,
            ),
          ),
        )
      : null,
    it.correct_text ? h('div', { class: 'sub' }, t('參考答案'), userText(it.correct_text)) : null,
  );
}

/** What was reported, in full. */
function content(r: AdminReportDetail): (HTMLElement | null)[] {
  const box = (text: string) => userText(text, 'quoted');
  switch (r.kind) {
    case 'reply':
      return r.target === null
        ? [h('p', { class: 'muted' }, t('內容已不存在'))]
        : [r.target.removed ? h('p', {}, badge(t('此留言已刪除'), 'muted')) : null, box(r.target.body)];
    case 'question':
      return [h('p', { class: 'muted' }, t('提問牆為匿名，此處不顯示提問內容與提問者。課程的教師與助教可在 App 的提問牆查看並隱藏提問。'))];
    case 'user':
      return [];
    case 'question_set':
      return [
        r.snapshot === null ? null : h('h3', { class: 'm-title' }, t('檢舉當時的內容')),
        r.snapshot === null ? null : h('p', { class: 'muted m-lead' }, t('內容過長時只保留前面的部分。')),
        r.snapshot === null ? null : box(r.snapshot),
        r.items === null
          ? h('p', { class: 'muted' }, t('題目集已刪除'))
          : h('details', { class: 'mt-16' }, h('summary', {}, t('目前的題目（{n} 題）', { n: r.items.length })), h('ol', { class: 'reported-items' }, ...r.items.map(item))),
      ];
  }
}

/** The whole report except its buttons. */
export function reportDetail(r: AdminReportDetail): HTMLElement {
  const info = h('dl', { class: 'kv' });
  const row = (k: string, ...v: (Node | string | null)[]) => info.append(h('dt', {}, k), h('dd', {}, ...v));
  row(t('狀態'), statusBadge(r));
  if (r.status === 'resolved') row(t('處理時間'), inline(handledBy(r)));
  row(t('理由'), t(REASON[r.reason]));
  if (r.note) row(t('補充說明'), userText(r.note));
  row(t('檢舉時間'), fmtTime(r.created_at));
  row(t('檢舉人'), inline(r.reporter.display_name ?? '—'));
  if (r.kind !== 'question') {
    const p = r.person;
    row(
      t(r.kind === 'user' ? '被檢舉的人' : '內容所屬帳號'),
      ...(p === null
        ? [h('span', { class: 'muted' }, t('帳號已不存在'))]
        : [
            inline(p.display_name),
            p.username ? h('span', { class: 'muted' }, ' ', inline(`@${p.username}`)) : null,
            ' ',
            p.suspended ? badge(t('已停權或停用'), 'danger') : null,
            // The account may be of any school.
            h('a', { href: `${BASE}/users/?id=${encodeURIComponent(p.id)}`, 'data-all': true }, t('查看帳號')),
          ]),
    );
  }
  if (r.course) row(t('課程'), courseLink(r.course));
  if (r.topic_title !== null) row(t('討論主題'), inline(r.topic_title));
  if (r.kind === 'question_set' && !r.target.removed) {
    row(t('分享的題目集'), inline(r.target.title || t('無標題')));
    row(t('分享連結'), r.target.shared ? badge(t('開啟中'), 'brick') : badge(t('已關閉#連結'), 'muted'));
  }
  const shown = content(r);
  return h(
    'div',
    {},
    h('h2', { class: 'section' }, t(KIND[r.kind])),
    info,
    shown.length > 0 ? h('section', { class: 'mt-16' }, h('h2', { class: 'section' }, t('被檢舉的內容')), ...shown) : null,
  );
}

/** Whether turning the share link off would change anything. */
export const canStopShare = (r: AdminReportDetail): boolean => r.kind === 'question_set' && r.target.shared && !r.target.removed;
