import { d1 } from '../pg';
/** Gradebook fill-back (SDD §22.43, P1-18): a school's gradebook comes back with its layout kept and the five problems flagged. */
import { strFromU8, strToU8, unzipSync, zipSync } from 'fflate';
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { liveCourse, type LiveCourse } from '../helpers/live';
import { toBase64, xlsxBase64 } from '../helpers/xlsx';

const db = d1;
const T = 1_790_000_000_000;
const run = (q: string, ...args: unknown[]) =>
  db
    .prepare(q)
    .bind(...args)
    .run();

const NS = 'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"';
const str = (ref: string, text: string) => `<c r="${ref}" t="inlineStr"><is><t>${text}</t></is></c>`;

/**
 * A school template: a title row, headings on row 2, a hidden lookup sheet, styled empty score cells, a numeric
 * student number, a formula column and a footer.
 */
function template(numbers: string[]): Uint8Array {
  const students = numbers
    .map((no, i) => {
      const r = i + 3;
      const id = /^\d+$/.test(no) ? `<c r="A${r}"><v>${no}</v></c>` : str(`A${r}`, no);
      return `<row r="${r}" spans="1:5">${id}${str(`B${r}`, `學生${i}`)}<c r="C${r}" s="1"/><c r="E${r}"><f>C${r}*2</f><v>0</v></c></row>`;
    })
    .join('');
  const sheet = `<?xml version="1.0"?><worksheet ${NS}><sheetData><row r="1">${str('A1', '○○大學 成績登記表')}</row><row r="2">${str('A2', '學號')}${str('B2', '姓名')}${str('C2', '平時成績')}${str('D2', '期中考')}${str('E2', '加權')}</row>${students}</sheetData><mergeCells count="1"><mergeCell ref="A1:E1"/></mergeCells></worksheet>`;
  return zipSync({
    '[Content_Types].xml': strToU8('<Types/>'),
    'xl/workbook.xml': strToU8(
      `<workbook ${NS} xmlns:r="r"><sheets><sheet name="成績" sheetId="1" r:id="rId1"/><sheet name="lookup" sheetId="2" state="hidden" r:id="rId2"/></sheets><calcPr calcId="1"/></workbook>`,
    ),
    'xl/_rels/workbook.xml.rels': strToU8(
      '<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Target="worksheets/sheet2.xml"/></Relationships>',
    ),
    'xl/worksheets/sheet1.xml': strToU8(sheet),
    'xl/worksheets/sheet2.xml': strToU8(`<worksheet ${NS}><sheetData/></worksheet>`),
    'xl/styles.xml': strToU8('<styleSheet>school styles</styleSheet>'),
    'xl/media/logo.png': new Uint8Array([137, 80, 78, 71, 1, 2, 3]),
  });
}

async function exam(lc: LiveCourse, scores: (number | null)[]): Promise<string> {
  const id = crypto.randomUUID();
  await run(
    `INSERT INTO activities (id, course_id, kind, title, status, revealed, status_changed_at, flushed_at, created_by, created_at, updated_at)
     VALUES (?, ?, 'exam', '期中考', 'closed', 1, ?, ?, ?, ?, ?)`,
    id,
    lc.cid,
    T,
    T,
    lc.teacher.id,
    T,
    T,
  );
  await run(`INSERT INTO activity_items (id, activity_id, type, points) VALUES (?, ?, 'text', 120)`, crypto.randomUUID(), id);
  for (const [i, score] of scores.entries()) {
    const u = lc.students[i]?.id ?? '';
    if (score !== null)
      await run(
        `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status, total_score) VALUES (?, ?, 1, ?, ?, 'graded', ?)`,
        crypto.randomUUID(),
        id,
        `u:${u}`,
        u,
        score,
      );
  }
  return id;
}

interface Report {
  digest: string;
  students_in_file: number;
  changes: { row: number; column: string; student_no: string; after: number }[];
  issues: { type: string; row: number | null; student_no: string | null; column: string | null; value: number | null }[];
}

