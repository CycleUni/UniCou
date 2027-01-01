/**
 * The runs of a school's imports as the console shows them (SDD §22.117): the list, and one run's page with its numbers, its changed
 * courses and their people, apply and cancel, progress while it works, and its problems as a CSV.
 */
import { toCsv } from '../../../api/src/lib/csv';
import { api, ApiError, BASE } from './api';
import { messageFor } from './errors';
import { type Msg, t } from './i18n';
import { poll } from './poll';
import { $, badge, clear, confirmDialog, errText, fmtTime, guarded, h, toast } from './ui';
import { withSchool } from './access';

export type RunStatus = 'collecting' | 'checking' | 'ready' | 'held' | 'applying' | 'done' | 'cancelled' | 'failed';

export interface Run {
  id: string;
  term: string;
  file_name: string | null;
  status: RunStatus;
  held: string[];
  counts: Record<string, number> | null;
  error: string | null;
  created_at: number;
}

export interface Course {
  code: string;
  title: string;
  state: 'new' | 'changed' | 'unchanged' | 'refused' | 'missing';
  added: number;
  removed: number;
  imported: number;
  row_errors: number;
  errors: string[];
  over_share: boolean;
  result: 'done' | 'failed' | null;
  result_added: number | null;
  result_removed: number | null;
  result_errors: number | null;
}

export interface RunDetail extends Run {
  progress: { done: number; total: number };
  courses: Course[];
  next_cursor: number | null;
}

interface Person {
  action: 'add' | 'remove' | 'error';
  role: string | null;
  email: string | null;
  name: string | null;
  student_no: string | null;
  error: string | null;
}

/** An upload or API sync from before the runs (`GET …/roster-syncs`). */
export interface OldSync {
  source: 'upload' | 'api';
  term: string;
  status: 'done' | 'failed';
  summary: { courses?: number; added?: number; removed?: number; errors?: number; error?: string };
  created_at: number;
}

const STATUS: Record<RunStatus, [Msg, 'normal' | 'brick' | 'success' | 'danger' | 'muted']> = {
  collecting: ['上傳中', 'normal'],
  checking: ['檢查中', 'normal'],
  ready: ['待套用', 'brick'],
  held: ['已暫停', 'brick'],
  applying: ['套用中', 'normal'],
  done: ['已完成', 'success'],
  cancelled: ['已取消', 'muted'],
  failed: ['失敗', 'danger'],
};

export const statusBadge = (status: RunStatus) => badge(t(STATUS[status][0]), STATUS[status][1]);

export const detailHref = (school: string, id: string) =>
  withSchool(`${BASE}/settings/school-integration/detail/?id=${encodeURIComponent(id)}`, school);

const summary = (courses: number, added: number, removed: number, errors: number) =>
  t('{courses} 門課，加入 {added}、移出 {removed}，{errors} 個問題', { courses, added, removed, errors });

/** What went wrong in a run that was applied: a course that could not be made, or that the file lost, is one too. */
const problemsAfter = (c: Record<string, number>) => (c.applied_errors ?? 0) + (c.refused ?? 0) + (c.missing ?? 0);

/** A cell that names itself where a narrow screen shows the row as a card (global.css). */
const cell = (label: Msg, ...content: (Node | string)[]) => h('td', { 'data-label': t(label) }, ...content);

/** The runs, and what was synced before them, newest first. */
export function runRows(school: string, runs: readonly Run[], old: readonly OldSync[]): HTMLTableRowElement[] {
  const row = (at: number, source: Node | string, term: string, result: (Node | string)[]) => ({
    at,
    el: h('tr', {}, cell('時間', fmtTime(at)), cell('來源', source), cell('學期', term), cell('結果', ...result)),
  });
  const of = (r: Run) => {
    const c = r.counts ?? {};
    const result: (Node | string)[] = [statusBadge(r.status)];
    if (r.status === 'done') result.push(summary(c.applied_courses ?? 0, c.applied_added ?? 0, c.applied_removed ?? 0, problemsAfter(c)));
    if (r.status === 'failed') result.push(messageFor(r.error ?? 'common.errInternal'));
    return row(r.created_at, h('a', { href: detailHref(school, r.id) }, r.file_name ?? t('校務 API')), r.term, result);
  };
  const before = (s: OldSync) =>
    row(s.created_at, s.source === 'api' ? t('校務 API') : t('上傳'), s.term, [
      s.status === 'failed'
        ? badge(messageFor(s.summary.error ?? 'common.errInternal'), 'danger')
        : summary(s.summary.courses ?? 0, s.summary.added ?? 0, s.summary.removed ?? 0, s.summary.errors ?? 0),
    ]);
  return [...runs.map(of), ...old.map(before)].sort((a, b) => b.at - a.at).map((r) => r.el);
}

