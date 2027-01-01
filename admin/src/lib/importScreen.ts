/**
 * The one screen of a file import (SDD §22.117): the file, the term, and the matched columns beside the first three rows; then the upload,
 * with its progress, after which the run has its own page.
 */
import { api, ApiError } from './api';
import { messageFor } from './errors';
import { type Msg, t } from './i18n';
import { type BadRow, type Columns, type Field, FIELDS, matchColumns, missingFields, prepareRows, REQUIRED } from './importColumns';
import type { Table } from './importFile';
import { type FileProblem, ImportFileError } from './importFileError';
import { readFile } from './importReader';
import { detailHref } from './importRuns';
import { retried, rowUpload, type Waits } from './importUpload';
import { clear, errText, h } from './ui';

const FIELD: Record<Field, Msg> = {
  course_code: '課號',
  course_title: '課名',
  role: '身分',
  email: 'Email',
  name: '姓名',
  student_no: '學號',
};

const PROBLEM: Record<FileProblem, Msg> = {
  too_big: '檔案超過 30 MB。',
  old_excel: '無法讀取舊版 Excel（.xls）或有密碼的檔案，請另存為 .xlsx 或 CSV。',
  bad_file: '無法讀取此檔案，請另存為 .xlsx 或 CSV。',
  encoding: '無法判斷文字編碼，請另存為 UTF-8 的 CSV。',
  macros: '不接受含巨集的檔案，請另存為 .xlsx 或 CSV。',
  external: '不接受含外部連結的檔案，請另存為 CSV。',
  unpacked: '檔案解開後過大。',
  too_many_rows: '資料超過 100,000 列，請分次匯入。',
  browser: '此瀏覽器無法讀取 .xlsx，請改用 CSV。',
};

export function badRow(row: BadRow): string {
  const field = t(FIELD[row.field as Field] ?? '欄位對應');
  const what =
    row.code === 'required'
      ? t('缺少{field}', { field })
      : row.code === 'invalid_email'
        ? t('Email 格式不正確')
        : row.code === 'unknown_value' || row.code === 'invalid_role'
          ? t('身分必須是教師、助教或學生')
          : row.code === 'too_long'
            ? t('{field}過長', { field })
            : t('{field}含有無法使用的字元', { field });
  return t('第 {line} 列：{problem}', { line: row.line, problem: what });
}

const BAD_SHOWN = 20;
const TERM = /^[\w-]{1,20}$/;

export const TEMPLATE =
  '\uFEFF課號,課名,身分,Email,姓名,學號\r\nCS101,程式設計,教師,teacher@example.edu.tw,王老師,\r\nCS101,程式設計,學生,s1@example.edu.tw,林同學,B11001\r\n';

export interface Term {
  code: string;
  name: string;
  current: boolean;
}

export interface ScreenOptions {
  school: string;
  terms: readonly Term[];
  /** Leaves the screen without importing. */
  close: () => void;
  /** Where to go once the run is being checked. */
  go?: (url: string) => void;
  waits?: Waits;
}

