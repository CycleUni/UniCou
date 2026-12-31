/**
 * Question import compatibility: a Zuvio single-question result download (docs/09 §2–§8) rebuilds the
 * question itself — choice/choices/essay — while evaluation and attendance files are recognised and
 * refused with a reason. Fixtures are hand-written row arrays in the observed layout (no student data);
 * sections must be found by header text, so blank-row counts vary between fixtures on purpose.
 */
import { describe, expect, it } from 'vitest';
import { parseQuestions } from '../../src/services/activities/questionImport';

const parse = (rows: string[][], folders: string[] = []) => parseQuestions(rows, new Set(folders));
const codes = (rows: string[][]) => (parse(rows).rows[0]?.warnings ?? []).map((w) => w.code);

/** Metadata block (docs/09 §2); choice/choices carry the extra correct-answer row. */
function meta(type: string, prompt: string, extra: Partial<Record<'folder' | 'group' | 'anon' | 'correct', string>> = {}): string[][] {
  const rows = [
    ['資料夾名稱', extra.folder ?? '未分類題目'],
    ['問題題型', type],
    ['是否分組', extra.group ?? '否'],
    ['是否匿名', extra.anon ?? '否'],
    ['問題敘述', prompt],
  ];
  if (extra.correct !== undefined) rows.push(['正解', extra.correct]);
  return rows;
}

const OPTION_HEAD = ['選項編號', '選項', '正解', '票數', '作答人名'];

