import { describe, expect, it } from 'vitest';
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { strToU8, zipSync } from 'fflate';
import { app } from '../../src/app';
import { readQti } from '../../src/services/activities/qti/read';
import { API, testEnv } from '../helpers/app';
import { bearer, createCourse, createUser } from '../helpers/fixtures';

/**
 * IMS QTI v1.2 in the Wisdom Master shape (docs/09 §14): the six types mapped onto UniCou's three,
 * wm:class / wm:hardlevel as folder and tags, a questestinterop bank as one XML or inside the WM export zip.
 * Fixtures are hand-written after §14.3–§14.4; none is a file exported by Wisdom Master.
 */
async function setup() {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher);
  return { cid, headers: await bearer(teacher) };
}

async function request(method: string, path: string, headers: Record<string, string>, body?: Uint8Array, contentType?: string) {
  const ctx = createExecutionContext();
  const res = await app.request(
    `${API}/api/v1${path}`,
    {
      method,
      headers: { ...headers, ...(contentType === undefined ? {} : { 'Content-Type': contentType }) },
      ...(body === undefined ? {} : { body }),
    },
    testEnv(),
    ctx,
  );
  await waitOnExecutionContext(ctx);
  return res;
}

interface Row {
  row: number;
  type: string | null;
  prompt: string;
  options: { label: string; is_correct: boolean; has_image: boolean }[];
  errors: { field: string; message: string; detail?: string }[];
  warnings: { code: string; detail?: string }[];
  teacher_note?: string;
}
interface Preview {
  format: string;
  total: number;
  valid_count: number;
  error_count: number;
  rows: Row[];
}

const preview = async (cid: string, headers: Record<string, string>, body: Uint8Array, type = 'application/zip') =>
  request('POST', `/courses/${cid}/question-imports/preview`, headers, body, type);

async function previewOk(cid: string, headers: Record<string, string>, body: Uint8Array): Promise<Preview> {
  const res = await preview(cid, headers, body);
  expect(res.status).toBe(200);
  return res.json<Preview>();
}

const WM = 'xmlns:wm="http://www.sun.net.tw/WisdomMaster"';
const mat = (text: string) => `<material><mattext>${text}</mattext></material>`;
const label = (ident: string, text: string, extra = '') =>
  `<response_label ident="${ident}" ${extra}><flow_mat>${mat(text)}</flow_mat></response_label>`;
const outcomes = '<resprocessing><outcomes><decvar vartype="Integer" defaultval="0"/></outcomes>';
const wmClass = (levels: number[], hard?: number) =>
  `${hard === undefined ? '' : `<wm:hardlevel>${hard}</wm:hardlevel>`}<wm:class>${['version', 'volume', 'chapter', 'paragraph', 'section']
    .map((name, i) => `<wm:${name}>${levels[i] ?? 0}</wm:${name}>`)
    .join('')}</wm:class>`;

const TRUE_FALSE = `<item ident="WM_ITEM1_1000100000_1_2_3" title="地球是平的" ${WM}>
  <presentation label="地球是平的"><flow>${mat('&lt;b&gt;地球是平的。&lt;/b&gt;')}
    <response_lid ident="RESPONSE" rcardinality="Single"><render_choice shuffle="No">
      ${label('T', 'Agree')}${label('F', 'Disagree')}
    </render_choice></response_lid></flow></presentation>
  ${outcomes}<respcondition><conditionvar><varequal respident="RESPONSE">F</varequal></conditionvar>
    <setvar action="Set">1</setvar></respcondition></resprocessing>
  <itemfeedback ident="Correct"><flow_mat>${mat('答對了')}</flow_mat>
    <solution><solutionmaterial>${mat('地球是球體')}</solutionmaterial></solution>
    <wm:refurl>https://example.test/earth</wm:refurl>
    <hint enable="true"><hintmaterial>${mat('想想地平線')}</hintmaterial></hint></itemfeedback>
  <wm:unknown foo="1">ignored</wm:unknown>
  ${wmClass([5, 4, 3, 0, 0], 2)}
</item>`;