export function importScreen(root: HTMLElement, o: ScreenOptions) {
  const file = h('input', { type: 'file', id: 'import-file', accept: '.csv,.xlsx,text/csv' }) as HTMLInputElement;
  const sheet = h('select', {}) as HTMLSelectElement;
  const sheetBox = h('label', { class: 'f', hidden: true }, t('工作表'), sheet);
  const term = h('input', { maxlength: 20, list: 'import-terms', required: true, placeholder: '1151' }) as HTMLInputElement;
  term.value = o.terms.find((x) => x.current)?.code ?? '';
  const options = h('datalist', { id: 'import-terms' }, ...o.terms.map((x) => h('option', { value: x.code }, x.name)));
  const columnsBox = h('div', {});
  const notes = h('div', { 'aria-live': 'polite' });
  const bar = h('progress', { class: 'work', hidden: true, 'aria-label': t('上傳中') });
  const status = h('p', { role: 'status' });
  const submit = h('button', { class: 'btn primary', type: 'submit' }, t('匯入')) as HTMLButtonElement;
  const cancel = h('button', { class: 'btn', type: 'button', onclick: () => o.close() }, t('取消')) as HTMLButtonElement;
  const template = h('button', { class: 'btn apart-start', type: 'button' }, t('下載範本')) as HTMLButtonElement;
  template.addEventListener('click', () => {
    const url = URL.createObjectURL(new Blob([TEMPLATE], { type: 'text/csv' }));
    h('a', { href: url, download: 'unicou-enrolments.csv' }).click();
    URL.revokeObjectURL(url);
  });
  const form = h(
    'form',
    { class: 'card import-form', novalidate: true },
    h('div', { class: 'row' }, h('label', { class: 'f grow' }, t('選課檔'), file), sheetBox, h('label', { class: 'f' }, t('學期代碼'), term), options),
    columnsBox,
    notes,
    bar,
    status,
    h('div', { class: 'row end' }, template, cancel, submit),
  );
  clear(root);
  root.append(form);

  let table: Table | null = null;
  let columns: Columns | null = null;
  let prepared: ReturnType<typeof prepareRows> | null = null;
  let reading = 0;
  let busy = false;
  /** The run being filled, kept so that "continue" goes on with it. */
  let upload: { run: string; send: () => Promise<void> } | null = null;

  const warn = (e: BeforeUnloadEvent) => e.preventDefault();

  function ready(): void {
    const missing = columns === null ? [] : missingFields(columns);
    submit.disabled = busy || prepared === null || missing.length > 0 || prepared.rows.length === 0 || !TERM.test(term.value.trim());
    clear(notes);
    if (table === null || columns === null) return;
    if (missing.length > 0) {
      notes.append(h('p', { class: 'alert bad' }, t('缺少欄位：{fields}', { fields: missing.map((f) => t(FIELD[f])).join('、') })));
      return;
    }
    if (prepared === null) return;
    notes.append(h('p', {}, table.rows.length === 0 ? t('檔案沒有任何資料列。') : t('共 {rows} 列', { rows: table.rows.length })));
    if (prepared.bad.length > 0) {
      const more = prepared.bad.length - BAD_SHOWN;
      notes.append(
        h(
          'div',
          { class: 'alert' },
          h('p', {}, t('{n} 列無法送出；這些列上的學生會視為不在名單上。', { n: prepared.bad.length })),
          h(
            'ul',
            {},
            ...prepared.bad.slice(0, BAD_SHOWN).map((r) => h('li', {}, badRow(r))),
            more > 0 ? h('li', {}, t('另有 {n} 列', { n: more })) : null,
          ),
        ),
      );
    }
  }

  function match(): void {
    clear(columnsBox);
    prepared = null;
    if (table === null || columns === null) return ready();
    const sample = table.rows.slice(0, 3);
    const body = h('tbody', {});
    for (const field of FIELDS) {
      const name = t(FIELD[field]);
      const select = h('select', { 'aria-label': t('{field}的欄位', { field: name }) }, h('option', { value: '' }, t('不使用'))) as HTMLSelectElement;
      for (const header of table.headers) select.append(h('option', { value: header }, header));
      select.value = columns[field];
      const at = () => table!.headers.indexOf(select.value);
      const cells = sample.map((row, i) => h('td', { 'data-label': t('第 {n} 列', { n: i + 1 }) }, row[at()] ?? ''));
      select.addEventListener('change', () => {
        columns![field] = select.value;
        cells.forEach((td, i) => (td.textContent = sample[i]![at()] ?? ''));
        prepare();
      });
      body.append(
        h('tr', {}, h('th', { scope: 'row' }, REQUIRED.includes(field) ? t('{field}（必填）', { field: name }) : name), h('td', { 'data-label': t('檔案中的欄') }, select), ...cells),
      );
    }
    const heads = [t('欄位'), t('檔案中的欄'), ...sample.map((_, i) => t('第 {n} 列', { n: i + 1 }))];
    columnsBox.append(
      h(
        'div',
        { class: 'table-wrap' },
        h(
          'table',
          { class: 'columns' },
          h('caption', { class: 'sr-only' }, t('欄位對應')),
          h('thead', {}, h('tr', {}, ...heads.map((x) => h('th', { scope: 'col' }, x)))),
          body,
        ),
      ),
    );
    prepare();
  }

  function prepare(): void {
    prepared = table === null || columns === null || missingFields(columns).length > 0 ? null : prepareRows(table, columns);
    ready();
  }

  async function read(index: number): Promise<void> {
    const chosen = file.files?.[0];
    const mine = ++reading;
    table = columns = prepared = null;
    upload = null;
    submit.textContent = t('匯入');
    status.textContent = '';
    match();
    if (chosen === undefined) return;
    status.textContent = t('讀取中…');
    try {
      const next = await readFile(chosen, index);
      // Another file or sheet was chosen meanwhile.
      if (mine !== reading) return;
      table = next;
      columns = matchColumns(next.headers);
      clear(sheet);
      next.sheets.forEach((name, i) => sheet.append(h('option', { value: String(i) }, name)));
      sheet.value = String(next.sheet);
      sheetBox.hidden = next.sheets.length < 2;
      status.textContent = '';
      match();
    } catch (e) {
      if (mine !== reading) return;
      sheetBox.hidden = true;
      status.textContent = e instanceof ImportFileError ? t(PROBLEM[e.problem]) : errText(e);
    }
  }

  file.addEventListener('change', () => void read(0));
  sheet.addEventListener('change', () => void read(Number(sheet.value)));
  term.addEventListener('input', ready);

  function lock(on: boolean): void {
    busy = on;
    for (const el of [file, sheet, term, cancel, ...columnsBox.querySelectorAll('select')]) el.disabled = on;
    if (on) addEventListener('beforeunload', warn);
    else removeEventListener('beforeunload', warn);
    ready();
  }

  async function send(): Promise<void> {
    const chosen = file.files?.[0];
    if (busy || prepared === null || chosen === undefined || table === null) return;
    const rows = prepared.rows;
    const path = `/admin/schools/${o.school}/imports`;
    lock(true);
    try {
      if (upload === null) {
        // Not sent again by itself: a lost answer would leave a run behind, which the next try names.
        const run = await api<{ id: string }>('POST', path, { term: term.value.trim(), file_name: chosen.name.slice(0, 200), rows: rows.length });
        bar.setAttribute('max', String(rows.length));
        const parts = rowUpload(`${path}/${run.id}`, rows, (done, total) => {
          bar.setAttribute('value', String(done));
          status.textContent = t('上傳中 {done}／{total} 列，關閉此頁面會中止上傳。', { done, total });
        }, o.waits);
        upload = { run: run.id, send: parts.send };
      }
      bar.hidden = false;
      const { run } = upload;
      await upload.send();
      await retried(() => api('POST', `${path}/${run}/check`), o.waits);
      lock(false);
      (o.go ?? ((url) => location.assign(url)))(detailHref(o.school, run));
    } catch (e) {
      lock(false);
      bar.hidden = true;
      if (e instanceof ApiError && e.code === 'admin.errImportRunExists' && typeof e.extra.run_id === 'string') {
        clear(status);
        status.append(messageFor(e.code), ' ', h('a', { href: detailHref(o.school, e.extra.run_id) }, t('查看')));
        return;
      }
      status.textContent = errText(e);
      // What arrived stays; the rest is sent on the next press. A run that takes no more rows is started over.
      if (e instanceof ApiError && e.code === 'admin.errImportState') upload = null;
      submit.textContent = upload === null ? t('匯入') : t('繼續上傳');
      // What the run already holds is this file: another choice would mix two.
      if (upload !== null) for (const el of [sheet, term, ...columnsBox.querySelectorAll('select')]) el.disabled = true;
    }
  }

  term.addEventListener('change', () => (upload = null));
  form.addEventListener('submit', (e) => {
    e.preventDefault();
    void send();
  });
  ready();
  return { read, send };
}