describe('question import: Zuvio single-question sheet compatibility', () => {
  it('rebuilds a choice question from consecutive option rows and stops at the per-student section', () => {
    const p = parse([
      ...meta('單選題', '台灣最高的山是哪一座？', { folder: '地理', correct: '無正解' }),
      [],
      OPTION_HEAD,
      ['1', '玉山', '無正解', '4', '甲（1001）', '乙（1002）'],
      ['2', '雪山', '無正解', '18', '丙（1003）'],
      ['3', '合歡山', '無正解', '15'],
      [],
      [],
      ['學號', '姓名', '作答時間', '對O/錯X', '回答'],
      ['1001', '甲（1001）', '2026-12-11 10:00:00', '無正解', '玉山'],
      [],
      ['未作答學生'],
      ['學號', '姓名'],
      ['1009', '壬（1009）'],
    ]);
    expect(p).toMatchObject({ format: 'sheet', total: 1, valid_count: 1, error_count: 0, new_folders: ['地理'] });
    expect(p.rows[0]).toMatchObject({ row: 5, type: 'single', prompt: '台灣最高的山是哪一座？', folder: '地理', errors: [] });
    // The no-key marker everywhere stays no key; student rows are not read as options.
    expect(p.rows[0]?.options).toEqual([
      { label: '玉山', is_correct: false, misconception: null },
      { label: '雪山', is_correct: false, misconception: null },
      { label: '合歡山', is_correct: false, misconception: null },
    ]);
    expect(p.rows[0]?.warnings).toBeUndefined();
  });

  it('rebuilds a choices question across blank-separated option rows without reading the combination section', () => {
    const p = parse([
      ...meta('多選題', '下列哪些是質數？', { correct: '無正解' }),
      [],
      OPTION_HEAD,
      ['1', '2', '無正解', '29'],
      [],
      ['2', '3', '無正解', '5'],
      [],
      ['3', '4', '無正解', '28'],
      [],
      ['4', '9', '無正解', '14'],
      [],
      [],
      ['作答組合', '正解', '票數', '作答人名'],
      ['1\\3', '無正解', '10', '甲（1001）'],
      ['2', '無正解', '6', '乙（1002）'],
      [],
      ['學號', '姓名', '作答時間', '答對選項數量', '答錯選項數量', '回答'],
      ['1001', '甲（1001）', '2026-12-11 10:00:00', '無正解', '無正解', '2\\4'],
    ]);
    expect(p).toMatchObject({ total: 1, valid_count: 1, error_count: 0, new_folders: [] });
    // The uncategorized placeholder is no folder; combination codes (1\\3) never become options.
    expect(p.rows[0]).toMatchObject({ type: 'multi', prompt: '下列哪些是質數？', folder: null, errors: [] });
    expect(p.rows[0]?.options.map((o) => o.label)).toEqual(['2', '3', '4', '9']);
    expect(p.rows[0]?.options.every((o) => !o.is_correct)).toBe(true);
  });

  it('rebuilds an essay question despite the shifted answer header, and reports the answers left behind', () => {
    const rows = [
      ...meta('問答題', '請用一句話說明本週學到的重點。', { anon: '是' }),
      // Header shifted one column right of its data (docs/09 §4).
      ['', '作答時間', '回答'],
      ['2026-12-11 10:00:00', '學到了很多', ''],
      ['2026-12-11 10:01:00', '重點是複習', ''],
      [],
    ];
    const p = parse(rows);
    expect(p).toMatchObject({ total: 1, valid_count: 1, error_count: 0 });
    expect(p.rows[0]).toMatchObject({ type: 'text', prompt: '請用一句話說明本週學到的重點。', options: [], errors: [] });
    expect(p.rows[0]?.warnings).toEqual([{ code: 'anonymousFlagDropped' }, { code: 'answersNotImported', detail: '2' }]);
    expect(codes(rows)).toContain('answersNotImported');
  });

  it('warns when group/anonymous flags cannot be carried over, only when they are set', () => {
    const rows = (group: string, anon: string) => [
      ...meta('單選題', 'Q?', { group, anon, correct: '無正解' }),
      [],
      OPTION_HEAD,
      ['1', 'A', '無正解', '1'],
      ['2', 'B', '無正解', '0'],
    ];
    expect(codes(rows('是', '是'))).toEqual(['groupFlagDropped', 'anonymousFlagDropped']);
    expect(codes(rows('否', '否'))).toEqual([]);
  });

  it('maps a stated key by letter, by backslash-joined option numbers, and by per-option marker', () => {
    const choice = (correct: string, cells: string[]) => [
      ...meta('單選題', 'Q?', { correct }),
      [],
      OPTION_HEAD,
      ['1', '玉山', cells[0] ?? '', '0'],
      ['2', '雪山', cells[1] ?? '', '0'],
      ['3', '合歡山', cells[2] ?? '', '0'],
    ];
    const keyOf = (rows: string[][]) => parse(rows).rows[0]?.options.map((o) => o.is_correct);
    expect(keyOf(choice('B', []))).toEqual([false, true, false]);
    expect(keyOf(choice('雪山', []))).toEqual([false, true, false]);
    expect(keyOf(choice('', ['無正解', '正解', '無正解']))).toEqual([false, true, false]);
    const multi = parse([
      ...meta('多選題', '質數？', { correct: '1\\3' }),
      [],
      OPTION_HEAD,
      ['1', '2', '', '0'],
      [],
      ['2', '3', '', '0'],
      [],
      ['3', '4', '', '0'],
    ]);
    expect(multi.rows[0]?.options.map((o) => o.is_correct)).toEqual([true, false, true]);
    expect(multi.rows[0]?.errors).toEqual([]);
  });

  it('leaves the key empty and warns instead of guessing an unmappable key', () => {
    const p = parse([
      ...meta('單選題', 'Q?', { correct: '第二個' }),
      [],
      OPTION_HEAD,
      ['1', '玉山', '無正解', '0'],
      ['2', '雪山', '無正解', '0'],
    ]);
    expect(p).toMatchObject({ total: 1, valid_count: 1, error_count: 0 });
    expect(p.rows[0]?.options.every((o) => !o.is_correct)).toBe(true);
    expect(p.rows[0]?.warnings).toEqual([{ code: 'correctUnmapped', detail: '第二個' }]);
  });

  it('recognises a peer-evaluation file and refuses it with a reason instead of throwing', () => {
    const p = parse([
      ...meta('同儕互評', '請評量同組報告。', { folder: '報告' }),
      ['學號', '姓名', '平均', '排名', '投票人數', '資格人數'],
      ['1001', '甲（1001）', '0', '1', '12', '59'],
      [],
      [],
      ['甲（1001）'],
      ['', '報告及簡報內容'],
      ['', '評論者', '評論'],
      ['', '乙（1002）', '講得清楚'],
    ]);
    expect(p).toMatchObject({ format: 'sheet', total: 1, valid_count: 0, error_count: 1, new_folders: [] });
    expect(p.rows[0]).toMatchObject({ type: null, prompt: '請評量同組報告。', folder: '報告' });
    expect(p.rows[0]?.errors).toEqual([{ field: 'type', message: 'qimport.validation.notQuestionFile', detail: 'evaluation' }]);
  });

  it('recognises an attendance file and refuses it with a reason instead of throwing', () => {
    const p = parse([
      ['編號', '學號', '信箱', '姓名', '全部（記錄次數）', '準時次數', '遲到次數', '未到次數', '請假次數'],
      ['1', 'chihlee_1001', 'a@mail.example.edu.tw', '甲（1001）', '11', '10', '0', '1', '0'],
      [],
      ['*請假（未註記請假事由）'],
      ['編號', '學號', '姓名', '2026-12-11 10:00'],
      ['1', 'chihlee_1001', '甲（1001）', '準時'],
    ]);
    expect(p).toMatchObject({ format: 'sheet', total: 1, valid_count: 0, error_count: 1, new_folders: [] });
    expect(p.rows[0]).toMatchObject({ row: 1, type: null });
    expect(p.rows[0]?.errors).toEqual([{ field: 'type', message: 'qimport.validation.notQuestionFile', detail: 'attendance' }]);
  });

  it('recognises the header of a real attendance download, whose brackets are half-width', () => {
    const p = parse([
      ['編號', '學號', '信箱', '姓名', '全部(記錄次數)', '準時次數', '遲到次數', '未到次數', '請假次數'],
      ['1', 'chihlee_1001', 'a@mail.example.edu.tw', '甲(1001)', '11', '10', '0', '1', '0'],
    ]);
    expect(p).toMatchObject({ format: 'sheet', total: 1, valid_count: 0, error_count: 1, new_folders: [] });
    expect(p.rows[0]?.errors).toEqual([{ field: 'type', message: 'qimport.validation.notQuestionFile', detail: 'attendance' }]);
  });

  it.each(['正解', '正確答案', '標準答案', '答案', 'Correct answer', 'correct', 'Answer'])(
    'takes the key from a column named %s',
    (head) => {
      const [q] = parse([
        ['題型', '題目', '選項1', '選項2', head],
        ['單選', '1+1', '1', '2', '2'],
      ]).rows;
      expect(q?.options.map((o) => o.is_correct)).toEqual([false, true]);
    },
  );

  it('leaves the native type/prompt header path untouched', () => {
    const p = parse([
      ['題型', '題目', '選項1', '選項2', '正解', '章節'],
      ['single', '台灣最高的山？', '玉山', '雪山', '1', '第一章'],
      ['問答', '本週重點？', '', '', '', ''],
    ]);
    expect(p).toMatchObject({ total: 2, valid_count: 2, error_count: 0, new_folders: ['第一章'] });
    expect(p.rows.map((r) => [r.row, r.type])).toEqual([
      [2, 'single'],
      [3, 'text'],
    ]);
    expect(p.rows[0]?.options).toEqual([
      { label: '玉山', is_correct: true, misconception: null },
      { label: '雪山', is_correct: false, misconception: null },
    ]);
    // A file that is neither layout still fails at file level.
    expect(() =>
      parse([
        ['題目', '選項1'],
        ['Q', 'A'],
      ]),
    ).toThrow();
  });
});