/** A course's problem as a sentence; `common.errValidation` is, for a course, more students than one may have. */
export function courseProblem(code: string): string {
  if (code === 'missing') return t('本學期有這門課，但檔案中沒有。');
  if (code === 'over_share') return t('移出比例過高');
  if (code === 'common.errValidation') return t('這門課的學生人數超過上限。');
  return messageFor(code);
}

const ROLE: Record<string, Msg> = { teacher: '教師', ta: '助教', student: '學生' };
const ACTION: Record<Person['action'], Msg> = { add: '加入', remove: '移出', error: '問題' };
const STATE: Record<Course['state'], [Msg, 'normal' | 'brick' | 'success' | 'danger' | 'muted']> = {
  new: ['新課程', 'success'],
  changed: ['有異動', 'normal'],
  unchanged: ['無異動', 'muted'],
  refused: ['無法建立', 'danger'],
  missing: ['檔案中沒有', 'brick'],
};

export function heldReason(reason: string, counts: Record<string, number>): string {
  if (reason === 'empty') return t('檔案沒有任何資料列。');
  if (reason === 'missing_courses') return t('本學期有 {n} 門課不在檔案中。', { n: counts.missing ?? 0 });
  if (reason === 'course_share') return t('有課程將移出超過 20% 的匯入學生。');
  if (reason === 'school_share') return t('全校將移出超過 10% 的匯入學生。');
  return reason;
}

/** New courses, joining, leaving, problems: what will happen, and once it is done, what did. */
export function numbers(run: Run): [Msg, number][] {
  const c = run.counts ?? {};
  const done = run.status === 'done';
  return [
    ['新課程', c.new ?? 0],
    ['加入', (done ? c.applied_added : c.added) ?? 0],
    ['移出', (done ? c.applied_removed : c.removed) ?? 0],
    ['問題', done ? problemsAfter(c) : (c.errors ?? 0) + (c.missing ?? 0)],
  ];
}

/** Every problem of the run, read page by page, as a CSV a spreadsheet takes no formula from. */
export async function problemsCsv(path: string): Promise<string> {
  const out: string[][] = [[t('課號'), t('身分'), 'Email', t('姓名'), t('學號'), t('問題')]];
  for (const part of ['courses', 'people'] as const) {
    let cursor: number | null = null;
    do {
      const page: { problems: (Omit<Person, 'action' | 'error'> & { course_code: string; errors: string[] })[]; next_cursor: number | null } =
        await api('GET', `${path}/problems?part=${part}${cursor === null ? '' : `&cursor=${cursor}`}`);
      for (const p of page.problems)
        out.push([
          p.course_code,
          p.role === null ? '' : ROLE[p.role] === undefined ? p.role : t(ROLE[p.role]!),
          p.email ?? '',
          p.name ?? '',
          p.student_no ?? '',
          p.errors.map((e) => (part === 'courses' ? courseProblem(e) : messageFor(e))).join(' '),
        ]);
      cursor = page.next_cursor;
    } while (cursor !== null);
  }
  return toCsv(out);
}

export function download(name: string, text: string): void {
  const url = URL.createObjectURL(new Blob([text], { type: 'text/csv' }));
  const a = h('a', { href: url, download: name });
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 10_000);
}

/** A button that appends the next page to [into] and goes when there is none. */
function more(load: (cursor: number) => Promise<number | null>, next: number | null): HTMLButtonElement | null {
  if (next === null) return null;
  let cursor = next;
  const button = h('button', { class: 'btn more', type: 'button' }, t('載入更多'));
  button.addEventListener('click', () =>
    guarded(button, async () => {
      const after = await load(cursor);
      if (after === null) button.remove();
      else cursor = after;
    }),
  );
  return button;
}