const SINGLE = `<item ident="WM_ITEM1_1000100000_1_2_4" title="2 的 3 次方" ${WM}>
  <presentation label="2 的 3 次方"><flow>${mat('2<sup>3</sup> 是多少？')}
    <response_lid ident="RESPONSE" rcardinality="Single"><render_choice shuffle="Yes">
      ${label('1', '6')}${label('2', '8')}${label('3', '9')}
    </render_choice></response_lid></flow></presentation>
  ${outcomes}<respcondition title="Correct"><conditionvar><varequal respident="RESPONSE">2</varequal></conditionvar>
    <setvar action="Set">1</setvar></respcondition></resprocessing>
  ${wmClass([0, 0, 0, 0, 0])}
</item>`;

const MULTI = `<item ident="WM_ITEM1_1000100000_1_2_5" title="質數" ${WM}>
  <presentation label="質數"><flow>${mat('下列何者為質數？')}
    <response_lid ident="RESPONSE" rcardinality="Multiple"><render_choice shuffle="Yes">
      ${label('1', '2')}${label('2', '4')}${label('3', '5')}${label('4', '6')}
    </render_choice></response_lid></flow></presentation>
  ${outcomes}<respcondition title="Correct"><conditionvar>
      <varequal respident="RESPONSE">1</varequal><varequal respident="RESPONSE">3</varequal>
    </conditionvar><setvar action="Set">1</setvar></respcondition></resprocessing>
</item>`;

const FILL = `<item ident="WM_ITEM1_1000100000_1_2_6" title="法國首都是((巴黎))，英國首都是((倫敦))" ${WM}>
  <presentation label="首都"><flow>${mat('法國首都是')}
    <response_str ident="FIB01" rcardinality="Single"><render_fib fibtype="String" prompt="Dashline" maxchars="20">
      ${label('A', '')}</render_fib></response_str>${mat('，英國首都是')}
    <response_str ident="FIB02" rcardinality="Single"><render_fib fibtype="String" prompt="Dashline" maxchars="20">
      ${label('A', '')}</render_fib></response_str>${mat('。')}
  </flow></presentation>
  ${outcomes}<respcondition title="AllCorrect"><conditionvar>
      <varequal respident="FIB01" case="Yes">巴黎</varequal><varequal respident="FIB02" case="Yes">倫敦</varequal>
    </conditionvar><displayfeedback feedbacktype="Response" linkrefid="AllCorrect"/></respcondition></resprocessing>
</item>`;

const MATCHING = `<item ident="WM_ITEM1_1000100000_1_2_7" title="國家與首都" ${WM}>
  <presentation label="國家與首都"><flow>${mat('配對下列國家與首都。')}
    <response_grp ident="PAIR01" rcardinality="Multiple"><render_extension>
      <ims_render_object orientation="Row">
        ${label('A', '日本', 'match_max="1" match_group="1,2,3"')}
        ${label('B', '法國', 'match_max="1" match_group="1,2,3"')}
        ${label('C', '英國', 'match_max="1" match_group="1,2,3"')}
        ${label('1', '巴黎')}${label('2', '東京')}${label('3', '倫敦')}
      </ims_render_object></render_extension></response_grp></flow></presentation>
  ${outcomes}<respcondition title="AllCorrect"><conditionvar>
      <varsubset respident="PAIR01" setmatch="Exact">2</varsubset>
      <varsubset respident="PAIR01" setmatch="Exact">1</varsubset>
      <varsubset respident="PAIR01" setmatch="Exact">3</varsubset>
    </conditionvar><displayfeedback feedbacktype="Response" linkrefid="AllCorrect"/></respcondition></resprocessing>
  ${wmClass([1, 0, 0, 0, 0], 3)}
</item>`;

