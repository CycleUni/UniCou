import { d1 } from '../pg';
/**
 * Question import (T-QST-14, SDD §22.27): template, csv (with BOM) and xlsx parsing, per-row validation in
 * the preview, all-or-nothing commit with chapters and tags, file-level limits.
 */
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { XlsxWriter } from '../../src/lib/xlsx';
import { API, call, errCode, testEnv } from '../helpers/app';
import { bearer, createCourse, createUser } from '../helpers/fixtures';
import { app } from '../../src/app';
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { strFromU8, unzipSync } from 'fflate';

async function setup() {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher);
  return { cid, headers: await bearer(teacher) };
}

/** POST a raw body (call() always sends JSON). */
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

interface Preview {
  total: number;
  valid_count: number;
  error_count: number;
  new_folders: string[];
  rows: {
    row: number;
    type: string | null;
    prompt: string;
    options: { label: string; is_correct: boolean }[];
    allow_other: boolean;
    folder: string | null;
    tags: string[];
    errors: { field: string; message: string }[];
  }[];
}

const GOOD = [
  '題型,題目,選項1,選項2,選項3,正解,開放其他,章節,標籤',
  'single,台灣最高的山？,玉山,雪山,合歡山,1,否,第一章,"地理, 基礎"',
  '多選,質數？,2,3,4,"A,B",,第一章,數學',
  'single,通勤方式？,公車,捷運,,,是,調查,',
  '問答,本週重點？,,,,,,,',
].join('\r\n');