function peopleTable(path: string, code: string): HTMLElement {
  const box = h('div', {});
  const rows = h('tbody', {});
  const heads = (['動作', '身分', 'Email', '姓名', '學號', '問題'] as const).map((k) =>
    h('th', { scope: 'col' }, k === 'Email' ? k : t(k)),
  );
  const load = async (cursor: number | null) => {
    const page = await api<{ people: Person[]; next_cursor: number | null }>(
      'GET',
      `${path}/courses/${encodeURIComponent(code)}${cursor === null ? '' : `?cursor=${cursor}`}`,
    );
    for (const p of page.people) {
      const td = (label: string, value: string) => h('td', { 'data-label': label }, value);
      rows.append(
        h(
          'tr',
          {},
          td(t('動作'), t(ACTION[p.action])),
          td(t('身分'), p.role === null || ROLE[p.role] === undefined ? '' : t(ROLE[p.role]!)),
          td('Email', p.email ?? ''),
          td(t('姓名'), p.name ?? ''),
          td(t('學號'), p.student_no ?? ''),
          td(t('問題'), p.error === null ? '' : messageFor(p.error)),
        ),
      );
    }
    return page;
  };
  const start = async () => {
    clear(box);
    clear(rows);
    try {
      const first = await load(null);
      if (first.people.length === 0) return;
      box.append(
        h(
          'div',
          { class: 'table-wrap' },
          h('table', {}, h('caption', { class: 'sr-only' }, t('{code} 的人員異動', { code })), h('thead', {}, h('tr', {}, ...heads)), rows),
        ),
      );
      const button = more(async (c) => (await load(c)).next_cursor, first.next_cursor);
      if (button) box.append(button);
    } catch (e) {
      const retry = h('button', { class: 'btn small', type: 'button', onclick: () => void start() }, t('重試'));
      box.append(h('div', { class: 'alert bad row', role: 'alert' }, errText(e), retry));
    }
  };
  void start();
  return box;
}

/** One course, opening to its people on the first look; one the file lost is only named. */
export function courseItem(path: string, c: Course): HTMLElement {
  const done = c.result !== null;
  const line = [
    h('strong', {}, c.code),
    ' ',
    c.title,
    ' ',
    badge(t(STATE[c.state][0]), STATE[c.state][1]),
    c.over_share ? badge(t('移出比例過高'), 'brick') : null,
    c.result === 'failed' ? badge(t('失敗'), 'danger') : null,
    c.state === 'missing'
      ? null
      : h(
          'span',
          { class: 'muted' },
          t('加入 {added}、移出 {removed}', {
            added: (done ? c.result_added : c.added) ?? 0,
            removed: (done ? c.result_removed : c.removed) ?? 0,
          }),
        ),
    (done ? (c.result_errors ?? 0) : c.row_errors) > 0
      ? badge(t('{n} 個問題', { n: (done ? c.result_errors : c.row_errors) ?? 0 }), 'danger')
      : null,
  ];
  // Nothing of it is touched, so there is nobody to open it for.
  if (c.state === 'missing') return h('div', { class: 'card course-item' }, ...line);
  const item = h('details', { class: 'card course-item' }, h('summary', {}, ...line));
  if (c.errors.length > 0) item.append(h('ul', {}, ...c.errors.map((e) => h('li', {}, courseProblem(e)))));
  let opened = false;
  item.addEventListener('toggle', () => {
    if (!item.open || opened) return;
    opened = true;
    item.append(peopleTable(path, c.code));
  });
  return item;
}

const WORKING: readonly RunStatus[] = ['collecting', 'checking', 'applying'];
const CANCELLABLE: readonly RunStatus[] = ['collecting', 'checking', 'ready', 'held'];