/** Students: 0 fine, 1 never sat the exam, 2 scored 110 of 120, 3 withdrawn, 4 listed twice, 5 auditing, 6 not listed. */
async function scene() {
  const lc = await liveCourse(7);
  const numbers = ['1100001', 'B002', 'B003', 'B004', 'B005', 'B006', 'B007'];
  for (const [i, no] of numbers.entries())
    await run(`UPDATE course_members SET student_no = ? WHERE course_id = ? AND user_id = ?`, no, lc.cid, lc.students[i]?.id);
  const examId = await exam(lc, [88, null, 110, 70, 60, 50, 40]);
  await run(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`, lc.cid, lc.students[3]?.id);
  await run(`UPDATE course_members SET auditing = 1 WHERE course_id = ? AND user_id = ?`, lc.cid, lc.students[5]?.id);
  const bytes = template(['1100001', 'B002', 'B003', 'B004', 'B005', 'B005', 'B006', 'X999']);
  const mapping = {
    sheet: '成績',
    header_row: 2,
    id_column: 'A',
    fills: [
      { column: 'C', source: 'total' },
      { column: 'D', source: `exam:${examId}` },
    ],
  };
  const post = (path: string, body: unknown) => call('POST', `/courses/${lc.cid}/gradebook/${path}`, { headers: lc.staffHeaders, body });
  return { lc, examId, bytes, file: toBase64(bytes), mapping, post };
}

describe('gradebook backfill', () => {
  it('inspect offers the sheets, the first rows and a guess at the student-number column', async () => {
    const { file, post, lc, examId } = await scene();
    const seen = await (await post('inspect', { file })).json<Record<string, unknown>>();
    expect(seen).toMatchObject({ sheets: ['成績'], sheet: '成績', header_row: 2, id_column: 'A' });
    const sources = await (
      await call('GET', `/courses/${lc.cid}/gradebook/sources`, { headers: lc.staffHeaders })
    ).json<{ sources: { key: string }[] }>();
    expect(sources.sources.map((s) => s.key)).toEqual(expect.arrayContaining(['total', 'component:exam', `exam:${examId}`]));
    // Source titles follow the operator locale; teacher-written titles are left as they are.
    await run(`UPDATE users SET locale = 'en' WHERE id = ?`, lc.teacher.id);
    const english = await (
      await call('GET', `/courses/${lc.cid}/gradebook/sources`, { headers: lc.staffHeaders })
    ).json<{ sources: { key: string; title: string }[] }>();
    expect(english.sources.find((s) => s.key === 'total')?.title).toBe('Course grade');
    expect(english.sources.find((s) => s.key === 'component:exam')?.title).toBe('Exams');
    expect(english.sources.find((s) => s.key === `exam:${examId}`)?.title).toBe('期中考');
  });

  it('flags every planted problem before anything is downloaded', async () => {
    const { file, mapping, post } = await scene();
    const res = await post('preflight', { file, mapping });
    expect(res.status, await res.clone().text()).toBe(200);
    const report = await res.json<Report>();
    const found = (type: string) => report.issues.filter((i) => i.type === type).map((i) => i.student_no);
    expect(found('duplicate_student_no')).toEqual(['B005', 'B005']);
    expect(found('withdrawn')).toEqual(['B004']);
    expect(found('auditor')).toEqual(['B006']);
    expect(found('unknown_student')).toEqual(['X999']);
    expect(found('not_in_file')).toEqual(['B007']);
    // B002 never sat the exam: both the exam column and the grade that counted it as 0 say so.
    expect(found('not_submitted')).toEqual(['B002', 'B002']);
    expect(report.issues.filter((i) => i.type === 'out_of_range')).toEqual([
      expect.objectContaining({ student_no: 'B003', column: 'D', value: 110 }),
    ]);
    expect(report.changes.filter((c) => c.column === 'D').map((c) => [c.student_no, c.after])).toEqual([['1100001', 88]]);
    expect(report.students_in_file).toBe(8);
  });

  it('fills no row whose number two active students share, and says so', async () => {
    const { lc, file, mapping, post } = await scene();
    const share = (i: number, no: string) =>
      run(
        `UPDATE course_members SET student_no = ?, student_no_state = 'conflict' WHERE course_id = ? AND user_id = ?`,
        no,
        lc.cid,
        lc.students[i]?.id,
      );
    await share(0, 'B003');
    await share(2, 'b003');
    const res = await post('preflight', { file, mapping });
    const report = await res.json<Report & { issues: { name: string | null }[] }>();
    const about = (no: string) => report.issues.filter((i) => i.student_no === no);
    expect(about('B003')).toEqual([
      { type: 'student_no_conflict', row: 5, column: null, student_no: 'B003', name: null, items: [], value: null },
    ]);
    expect(report.changes.filter((c) => c.student_no === 'B003')).toEqual([]);
    expect(report.issues.filter((i) => i.type === 'not_in_file').map((i) => i.student_no)).toEqual(['B007']);
    const done = await post('fill', { file, mapping, digest: report.digest });
    expect(done.status).toBe(200);
    const sheet = strFromU8(unzipSync(new Uint8Array(await done.arrayBuffer()))['xl/worksheets/sheet1.xml'] as Uint8Array);
    expect(sheet).toContain('<c r="C5" s="1"/>');
  });

  it('an active student still wins over a withdrawn one with the same number', async () => {
    const { lc, file, mapping, post } = await scene();
    await run(`UPDATE course_members SET student_no = 'B004' WHERE course_id = ? AND user_id = ?`, lc.cid, lc.students[0]?.id);
    const report = await (await post('preflight', { file, mapping })).json<Report>();
    expect(report.issues.filter((i) => ['student_no_conflict', 'withdrawn'].includes(i.type))).toEqual([]);
    expect(report.changes.filter((c) => c.column === 'D').map((c) => [c.student_no, c.after])).toEqual([['B004', 88]]);
  });

  it('flags a missing score (an exam still waiting to be graded)', async () => {
    const { lc, examId, file, mapping, post } = await scene();
    await run(`UPDATE submissions SET status = 'submitted' WHERE activity_id = ? AND user_id = ?`, examId, lc.students[0]?.id);
    const report = await (await post('preflight', { file, mapping })).json<Report>();
    expect(report.issues.filter((i) => i.type === 'missing_score').map((i) => [i.student_no, i.column])).toEqual([['1100001', 'D']]);
  });

  it('downloads the same workbook with only the clean cells filled', async () => {
    const { bytes, file, mapping, post } = await scene();
    const report = await (await post('preflight', { file, mapping })).json<Report>();
    const res = await post('fill', { file, mapping, digest: report.digest });
    expect(res.status, await res.clone().text()).toBe(200);
    const before = unzipSync(bytes);
    const after = unzipSync(new Uint8Array(await res.arrayBuffer()));
    expect(Object.keys(after)).toEqual(Object.keys(before));
    for (const name of Object.keys(before).filter((n) => n !== 'xl/worksheets/sheet1.xml' && n !== 'xl/workbook.xml'))
      expect(after[name], name).toEqual(before[name]);
    expect(strFromU8(after['xl/workbook.xml'] as Uint8Array)).toContain('fullCalcOnLoad="1"');
    const sheet = strFromU8(after['xl/worksheets/sheet1.xml'] as Uint8Array);
    // The styled cell keeps its style; the new exam cell lands between C and the formula in E.
    expect(sheet).toMatch(/<c r="C3" s="1"><v>[\d.]+<\/v><\/c><c r="D3"><v>88<\/v><\/c><c r="E3"><f>C3\*2<\/f>/);
    // Duplicate (rows 7, 8), withdrawn (6), auditor (9) and unknown (10) rows are untouched.
    for (const r of [6, 7, 8, 9, 10]) expect(sheet).toContain(`<c r="C${r}" s="1"/>`);
    // Out of range: the exam cell of B003 (row 5) is not written.
    expect(sheet).not.toContain('r="D5"');
    expect(sheet).toContain('<mergeCell ref="A1:E1"/>');
  });

  it('never overwrites a formula, and refuses a download whose report is out of date', async () => {
    const { lc, examId, file, mapping, post } = await scene();
    const onFormula = { ...mapping, fills: [{ column: 'E', source: `exam:${examId}` }] };
    const report = await (await post('preflight', { file, mapping: onFormula })).json<Report>();
    expect(report.changes).toEqual([]);
    expect(report.issues.filter((i) => i.type === 'formula_cell').map((i) => i.student_no)).toEqual(['1100001']);

    const seen = await (await post('preflight', { file, mapping })).json<Report>();
    await run(`UPDATE submissions SET total_score = 90 WHERE activity_id = ? AND user_id = ?`, examId, lc.students[0]?.id);
    expect(await errCode(await post('fill', { file, mapping, digest: seen.digest }))).toBe('grades.errReportStale');
  });

  it('refuses what is not a safe xlsx', async () => {
    const { post } = await scene();
    expect(await errCode(await post('inspect', { file: btoa('student,score') }))).toBe('grades.errGradebookUnreadable');
    const macro = zipSync({ 'xl/vbaProject.bin': new Uint8Array([1]), 'xl/workbook.xml': strToU8('<workbook/>') });
    expect(await errCode(await post('inspect', { file: toBase64(macro) }))).toBe('grades.errGradebookUnreadable');
    // A small archive that inflates past the cap is refused before inflating it.
    const bomb = zipSync({ 'xl/worksheets/sheet1.xml': new Uint8Array(9 * 1024 * 1024) });
    expect(await errCode(await post('inspect', { file: toBase64(bomb) }))).toBe('grades.errGradebookUnreadable');
    expect(await errCode(await post('inspect', { file: 'not base64!' }))).toBe('common.errValidation');
    expect((await post('inspect', { file: xlsxBase64([['學號']]) })).status).toBe(200);
  });
});