describe('question import (T-QST-14)', () => {
  it('serves csv and xlsx templates that preview cleanly', async () => {
    const { cid, headers } = await setup();
    for (const [format, lang] of [
      ['csv', 'zh'],
      ['xlsx', 'zh'],
      ['xlsx', 'en'],
    ] as const) {
      const res = await call('GET', `/courses/${cid}/question-imports/template?format=${format}&lang=${lang}`, { headers });
      expect(res.status).toBe(200);
      expect(res.headers.get('Content-Disposition')).toContain(`.${format}`);
      const bytes = new Uint8Array(await res.arrayBuffer());
      const pv = await raw(
        `/courses/${cid}/question-imports/preview`,
        bytes,
        format === 'csv' ? 'text/csv' : 'application/octet-stream',
        headers,
      );
      const p = await pv.json<Preview>();
      expect(p).toMatchObject({ total: 4, valid_count: 4, error_count: 0 });
      expect(p.rows.map((r) => r.type)).toEqual(['single', 'multi', 'single', 'text']);
      if (format === 'xlsx') {
        // Every column is formatted as text (style 1 = numFmt 49 "@"), so keys and options typed later stay text.
        const parts = unzipSync(bytes);
        expect(strFromU8(parts['xl/styles.xml'] ?? new Uint8Array())).toContain('<xf numFmtId="49"');
        const sheet = strFromU8(parts['xl/worksheets/sheet1.xml'] ?? new Uint8Array());
        expect(sheet).toMatch(/<cols><col min="1" max="\d+" width="\d+" style="1"/);
        expect(sheet).toContain('<c s="1" t="inlineStr">');
      }
    }
  });

  it('accepts option columns as the Chinese "Option A" header, "Option A…" or a bare "A…"; a number that is also another option is ambiguous', async () => {
    const { cid, headers } = await setup();
    const pv = async (csv: string) => (await raw(`/courses/${cid}/question-imports/preview`, csv, 'text/csv', headers)).json<Preview>();
    for (const head of ['選項A,選項B,選項C', 'Option A,Option B,Option C', 'A,B,C', 'option_a,option_b,option_c']) {
      const p = await pv(`題型,題目,${head},正解\nsingle,Q,x,y,z,C`);
      expect(p.rows[0]?.errors).toEqual([]);
      expect(p.rows[0]?.options).toEqual([
        { label: 'x', is_correct: false, misconception: null },
        { label: 'y', is_correct: false, misconception: null },
        { label: 'z', is_correct: true, misconception: null },
      ]);
    }
    const p = await pv(
      [
        '題型,題目,選項1,選項2,選項3,正解',
        // "2" is position 2 (= 3) and also the text of option 1: refused.
        'single,amb,2,3,5,2',
        // Letters and option texts are unambiguous.
        'single,letter,2,3,5,A',
        'single,text,2,3,5,5',
        // A number that is its own position, or past the last option but an option's text, is fine.
        'single,same,1,2,3,2',
        'single,past,10,20,30,20',
      ].join('\n'),
    );
    expect(p.rows.map((r) => r.errors.map((e) => e.message))).toEqual([['qimport.validation.correctAmbiguous'], [], [], [], []]);
    expect(p.rows.slice(1).map((r) => r.options.findIndex((o) => o.is_correct))).toEqual([0, 2, 1, 1]);
  });

  it('an Idempotency-Key makes a resent import return the first result without importing again', async () => {
    const { cid, headers } = await setup();
    const key = crypto.randomUUID();
    const send = (status: string, k = key) =>
      call('POST', `/courses/${cid}/question-imports?status=${status}`, {
        body: { csv: GOOD },
        headers: { ...headers, 'Idempotency-Key': k },
      });
    const first = await send('draft');
    expect(first.status).toBe(201);
    const again = await send('draft');
    expect(again.status).toBe(200);
    expect(again.headers.get('Idempotent-Replayed')).toBe('true');
    expect(await again.json()).toEqual(await first.json());
    const count = async () =>
      (await d1.prepare(`SELECT COUNT(*) AS n FROM activities WHERE course_id = ?`).bind(cid).first<{ n: number }>())?.n;
    expect(await count()).toBe(4);
    // The same key for another status (or file) is a different request.
    expect(await errCode(await send('ready'))).toBe('common.errIdempotencyMismatch');
    // A new key imports again; no key imports every time.
    expect((await send('draft', crypto.randomUUID())).status).toBe(201);
    expect(await count()).toBe(8);
    expect(await errCode(await send('draft', 'not-a-uuid'))).toBe('common.errValidation');
  });

  it('previews a csv with BOM: types, keys, other, chapters, tags', async () => {
    const { cid, headers } = await setup();
    const res = await raw(`/courses/${cid}/question-imports/preview`, `\uFEFF${GOOD}`, 'text/csv; charset=utf-8', headers);
    expect(res.status).toBe(200);
    const p = await res.json<Preview>();
    expect(p).toMatchObject({ total: 4, valid_count: 4, error_count: 0, new_folders: ['第一章', '調查'] });
    expect(p.rows[0]).toMatchObject({
      row: 2,
      type: 'single',
      folder: '第一章',
      tags: ['地理', '基礎'],
      options: [
        { label: '玉山', is_correct: true },
        { label: '雪山', is_correct: false },
        { label: '合歡山', is_correct: false },
      ],
    });
    expect(p.rows[1]?.options.filter((o) => o.is_correct).map((o) => o.label)).toEqual(['2', '3']);
    expect(p.rows[2]).toMatchObject({ allow_other: true, options: [{ label: '公車' }, { label: '捷運' }] });
    expect(p.rows[3]).toMatchObject({ type: 'text', options: [], folder: null });
    // Nothing was written.
    const n = await d1.prepare(`SELECT COUNT(*) AS n FROM activities WHERE course_id = ?`).bind(cid).first<{ n: number }>();
    expect(n?.n).toBe(0);
  });

  it('reports every invalid row with its spreadsheet row number and reason', async () => {
    const { cid, headers } = await setup();
    const file = xlsx([
      ['題型', '題目', '選項1', '選項2', '正解', '開放其他', '標籤'],
      ['single', 'ok', 'A', 'B', 'B', '', ''],
      [],
      ['essay', 'bad type', '', '', '', '', ''],
      ['single', '', 'A', 'B', '', '', ''],
      ['single', 'one option', 'A', '', '', '', ''],
      ['single', 'two keys', 'A', 'B', '1,2', '', ''],
      ['multi', 'bad key', 'A', 'B', '5', '', ''],
      ['text', 'with options', 'A', '', '', '', ''],
      ['multi', 'other on multi', 'A', 'B', '', 'yes', ''],
      ['single', 'bad other', 'A', 'B', '', 'maybe', ''],
      ['single', 'tags', 'A', 'B', '', '', Array.from({ length: POLICY.TAGS_MAX + 1 }, (_, i) => `t${i}`).join(',')],
    ]);
    const p = await (await raw(`/courses/${cid}/question-imports/preview`, file, 'application/octet-stream', headers)).json<Preview>();
    expect(p).toMatchObject({ total: 10, valid_count: 1, error_count: 9 });
    const errs = Object.fromEntries(p.rows.filter((r) => r.errors.length > 0).map((r) => [r.row, r.errors.map((e) => e.message)]));
    expect(errs).toEqual({
      4: ['qimport.validation.typeInvalid'],
      5: ['qimport.validation.promptRequired'],
      6: ['qimport.validation.needTwoOptions'],
      7: ['qimport.validation.singleOneCorrect'],
      8: ['qimport.validation.correctInvalid'],
      9: ['qimport.validation.textHasOptions'],
      10: ['qimport.validation.otherSingleOnly'],
      11: ['qimport.validation.otherInvalid'],
      12: ['qimport.validation.tooManyTags'],
    });

    // The commit refuses the whole file.
    const commit = await raw(`/courses/${cid}/question-imports`, file, 'application/octet-stream', headers);
    expect(commit.status).toBe(422);
    expect(await errCode(commit)).toBe('qimport.errInvalidRows');
    expect((await commit.json<{ error: { errors: unknown[] } }>()).error.errors).toHaveLength(9);
  });

  it('commits every row as a question, creating missing chapters and keeping existing ones', async () => {
    const { cid, headers } = await setup();
    const existing = await (await call('POST', `/courses/${cid}/folders`, { body: { name: '第一章' }, headers })).json<{ id: string }>();
    const res = await call('POST', `/courses/${cid}/question-imports?status=draft`, { body: { csv: GOOD }, headers });
    expect(res.status).toBe(201);
    expect(await res.json()).toEqual({ created: 4, folders_created: 1, status: 'draft' });

    const list = await (
      await call('GET', `/courses/${cid}/activities?limit=50`, { headers })
    ).json<{
      results: { id: string; kind: string; status: string; folder_id: string | null; tags: string[]; title: string }[];
    }>();
    expect(list.results).toHaveLength(4);
    expect(list.results.every((a) => a.kind === 'question' && a.status === 'draft')).toBe(true);
    const mountain = list.results.find((a) => a.title === '台灣最高的山？');
    expect(mountain).toMatchObject({ folder_id: existing.id, tags: ['地理', '基礎'] });
    const folders = (await (await call('GET', `/courses/${cid}/folders`, { headers })).json<{ results: { name: string }[] }>()).results;
    expect(folders.map((f) => f.name).sort()).toEqual(['第一章', '調查'].sort());

    const full = await (
      await call('GET', `/activities/${mountain?.id}`, { headers })
    ).json<{
      items: { type: string; allow_other: boolean; options: { label: string; is_correct: boolean }[] }[];
    }>();
    expect(full.items[0]).toMatchObject({ type: 'single', allow_other: false, options: [{ label: '玉山', is_correct: true }, {}, {}] });
    const survey = list.results.find((a) => a.title === '通勤方式？');
    const surveyFull = await (await call('GET', `/activities/${survey?.id}`, { headers })).json<{ items: { allow_other: boolean }[] }>();
    expect(surveyFull.items[0]?.allow_other).toBe(true);

    // ready: the imported questions can be played at once.
    const ready = await call('POST', `/courses/${cid}/question-imports`, { body: { csv: '題型,題目\ntext,Why?' }, headers });
    expect(await ready.json()).toMatchObject({ created: 1, status: 'ready' });
  });

  it('refuses unreadable files, missing columns, empty files and too many rows', async () => {
    const { cid, headers } = await setup();
    const pv = (body: Uint8Array | string, ct = 'text/csv') => raw(`/courses/${cid}/question-imports/preview`, body, ct, headers);
    expect(await errCode(await pv(new Uint8Array([0x50, 0x4b, 0x03, 0x04, 1, 2, 3]), 'application/octet-stream'))).toBe(
      'qimport.errUnreadable',
    );
    expect(await errCode(await pv(new Uint8Array([0xd0, 0xcf, 0x11, 0xe0, 0, 0, 0]), 'application/octet-stream'))).toBe(
      'qimport.errUnreadable',
    );
    expect(await errCode(await pv('題目,選項1\nQ,A'))).toBe('qimport.errNoHeader');
    expect(await errCode(await pv('題型,題目\n\n'))).toBe('qimport.errEmpty');
    const many = ['type,prompt', ...Array.from({ length: POLICY.QUESTION_IMPORT_MAX_ROWS + 1 }, (_, i) => `text,Q${i}`)].join('\n');
    const tooMany = await pv(many);
    expect(await errCode(tooMany)).toBe('qimport.errTooManyRows');
    expect(await errCode(await pv('x', 'image/png'))).toBe('common.errUnsupportedMediaType');
    // A Big5 csv (Excel's default "CSV" in zh-TW) is refused, not imported as garbled text (the type and question headers in Big5).
    expect(await errCode(await pv(new Uint8Array([0xc3, 0x44, 0xab, 0xac, 0x2c, 0xc3, 0x44, 0xa5, 0xd8, 0x0a, 0x74, 0x2c, 0x51])))).toBe(
      'qimport.errUnreadable',
    );
    const big = await pv('a'.repeat(POLICY.QUESTION_IMPORT_BODY_MAX + 1));
    expect(big.status).toBe(413);
  });

  it('ignores formatting-only rows in an xlsx and splits tags at line breaks', async () => {
    const { cid, headers } = await setup();
    // XlsxWriter writes '' cells, as Excel does for bordered but empty ranges.
    const file = xlsx([
      ['', '', ''],
      ['題型', '題目', '標籤'],
      ['text', 'Q1', 'a\nb'],
      ['', '', ''],
      ['text', 'Q2', ''],
      ...Array.from({ length: POLICY.QUESTION_IMPORT_MAX_ROWS }, () => ['', '', '']),
    ]);
    const p = await (await raw(`/courses/${cid}/question-imports/preview`, file, 'application/octet-stream', headers)).json<Preview>();
    expect(p).toMatchObject({ total: 2, valid_count: 2, error_count: 0 });
    expect(p.rows.map((r) => [r.row, r.tags])).toEqual([
      [3, ['a', 'b']],
      [5, []],
    ]);
  });

  it('accepts exactly the row limit', async () => {
    const { cid, headers } = await setup();
    const csv = ['type,prompt', ...Array.from({ length: POLICY.QUESTION_IMPORT_MAX_ROWS }, (_, i) => `text,Q${i}`)].join('\n');
    const res = await call('POST', `/courses/${cid}/question-imports`, { body: { csv }, headers });
    expect(res.status).toBe(201);
    const n = await d1
      .prepare(`SELECT COUNT(*) AS n FROM activity_items i JOIN activities a ON a.id = i.activity_id WHERE a.course_id = ?`)
      .bind(cid)
      .first<{ n: number }>();
    expect(n?.n).toBe(POLICY.QUESTION_IMPORT_MAX_ROWS);
  });

  it('tags can be set and cleared through the activity API too', async () => {
    const { cid, headers } = await setup();
    const res = await call('POST', `/courses/${cid}/activities`, {
      body: { tags: [' a ', 'b', 'a'], items: [{ type: 'text', prompt: 'p' }] },
      headers,
    });
    const q = await res.json<{ id: string; rev: number; tags: string[] }>();
    expect(q.tags).toEqual(['a', 'b']);
    const edited = await (await call('PUT', `/activities/${q.id}`, { body: { rev: q.rev, tags: [] }, headers })).json<{ tags: string[] }>();
    expect(edited.tags).toEqual([]);

    // The limit counts distinct tags; control characters (which would overflow tags_json once escaped) are refused.
    const eleven = [...Array.from({ length: POLICY.TAGS_MAX }, (_, i) => `t${i}`), 't0'];
    const dup = await call('POST', `/courses/${cid}/activities`, {
      body: { tags: eleven, items: [{ type: 'text', prompt: 'p' }] },
      headers,
    });
    expect(dup.status).toBe(201);
    const ctl = await call('POST', `/courses/${cid}/activities`, {
      body: { tags: ['\u0000'.repeat(POLICY.TAG_MAX_CHARS)], items: [{ type: 'text', prompt: 'p' }] },
      headers,
    });
    expect(ctl.status).toBe(400);
    expect(JSON.stringify(await ctl.json())).toContain('activities.validation.tagInvalid');
    const tooMany = await call('POST', `/courses/${cid}/activities`, {
      body: { tags: Array.from({ length: POLICY.TAGS_MAX + 1 }, (_, i) => `t${i}`), items: [{ type: 'text', prompt: 'p' }] },
      headers,
    });
    expect(JSON.stringify(await tooMany.json())).toContain('activities.validation.tooManyTags');
  });
});