/** The run's page inside [root] (detail.astro). Returns how to stop its polling. */
export function runPage(root: HTMLElement, school: string, runId: string): { load: () => Promise<void>; stop: () => void } {
  const path = `/admin/schools/${school}/imports/${encodeURIComponent(runId)}`;
  let run: RunDetail | null = null;
  let polling: { stop: () => void } | null = null;
  /** The status the courses were listed for: they are read again only when it changes, so what is open stays open. */
  let listed: RunStatus | null = null;

  const head = h('div', {});
  const list = h('div', { class: 'course-list' });
  const failed = h(
    'div',
    { class: 'alert bad row', role: 'alert', hidden: true },
    h('span', {}),
    h('button', { class: 'btn small', type: 'button', onclick: () => void load() }, t('重試')),
  );
  const loading = h('p', { class: 'muted' }, t('載入中…'));
  clear(root);
  root.append(loading, failed, head, list);

  const act = (button: HTMLButtonElement, action: () => Promise<Run>) =>
    guarded(button, async () => {
      try {
        await action();
      } finally {
        // Somebody else may have applied or cancelled it meanwhile: what is true now is shown.
        await load();
      }
    });

  function actions(r: RunDetail): HTMLElement[] {
    const out: HTMLElement[] = [];
    const counts = r.counts ?? {};
    let accept: HTMLInputElement | null = null;
    if (r.status === 'held') {
      accept = h('input', { type: 'checkbox' }) as HTMLInputElement;
      out.push(
        h(
          'div',
          { class: 'alert', role: 'alert' },
          h('ul', {}, ...r.held.map((reason) => h('li', {}, heldReason(reason, counts)))),
          h('label', { class: 'row' }, accept, ' ', t('我已確認以上原因，仍要套用')),
        ),
      );
    }
    const row = h('div', { class: 'row end mb-8' });
    if (CANCELLABLE.includes(r.status)) {
      const cancel = h('button', { class: 'btn danger apart-start', type: 'button' }, t('取消匯入'));
      cancel.addEventListener('click', async () => {
        if (!(await confirmDialog(t('取消後需重新上傳檔案。確定要取消這次匯入嗎？'), t('取消匯入')))) return;
        await act(cancel, () => api<Run>('POST', `${path}/cancel`));
      });
      row.append(cancel);
    }
    if (counts.errors || counts.missing || counts.refused || counts.applied_errors) {
      const csv = h('button', { class: 'btn', type: 'button' }, t('匯出問題 CSV'));
      csv.addEventListener('click', () => guarded(csv, async () => download(`import-problems-${r.term}.csv`, await problemsCsv(path))));
      row.append(csv);
    }
    if (r.status === 'ready' || r.status === 'held') {
      const apply = h('button', { class: 'btn primary', type: 'button' }, t('套用')) as HTMLButtonElement;
      apply.disabled = accept !== null;
      accept?.addEventListener('change', () => (apply.disabled = !accept.checked));
      apply.addEventListener('click', async () => {
        const removed = counts.removed ?? 0;
        const text = t('加入 {added}、移出 {removed}', { added: counts.added ?? 0, removed });
        const ok = await confirmDialog(removed > 0 ? `${text}\n${t('被移出的學生會失去課程存取權，原有紀錄會保留。')}` : text, t('套用'));
        if (ok) await act(apply, () => api<Run>('POST', `${path}/apply`, { accept_held: accept?.checked === true }));
      });
      row.append(apply);
    }
    if (row.children.length > 0) out.push(row);
    return out;
  }

  function show(r: RunDetail): void {
    const parts: HTMLElement[] = [
      h('p', {}, statusBadge(r.status), ' ', [r.file_name ?? t('校務 API'), r.term, fmtTime(r.created_at)].join(' · ')),
    ];
    if (r.status === 'failed') parts.push(h('div', { class: 'alert bad', role: 'alert' }, messageFor(r.error ?? 'common.errInternal')));
    if (r.status === 'collecting') parts.push(h('p', {}, t('檔案尚未完整上傳。')));
    if (r.status === 'checking' || r.status === 'applying') {
      const { done, total } = r.progress;
      const label = r.status === 'checking' ? t('檢查中') : t('已處理 {done}／{total} 門課', { done, total });
      const bar = h('progress', { class: 'work', 'aria-label': label });
      if (r.status === 'applying' && total > 0) {
        bar.setAttribute('max', String(total));
        bar.setAttribute('value', String(done));
      }
      parts.push(h('div', { class: 'mb-8' }, bar, h('p', { role: 'status' }, label), h('p', { class: 'muted' }, t('可以關閉此頁面。'))));
    }
    if (r.counts !== null)
      parts.push(
        h(
          'div',
          { class: 'grid' },
          ...numbers(r).map(([label, n]) => h('div', { class: 'card stat' }, h('div', { class: 'n' }, String(n)), h('div', { class: 'l' }, t(label)))),
        ),
      );
    parts.push(...actions(r));
    // A choice made while nothing changes (the box of a held run) is not wiped by a read that finds the same.
    const mark = JSON.stringify([r.status, r.counts, r.progress, r.error, r.held]);
    if (head.dataset.mark !== mark) {
      head.dataset.mark = mark;
      head.replaceChildren(...parts);
    }
    if (listed === r.status || r.status === 'collecting' || r.status === 'checking') return;
    listed = r.status;
    const items = h('div', {}, ...r.courses.map((c) => courseItem(path, c)));
    const button = more(async (cursor) => {
      const page = await api<RunDetail>('GET', `${path}?cursor=${cursor}`);
      items.append(...page.courses.map((c) => courseItem(path, c)));
      return page.next_cursor;
    }, r.next_cursor);
    list.replaceChildren(items, ...(button ? [button] : []));
  }

  async function read(): Promise<string | null> {
    const fresh = await api<RunDetail>('GET', path);
    run = fresh;
    loading.hidden = true;
    failed.hidden = true;
    show(fresh);
    return WORKING.includes(fresh.status) ? JSON.stringify([fresh.status, fresh.progress]) : null;
  }

  async function load(): Promise<void> {
    polling?.stop();
    failed.hidden = true;
    try {
      if ((await read()) !== null) polling = poll(read);
    } catch (e) {
      loading.hidden = true;
      $('span', failed).textContent = errText(e);
      failed.hidden = false;
      if (run === null && e instanceof ApiError && e.status === 404) $('button', failed).remove();
      else toast(errText(e), 'error');
    }
  }

  return { load, stop: () => polling?.stop() };
}