const ESSAY = `<item ident="WM_ITEM1_1000100000_1_2_8" title="光合作用" ${WM}>
  <presentation label="光合作用"><flow>${mat('說明光合作用的過程。')}
    <response_str ident="FIB91" rcardinality="Ordered"><render_fib fibtype="String" prompt="Box" rows="10" columns="50">
      ${label('A', '')}</render_fib></response_str></flow></presentation>
  ${outcomes}</resprocessing>
  <itemfeedback ident="Correct"><solution><solutionmaterial>${mat('無正確答案，由學員自行發揮')}</solutionmaterial></solution></itemfeedback>
</item>`;

const SIX = `<?xml version="1.0" encoding="UTF-8"?>
<questestinterop>${TRUE_FALSE}${SINGLE}${MULTI}${FILL}${MATCHING}${ESSAY}</questestinterop>`;

describe('QTI 1.2 (Wisdom Master) import', () => {
  it('maps the six types onto single / multi / text', () => {
    const { questions } = readQti(strToU8(SIX));
    // Matching splits into three, so six items become eight questions.
    expect(questions).toHaveLength(8);
    expect(questions.map((q) => q.row)).toEqual([1, 2, 3, 4, 5, 6, 7, 8]);
    expect(questions.map((q) => q.type)).toEqual(['single', 'single', 'multi', 'text', 'single', 'single', 'single', 'text']);
    expect(questions.every((q) => q.errors.length === 0)).toBe(true);

    // True/false: escaped HTML becomes text, T/F become the yes/no labels, the key follows varequal.
    expect(questions[0]).toMatchObject({ prompt: '地球是平的。', folder: '分類 5-4-3' });
    expect(questions[0]?.options.map((o) => [o.label, o.is_correct])).toEqual([
      ['是', false],
      ['否', true],
    ]);
    expect(questions[0]?.tags).toEqual(['wm-class:5-4-3-0-0', 'wm-hardlevel:2']);
    expect(questions[0]?.note).toBe('詳解：地球是球體\n提示：想想地平線\n回饋：答對了\n參考連結：https://example.test/earth');
    expect(questions[0]?.warnings).toEqual([]);

    // Single: real markup children, superscript kept as ^3, an all-zero class files nowhere.
    expect(questions[1]).toMatchObject({ prompt: '2^3 是多少？', folder: null, tags: ['wm-class:0-0-0-0-0'] });
    expect(questions[1]?.options.map((o) => [o.label, o.is_correct])).toEqual([
      ['6', false],
      ['8', true],
      ['9', false],
    ]);

    // Multiple: every varequal in the condition is a correct option.
    expect(questions[2]?.options.map((o) => o.is_correct)).toEqual([true, false, true, false]);
    expect(questions[2]).toMatchObject({ folder: null, tags: [] });

    // Fill-in: blanks stay visible, the answers go into the note instead of becoming a key.
    expect(questions[3]?.prompt).toBe('法國首都是＿＿，英國首都是＿＿。');
    expect(questions[3]).toMatchObject({ note: '答案：(1) 巴黎 (2) 倫敦', warnings: [] });

    // Matching: one single per left item, options are every right item, pair order is positional.
    const split = questions.slice(4, 7);
    expect(split.map((q) => q.prompt)).toEqual(['配對下列國家與首都。\n日本', '配對下列國家與首都。\n法國', '配對下列國家與首都。\n英國']);
    for (const q of split) expect(q.options.map((o) => o.label)).toEqual(['巴黎', '東京', '倫敦']);
    expect(split.map((q) => q.options.findIndex((o) => o.is_correct))).toEqual([1, 0, 2]);
    for (const q of split) {
      expect(q.folder).toBe('分類 1');
      expect(q.tags).toContain('wm-matching:WM_ITEM1_1000100000_1_2_7');
      expect(q.tags).toContain('wm-hardlevel:3');
    }

    // Essay: text, with its worked solution in the note.
    expect(questions[7]).toMatchObject({ prompt: '說明光合作用的過程。' });
    expect(questions[7]).toMatchObject({ note: '詳解：無正確答案，由學員自行發揮', warnings: [] });
    // Nothing to say, no note.
    expect(questions[1]?.note).toBeNull();
  });

  describe('a matching item whose pairs do not line up with its left items', () => {
    const withPairs = (...pairs: string[]) =>
      MATCHING.replace(/<varsubset[\s\S]*<\/varsubset>/, pairs.map((v) => `<varsubset respident="PAIR01">${v}</varsubset>`).join(''));
    const read = (...pairs: string[]) => readQti(strToU8(`<questestinterop>${withPairs(...pairs)}</questestinterop>`)).questions;
    const keys = (qs: ReturnType<typeof read>) => qs.map((q) => q.options.findIndex((o) => o.is_correct));

    it.each([
      ['a pair is missing', ['1', '3'], '巴黎 / 倫敦'],
      ['a pair is empty', ['', '1', '3'], '巴黎 / 倫敦'],
      ['there is one too many', ['2', '1', '3', '1'], '東京 / 巴黎 / 倫敦 / 巴黎'],
      ['they are one list', ['2,1,3'], '東京, 巴黎, 倫敦'],
    ])('leaves every part without a key when %s', (_name, pairs, detail) => {
      const qs = read(...pairs);
      expect(qs).toHaveLength(3);
      expect(keys(qs)).toEqual([-1, -1, -1]);
      for (const q of qs) {
        expect(q.errors).toEqual([]);
        expect(q.warnings).toEqual([{ code: 'matchingUnclear', detail }]);
      }
    });

    it.each([
      ['9', '9'],
      ['2,9', '東京, 9'],
      ['2,3', '東京, 倫敦'],
    ])('leaves only the part paired with "%s" without a key', (bad, detail) => {
      const qs = read(bad, '1', '3');
      expect(keys(qs)).toEqual([-1, 0, 2]);
      expect(qs.map((q) => q.errors)).toEqual([[], [], []]);
      expect(qs.map((q) => q.warnings)).toEqual([[{ code: 'matchingUnclear', detail }], [], []]);
    });
  });

  it('reads the guide shape with a default namespace as well as the export shape', () => {
    const xml = `<?xml version="1.0" encoding="UTF-8"?><questestinterop>
      <item ident="WM_ITEM1_1000100000_9_9_9" title="選一個" ${WM}
        xmlns="http://www.imsglobal.org/question/qtiv1p2/qtiasiitemncdtd/ims_qtiasiv1p2.dtd">
        <presentation><flow>${mat('選一個')}
          <response_lid ident="RESPONSE" rcardinality="Single"><render_choice shuffle="Yes">
            ${label('1', '甲')}${label('2', '乙')}
          </render_choice></response_lid></flow></presentation>
        ${outcomes}<respcondition title="Correct"><conditionvar><varequal respident="RESPONSE">1</varequal></conditionvar>
          <setvar action="Set">1</setvar></respcondition></resprocessing>
        ${wmClass([0, 2, 0, 0, 0], 1)}
      </item></questestinterop>`;
    const { questions } = readQti(strToU8(xml));
    expect(questions).toHaveLength(1);
    expect(questions[0]).toMatchObject({ type: 'single', prompt: '選一個', folder: '分類 0-2', errors: [] });
    expect(questions[0]?.options.map((o) => o.is_correct)).toEqual([true, false]);
    expect(questions[0]?.tags).toEqual(['wm-class:0-2-0-0-0', 'wm-hardlevel:1']);
  });

  it('reports an item it cannot restore and keeps the rest', () => {
    const xml = `<questestinterop>${TRUE_FALSE}<item ident="x" title="壞題" ${WM}></item></questestinterop>`;
    const { questions } = readQti(strToU8(xml));
    expect(questions).toHaveLength(2);
    expect(questions[0]?.errors).toEqual([]);
    expect(questions[1]?.prompt).toBe('壞題');
    expect(questions[1]?.errors[0]?.message).toBe('qimport.validation.qtiUnsupportedType');
  });

  it('reads the Wisdom Master export zip (XML beside its CSV) through the preview', async () => {
    const zip = zipSync({
      'WM_qti_items.xml': strToU8(SIX),
      'WM_qti_items_Big5.csv': strToU8('2,1,ignored,ignored,,0-2-0-0-0,3'),
    });
    const direct = readQti(zip);
    expect(direct.questions).toHaveLength(8);
    expect(direct.questions.every((q) => q.source === 'WM_qti_items.xml')).toBe(true);

    const { cid, headers } = await setup();
    const p = await previewOk(cid, headers, zip);
    expect(p).toMatchObject({ format: 'qti', total: 8, valid_count: 8, error_count: 0 });
    expect(p.rows.map((r) => r.type)).toEqual(['single', 'single', 'multi', 'text', 'single', 'single', 'single', 'text']);
    expect(p.rows[3]).toMatchObject({ teacher_note: '答案：(1) 巴黎 (2) 倫敦', warnings: [] });
    expect(p.rows[1]).not.toHaveProperty('teacher_note');
  });

  describe('the marking reference', () => {
    const one = (item: string, locale?: 'en') => readQti(strToU8(`<questestinterop>${item}</questestinterop>`), locale).questions;
    const answers = (...values: [string, string][]) =>
      FILL.replace(/<varequal[\s\S]*<\/varequal>/, values.map(([id, v]) => `<varequal respident="${id}">${v}</varequal>`).join(''));
    const solution = (text: string) =>
      `<itemfeedback ident="x"><solution><solutionmaterial>${mat(text)}</solutionmaterial></solution></itemfeedback>`;

    it.each<[string, [string, string][], string]>([
      [
        'the same answer twice',
        [
          ['FIB01', '甲'],
          ['FIB02', '甲'],
        ],
        '答案：(1) 甲 (2) 甲',
      ],
      ['none for the first blank', [['FIB02', '倫敦']], '答案：(2) 倫敦'],
      [
        'several for one blank',
        [
          ['FIB01', '巴黎'],
          ['FIB01', 'Paris'],
          ['FIB02', '倫敦'],
        ],
        '答案：(1) 巴黎 / Paris (2) 倫敦',
      ],
    ])('names the blank of each answer: %s', (_name, values, note) => {
      expect(one(answers(...values))[0]?.note).toBe(note);
    });

    it('is written in the language of the teacher who imports', () => {
      expect(one(FILL, 'en')[0]?.note).toBe('Answer: (1) 巴黎 (2) 倫敦');
    });

    it('goes with every question a matching item becomes', () => {
      const qs = one(MATCHING.replace('</item>', `${solution('首都')}</item>`));
      expect(qs.map((q) => q.note)).toEqual(['詳解：首都', '詳解：首都', '詳解：首都']);
    });

    it('says so when an explanation is too long to read', () => {
      const q = one(ESSAY.replace('無正確答案，由學員自行發揮', '字'.repeat(10_001)))[0];
      expect(q).toMatchObject({ note: null, errors: [], warnings: [{ code: 'feedbackDropped' }] });
    });

    it('is cut where the question cannot hold it, and then the preview has all of it', async () => {
      const { cid, headers } = await setup();
      // The cut falls inside the picture character, which must not be stored by half.
      const text = `${'字'.repeat(1995)}😀${'尾'.repeat(100)}`;
      const zip = zipSync({
        'WM_qti_items.xml': strToU8(`<questestinterop>${ESSAY.replace('無正確答案，由學員自行發揮', text)}</questestinterop>`),
      });
      const p = await previewOk(cid, headers, zip);
      const cut = `詳解：${'字'.repeat(1995)}…`;
      expect(p.rows[0]).toMatchObject({ teacher_note: cut, errors: [], warnings: [{ code: 'noteCut', detail: `詳解：${text}` }] });
      expect((await request('POST', `/courses/${cid}/question-imports?status=draft`, headers, zip, 'application/zip')).status).toBe(201);
      const list = await (await request('GET', `/courses/${cid}/activities`, headers)).json<{ results: { id: string }[] }>();
      const a = await (await request('GET', `/activities/${list.results[0]?.id}`, headers)).json<{ items: object[] }>();
      expect(a.items[0]).toMatchObject({ teacher_note: cut });
    });

    it('is only reported for a question set, which has no field for it', async () => {
      const { headers } = await setup();
      const zip = zipSync({ 'WM_qti_items.xml': strToU8(SIX) });
      const res = await request('POST', '/me/question-sets/preview', headers, zip, 'application/zip');
      expect(res.status).toBe(200);
      const p = await res.json<Preview>();
      expect(p.rows[3]?.warnings).toEqual([{ code: 'noteDropped', detail: '答案：(1) 巴黎 (2) 倫敦' }]);
      expect(p.rows[1]?.warnings).toEqual([]);
      expect(JSON.stringify(p)).not.toContain('teacher_note');
    });
  });
});

