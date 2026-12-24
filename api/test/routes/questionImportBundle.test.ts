/**
 * Multi-file sheet bundle import (SDD §22.27): a zip of .xlsx / .csv files (e.g. Zuvio single-question downloads)
 * merged in zip order with renumbered rows, per-file error isolation, skip_invalid, idempotency, caps, and personal sets.
 */
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { strToU8, zipSync } from 'fflate';
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { POLICY } from '../../src/lib/policy';
import { XlsxWriter } from '../../src/lib/xlsx';
import { API, call, errCode, testEnv } from '../helpers/app';
import { bearer, createCourse, createUser } from '../helpers/fixtures';
import { d1 } from '../pg';

async function setup() {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher);
  return { cid, headers: await bearer(teacher) };
}

async function raw(path: string, body: Uint8Array | string, contentType: string, headers: Record<string, string>) {
  const ctx = createExecutionContext();
  const res = await app.request(
    `${API}/api/v1${path}`,
    { method: 'POST', headers: { ...headers, 'Content-Type': contentType }, body },
    testEnv(),
    ctx,
  );
  await waitOnExecutionContext(ctx);
  return res;
}

function xlsx(rows: unknown[][]): Uint8Array {
  const w = new XlsxWriter();
  w.addRows(rows);
  w.finish();
  const parts = w.drain();
  const out = new Uint8Array(parts.reduce((n, p) => n + p.byteLength, 0));
  let at = 0;
  for (const p of parts) {
    out.set(p, at);
    at += p.byteLength;
  }
  return out;
}

function zuvioChoice(prompt: string, folder = '未分類題目', type = '單選題'): Uint8Array {
  return xlsx([
    ['資料夾名稱', folder],
    ['問題題型', type],
    ['是否分組', '否'],
    ['是否匿名', '否'],
    ['問題敘述', prompt],
    ['正解', '無正解'],
    [],
    ['選項編號', '選項', '正解', '票數', '作答人名'],
    ['1', '甲', '無正解', '1'],
    ['2', '乙', '無正解', '2'],
  ]);
}

interface Preview {
  format: string;
  total: number;
  valid_count: number;
  error_count: number;
  new_folders: string[];
  rows: {
    row: number;
    source?: string;
    source_row?: number;
    type: string | null;
    prompt: string;
    folder: string | null;
    errors: { field: string; message: string; detail?: string }[];
    checks?: { code: string; detail?: string }[];
  }[];
}