describe('QTI 1.2 scoring conditions and hostile text', () => {
  const when = (values: string[], points: string, action = 'Set') =>
    `<respcondition><conditionvar>${values.map((v) => `<varequal respident="RESPONSE">${v}</varequal>`).join('')}</conditionvar>
      <setvar action="${action}">${points}</setvar></respcondition>`;
  const bank = (cardinality: string, ...conditions: string[]) =>
    strToU8(`<questestinterop><item ident="x" title="t"><presentation>${mat('Q')}
      <response_lid ident="RESPONSE" rcardinality="${cardinality}"><render_choice>${label('1', 'a')}${label('2', 'b')}${label('3', 'c')}
      </render_choice></response_lid></presentation>${outcomes}${conditions.join('')}</resprocessing></item></questestinterop>`);
  const keys = (bytes: Uint8Array) => {
    const q = readQti(bytes).questions[0];
    expect(q?.errors).toEqual([]);
    return q?.options.map((o) => o.is_correct);
  };

  it('keys a single-answer item on the highest points, not on partial credit', () => {
    expect(keys(bank('Single', when(['1'], '0.5'), when(['2'], '1')))).toEqual([false, true, false]);
  });

  it('never takes a subtracting condition as the key', () => {
    expect(keys(bank('Single', when(['1'], '1', 'Subtract'), when(['3'], '1')))).toEqual([false, false, true]);
    expect(keys(bank('Single', when(['1'], '1', 'Subtract')))).toEqual([false, false, false]);
    expect(keys(bank('Multiple', when(['1'], '1', 'Add'), when(['2'], '1', 'subtract')))).toEqual([true, false, false]);
  });

  it('keeps every scoring answer of a multi-answer item', () => {
    expect(keys(bank('Multiple', when(['1'], '0.3', 'Add'), when(['2'], '0.7', 'Add')))).toEqual([true, true, false]);
    expect(keys(bank('Multiple', when(['1', '3'], '1')))).toEqual([true, false, true]);
  });

  it('reads blanks and markup that never close in linear time', () => {
    const fill = (title: string, text: string) =>
      strToU8(`<questestinterop><item ident="x" title="${title}"><presentation>${mat(text)}<response_str ident="FIB01"/>
        </presentation></item></questestinterop>`);
    expect(readQti(fill('a ((b)) c ((d', 'x ((y)) z ((')).questions[0]).toMatchObject({
      prompt: 'x ＿＿ z ((＿＿',
      note: '答案：b',
    });
    const t0 = performance.now();
    readQti(fill('('.repeat(200_000), 'x'));
    readQti(fill('&lt;img '.repeat(50_000), 'x'));
    expect(performance.now() - t0).toBeLessThan(1000);
  });
});