describe('question import bundle (SDD §22.27)', () => {
  it('merges two Zuvio xlsx files with Chinese names, renumbering rows 1..2 with separate checks and folders', async () => {
    const { cid, headers } = await setup();
    const zip = zipSync({
      '第一題.xlsx': zuvioChoice('台灣最高的山？', '地理'),
      '第二題.xlsx': zuvioChoice('台灣最長的河？', '水文'),
    });
    const res = await raw(`/courses/${cid}/question-imports/preview`, zip, 'application/zip', headers);
    expect(res.status).toBe(200);
    const p = await res.json<Preview>();
    expect(p).toMatchObject({
      format: 'bundle',
      total: 2,
      valid_count: 2,
      error_count: 0,
      new_folders: ['地理', '水文'],
    });
    expect(p.rows.map((r) => [r.row, r.source, r.source_row, r.checks])).toEqual([
      [1, '第一題.xlsx', undefined, [{ code: 'noKey' }]],
      [2, '第二題.xlsx', undefined, [{ code: 'noKey' }]],
    ]);
  });

  it('detects duplicateInFile across two files in the bundle', async () => {
    const { cid, headers } = await setup();
    const zip = zipSync({
      'a.xlsx': zuvioChoice('重複的題目？', '第一章'),
      'b.xlsx': zuvioChoice('重複的題目？', '第一章'),
    });
    const p = await (await raw(`/courses/${cid}/question-imports/preview`, zip, 'application/zip', headers)).json<Preview>();
    expect(p.rows[1]?.checks).toContainEqual({ code: 'duplicateInFile', detail: '1' });
  });

  it('isolates file-level errors, excludes refused folders, and commits good rows only with skip_invalid=1', async () => {
    const { cid, headers } = await setup();
    const zip = zipSync({
      '01-good.xlsx': zuvioChoice('好題目？', '好章節'),
      '02-corrupt.xlsx': new Uint8Array([0x50, 0x4b, 0x03, 0x04, 1, 2, 3]),
      '03-peer.xlsx': xlsx([
        ['資料夾名稱', '不該建立的章節'],
        ['問題題型', '同儕互評'],
        ['是否分組', '否'],
        ['是否匿名', '否'],
        ['問題敘述', '互評說明'],
      ]),
      '04-attendance.xlsx': xlsx([
        ['學號', '姓名', '全部（記錄次數）', '準時次數'],
        ['1001', '甲', '3', '3'],
      ]),
      '05-noheader.csv': strToU8('欄位一,欄位二\n甲,乙'),
      '06-empty.csv': strToU8('題型,題目\n\n'),
    });
    const p = await (await raw(`/courses/${cid}/question-imports/preview`, zip, 'application/zip', headers)).json<Preview>();
    expect(p).toMatchObject({
      format: 'bundle',
      total: 6,
      valid_count: 1,
      error_count: 5,
      new_folders: ['好章節'],
    });
    expect(p.rows.map((r) => [r.row, r.source, r.errors])).toEqual([
      [1, '01-good.xlsx', []],
      [2, '02-corrupt.xlsx', [{ field: 'file', message: 'qimport.validation.fileUnreadable' }]],
      [3, '03-peer.xlsx', [{ field: 'type', message: 'qimport.validation.notQuestionFile', detail: 'evaluation' }]],
      [4, '04-attendance.xlsx', [{ field: 'type', message: 'qimport.validation.notQuestionFile', detail: 'attendance' }]],
      [5, '05-noheader.csv', [{ field: 'file', message: 'qimport.validation.fileNotRecognized' }]],
      [6, '06-empty.csv', [{ field: 'file', message: 'qimport.validation.fileNoQuestions' }]],
    ]);

    const refused = await raw(`/courses/${cid}/question-imports`, zip, 'application/zip', headers);
    expect(refused.status).toBe(422);
    expect(await errCode(refused)).toBe('qimport.errInvalidRows');

    const idemKey = crypto.randomUUID();
    const ok = await raw(`/courses/${cid}/question-imports?skip_invalid=1`, zip, 'application/zip', {
      ...headers,
      'Idempotency-Key': idemKey,
    });
    expect(ok.status).toBe(201);
    expect(await ok.json()).toMatchObject({ created: 1, folders_created: 1, skipped: 5, status: 'ready' });

    const replay = await raw(`/courses/${cid}/question-imports?skip_invalid=1`, zip, 'application/zip', {
      ...headers,
      'Idempotency-Key': idemKey,
    });
    expect(replay.status).toBe(200);
    expect(replay.headers.get('Idempotent-Replayed')).toBe('true');
    expect(await replay.json()).toMatchObject({ created: 1, folders_created: 1, skipped: 5, status: 'ready' });

    const count = await d1
      .prepare('SELECT COUNT(*) AS n FROM activities WHERE course_id = ? AND deleted_at IS NULL')
      .bind(cid)
      .first<{ n: number }>();
    expect(count?.n).toBe(1);
  });

  it('sets source_row only on rows from files that produced more than one question', async () => {
    const { cid, headers } = await setup();
    const zip = zipSync({
      'multi.csv': strToU8('題型,題目\ntext,Q1\ntext,Q2'),
      'single.xlsx': zuvioChoice('Q3?'),
    });
    const p = await (await raw(`/courses/${cid}/question-imports/preview`, zip, 'application/zip', headers)).json<Preview>();
    expect(p.rows.map((r) => ({ row: r.row, source: r.source, source_row: r.source_row }))).toEqual([
      { row: 1, source: 'multi.csv', source_row: 2 },
      { row: 2, source: 'multi.csv', source_row: 3 },
      { row: 3, source: 'single.xlsx', source_row: undefined },
    ]);
  });

  it('ignores __MACOSX/, ._* and ~$ entries', async () => {
    const { cid, headers } = await setup();
    const zip = zipSync({
      '__MACOSX/._題目.xlsx': strToU8('junk'),
      '._題目.xlsx': strToU8('junk'),
      '~$題目.xlsx': strToU8('junk'),
      '題目.xlsx': zuvioChoice('有效題目？'),
    });
    const p = await (await raw(`/courses/${cid}/question-imports/preview`, zip, 'application/zip', headers)).json<Preview>();
    expect(p).toMatchObject({ format: 'bundle', total: 1, valid_count: 1, error_count: 0 });
    expect(p.rows[0]?.source).toBe('題目.xlsx');
  });

  it('rejects bundles exceeding QUESTION_IMPORT_MAX_ROWS total questions with 400 qimport.errTooManyRows', async () => {
    const { cid, headers } = await setup();
    const half = Math.floor(POLICY.QUESTION_IMPORT_MAX_ROWS / 2) + 1;
    const csv = (prefix: string) => ['type,prompt', ...Array.from({ length: half }, (_, i) => `text,${prefix}${i}`)].join('\n');
    const zip = zipSync({
      'a.csv': strToU8(csv('A')),
      'b.csv': strToU8(csv('B')),
    });
    const res = await raw(`/courses/${cid}/question-imports/preview`, zip, 'application/zip', headers);
    expect(res.status).toBe(400);
    expect(await errCode(res)).toBe('qimport.errTooManyRows');
  });

  it('keeps format qti when zip has .xml and .csv, and format sheet for a single .xlsx', async () => {
    const { cid, headers } = await setup();
    const qtiZip = zipSync({
      'item.xml': strToU8(
        `<?xml version="1.0"?><qti-assessment-item xmlns="http://www.imsglobal.org/xsd/imsqtiasi_v3p0" identifier="x" title="T">
          <qti-item-body><p>Q?</p><qti-extended-text-interaction response-identifier="R"/></qti-item-body></qti-assessment-item>`,
      ),
      'extra.csv': strToU8('type,prompt\ntext,Ignored'),
    });
    const qtiRes = await (await raw(`/courses/${cid}/question-imports/preview`, qtiZip, 'application/zip', headers)).json<Preview>();
    expect(qtiRes.format).toBe('qti');

    const singleXlsx = zuvioChoice('單一檔案？');
    const sheetRes = await (
      await raw(
        `/courses/${cid}/question-imports/preview`,
        singleXlsx,
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        headers,
      )
    ).json<Preview>();
    expect(sheetRes.format).toBe('sheet');
  });

  it('reports fileTooLarge for an entry over 1 MB while keeping the rest importable', async () => {
    const { cid, headers } = await setup();
    const zip = zipSync({
      'big.csv': strToU8(`type,prompt\ntext,${'a'.repeat(POLICY.QUESTION_IMPORT_BODY_MAX + 100)}`),
      'good.csv': strToU8('type,prompt\ntext,Small question'),
    });
    const p = await (await raw(`/courses/${cid}/question-imports/preview`, zip, 'application/zip', headers)).json<Preview>();
    expect(p).toMatchObject({ format: 'bundle', total: 2, valid_count: 1, error_count: 1 });
    expect(p.rows[0]).toMatchObject({
      row: 1,
      source: 'big.csv',
      errors: [{ field: 'file', message: 'qimport.validation.fileTooLarge' }],
    });
    const commit = await raw(`/courses/${cid}/question-imports?skip_invalid=1`, zip, 'application/zip', headers);
    expect(commit.status).toBe(201);
    expect(await commit.json()).toMatchObject({ created: 1, skipped: 1 });
  });

  it('supports personal question sets preview and create with skip_invalid', async () => {
    const student = await createUser({ role: 'student' });
    const headers = await bearer(student);
    const zip = zipSync({
      'good.xlsx': zuvioChoice('個人題目？'),
      'bad.csv': strToU8('not,a,valid,header\n1,2,3,4'),
    });
    const pv = await raw('/me/question-sets/preview', zip, 'application/zip', headers);
    expect(pv.status).toBe(200);
    expect(await pv.json<Preview>()).toMatchObject({ format: 'bundle', total: 2, valid_count: 1, error_count: 1 });

    const created = await raw('/me/question-sets?title=Zuvio&skip_invalid=1', zip, 'application/zip', headers);
    expect(created.status).toBe(201);
    const set = await created.json<{ id: string; item_count: number; skipped: number }>();
    expect(set).toMatchObject({ item_count: 1, skipped: 1 });

    const full = await call('GET', `/me/question-sets/${set.id}`, { headers });
    expect((await full.json<{ items: { prompt: string }[] }>()).items.map((i) => i.prompt)).toEqual(['個人題目？']);
  });
});
