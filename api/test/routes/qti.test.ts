import { d1 } from '../pg';
/**
 * QTI interchange (P1-3, SDD §22.56): import of a QTI 3.0 package (the five types, pictures, what cannot be carried
 * over), the untrusted-input guards (DTD, zip bomb, references leaving the package, fake pictures, markup), and the
 * export, which must import back the same. The fixtures are hand-written after the QTI 3.0 spec; none of them is a
 * file exported by another product.
 */
import { describe, expect, it } from 'vitest';
import { env } from 'cloudflare:workers';
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { strFromU8, strToU8, unzipSync, zipSync } from 'fflate';
import { app } from '../../src/app';
import { POLICY } from '../../src/lib/policy';
import { parseXml, XmlError } from '../../src/lib/xml';
import { readQti, resolvePath } from '../../src/services/activities/qti/read';
import { API, errCode, testEnv } from '../helpers/app';
import { bearer, createCourse, createUser } from '../helpers/fixtures';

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

const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 73, 72, 68, 82, 1, 2, 3, 4]);

interface Row {
  row: number;
  type: string | null;
  prompt: string;
  options: { label: string; is_correct: boolean; has_image: boolean }[];
  has_image: boolean;
  errors: { field: string; message: string; detail?: string }[];
  warnings: { code: string; detail?: string }[];
}
interface Preview {
  format: string;
  total: number;
  valid_count: number;
  error_count: number;
  rows: Row[];
}

const NS = 'xmlns="http://www.imsglobal.org/xsd/imsqtiasi_v3p0"';
const item = (body: string, declaration = '', title = 'T') =>
  `<?xml version="1.0" encoding="UTF-8"?>
<qti-assessment-item ${NS} identifier="x" title="${title}">${declaration}<qti-item-body>${body}</qti-item-body></qti-assessment-item>`;
const key = (cardinality: string, ...values: string[]) =>
  `<qti-response-declaration identifier="RESPONSE" cardinality="${cardinality}" base-type="identifier"><qti-correct-response>${values
    .map((v) => `<qti-value>${v}</qti-value>`)
    .join('')}</qti-correct-response></qti-response-declaration>`;
const choices = (max: number, ...labels: string[]) =>
  `<qti-choice-interaction response-identifier="RESPONSE" max-choices="${max}">${labels
    .map((l, i) => `<qti-simple-choice identifier="C${i + 1}">${l}</qti-simple-choice>`)
    .join('')}</qti-choice-interaction>`;

function pack(items: string[], extra: Record<string, Uint8Array> = {}): Uint8Array {
  const files: Record<string, Uint8Array> = { ...extra };
  const resources = items.map((xml, i) => {
    files[`items/q${i + 1}.xml`] = strToU8(xml);
    return `<resource identifier="r${i}" type="imsqti_item_xmlv3p0" href="items/q${i + 1}.xml"><file href="items/q${i + 1}.xml"/></resource>`;
  });
  files['imsmanifest.xml'] = strToU8(
    `<?xml version="1.0"?><manifest identifier="m"><resources>${resources.join('')}</resources></manifest>`,
  );
  return zipSync(files);
}

const preview = async (cid: string, headers: Record<string, string>, body: Uint8Array, type = 'application/zip') =>
  request('POST', `/courses/${cid}/question-imports/preview`, headers, body, type);

async function previewOk(cid: string, headers: Record<string, string>, body: Uint8Array): Promise<Preview> {
  const res = await preview(cid, headers, body);
  expect(res.status).toBe(200);
  return res.json<Preview>();
}

const FIVE = [
  // single choice, with a picture in the question and a script that must not survive
  item(
    `<p>Which is <b>2<sup>3</sup></b>?</p><script>alert(1)</script><p><img src="../media/a.png" alt="figure"/></p>${choices(1, '6', '8 &amp; no more')}`,
    key('single', 'C2'),
  ),
  // multiple choice
  item(
    `<qti-choice-interaction response-identifier="RESPONSE" max-choices="0"><qti-prompt>Primes?</qti-prompt>
      <qti-simple-choice identifier="a">2</qti-simple-choice><qti-simple-choice identifier="b">3</qti-simple-choice>
      <qti-simple-choice identifier="c">4</qti-simple-choice></qti-choice-interaction>`,
    key('multiple', 'a', 'b'),
  ),
  // true / false, one option being a picture only
  item(`<p>The sky is blue.</p>${choices(1, 'True', '<img src="../media/a.png" alt=""/>')}`, key('single', 'C1')),
  // fill in the blank
  item(
    '<p>The capital of France is <qti-text-entry-interaction response-identifier="RESPONSE"/>.</p>',
    '<qti-response-declaration identifier="RESPONSE" cardinality="single" base-type="string"><qti-correct-response><qti-value>Paris</qti-value></qti-correct-response></qti-response-declaration>',
  ),
  // short answer with TeX inside MathML
  item(`<p>Explain <math><semantics><mi>x</mi><annotation encoding="application/x-tex">x^2</annotation></semantics></math>.</p>
      <qti-extended-text-interaction response-identifier="RESPONSE"/>`),
];

describe('QTI import', () => {
  it('imports the five question types with their pictures', async () => {
    const { cid, headers } = await setup();
    const zip = pack(FIVE, { 'media/a.png': PNG });
    const p = await previewOk(cid, headers, zip);
    expect(p).toMatchObject({ format: 'qti', total: 5, valid_count: 5, error_count: 0 });
    expect(p.rows.map((r) => r.type)).toEqual(['single', 'multi', 'single', 'text', 'text']);
    expect(p.rows[0]).toMatchObject({ prompt: 'Which is 2^3?', has_image: true });
    expect(p.rows[0]?.options.map((o) => [o.label, o.is_correct])).toEqual([
      ['6', false],
      ['8 & no more', true],
    ]);
    expect(p.rows[1]?.prompt).toBe('Primes?');
    expect(p.rows[1]?.options.map((o) => o.is_correct)).toEqual([true, true, false]);
    expect(p.rows[2]?.options[1]).toMatchObject({ label: 'B', has_image: true });
    expect(p.rows[3]?.prompt).toBe('The capital of France is ____.');
    expect(p.rows[3]?.warnings).toEqual([{ code: 'textKeyDropped', detail: 'Paris' }]);
    expect(p.rows[4]?.prompt).toBe('Explain \\(x^2\\).');
    // nothing is written by a preview
    expect(await d1.prepare('SELECT COUNT(*) AS n FROM files WHERE course_id = ?').bind(cid).first('n')).toBe(0);

    const res = await request('POST', `/courses/${cid}/question-imports?status=draft`, headers, zip, 'application/zip');
    expect(res.status).toBe(201);
    expect(await res.json()).toEqual({ created: 5, folders_created: 0, status: 'draft', skipped: 0 });
    const items = await d1
      .prepare(`SELECT i.type, i.media_file_id FROM activity_items i JOIN activities a ON a.id = i.activity_id WHERE a.course_id = ?`)
      .bind(cid)
      .all<{ type: string; media_file_id: string | null }>();
    expect(items.results).toHaveLength(5);
    const files = await d1
      .prepare('SELECT purpose, status, content_type, r2_key FROM files WHERE course_id = ? ORDER BY purpose')
      .bind(cid)
      .all<{ purpose: string; status: string; content_type: string; r2_key: string }>();
    expect(files.results.map((f) => [f.purpose, f.status, f.content_type])).toEqual([
      ['item_media', 'committed', 'image/png'],
      ['option_media', 'committed', 'image/png'],
    ]);
    for (const f of files.results) expect((await env.UNICOU_R2_FILES.head(f.r2_key))?.size).toBe(PNG.byteLength);
  });

  it('an import over the cap is refused before its pictures are stored (SDD §22.73)', async () => {
    const { cid, headers } = await setup();
    const policy = POLICY as unknown as { COURSE_ACTIVITIES_MAX: number };
    const saved = policy.COURSE_ACTIVITIES_MAX;
    policy.COURSE_ACTIVITIES_MAX = 4;
    try {
      const zip = pack(FIVE, { 'media/a.png': PNG });
      const res = await request('POST', `/courses/${cid}/question-imports?status=draft`, headers, zip, 'application/zip');
      expect(await res.json()).toEqual({ error: { code: 'common.errLimitReached', what: 'activities', max: 4 } });
    } finally {
      policy.COURSE_ACTIVITIES_MAX = saved;
    }
    expect(await d1.prepare('SELECT COUNT(*) AS n FROM files WHERE course_id = ?').bind(cid).first('n')).toBe(0);
  });

  it('reports what it cannot import, and imports the rest only when asked to', async () => {
    const { cid, headers } = await setup();
    const zip = pack([
      item('<p>Fine?</p><qti-extended-text-interaction response-identifier="RESPONSE"/>'),
      item('<p>Match them.</p><qti-match-interaction response-identifier="RESPONSE"/>'),
      item('<p>Two <qti-text-entry-interaction/> blanks <qti-text-entry-interaction/></p>'),
      item('<p>What is <math><msup><mi>x</mi><mn>2</mn></msup></math>?</p><qti-extended-text-interaction/>'),
      '<not-closed',
    ]);
    const p = await previewOk(cid, headers, zip);
    expect(p).toMatchObject({ total: 5, valid_count: 1, error_count: 4 });
    expect(p.rows.map((r) => r.errors[0]?.message)).toEqual([
      undefined,
      'qimport.validation.qtiUnsupportedType',
      'qimport.validation.qtiMultipleInteractions',
      'qimport.validation.qtiFormula',
      'qimport.validation.qtiUnreadableItem',
    ]);
    expect(p.rows[1]?.errors[0]?.detail).toBe('qti-match-interaction');

    const refused = await request('POST', `/courses/${cid}/question-imports`, headers, zip, 'application/zip');
    expect(await errCode(refused)).toBe('qimport.errInvalidRows');
    const keyed = { ...headers, 'Idempotency-Key': crypto.randomUUID() };
    const res = await request('POST', `/courses/${cid}/question-imports?skip_invalid=1`, keyed, zip, 'application/zip');
    expect(await res.json()).toMatchObject({ created: 1, skipped: 4 });
    // The same key without skipping is another request, not a replay of the partial import.
    const other = await request('POST', `/courses/${cid}/question-imports`, keyed, zip, 'application/zip');
    expect(await errCode(other)).toBe('common.errIdempotencyMismatch');
  });

  it('reads a single item file in the QTI 2.1 spelling', async () => {
    const { cid, headers } = await setup();
    const xml = `<assessmentItem identifier="x" title="t"><responseDeclaration identifier="RESPONSE" cardinality="single">
      <correctResponse><value>B</value></correctResponse></responseDeclaration><itemBody><choiceInteraction responseIdentifier="RESPONSE" maxChoices="1">
      <prompt>Pick</prompt><simpleChoice identifier="A">a</simpleChoice><simpleChoice identifier="B">b</simpleChoice></choiceInteraction></itemBody></assessmentItem>`;
    const res = await preview(cid, headers, strToU8(xml), 'application/xml');
    const p = await res.json<Preview>();
    expect(p.rows[0]).toMatchObject({ type: 'single', prompt: 'Pick', errors: [] });
    expect(p.rows[0]?.options.map((o) => o.is_correct)).toEqual([false, true]);
  });

  it('refuses a DTD, so no entity is ever expanded or fetched', async () => {
    const { cid, headers } = await setup();
    const xxe = `<?xml version="1.0"?><!DOCTYPE x [<!ENTITY secret SYSTEM "file:///etc/passwd">]>
<qti-assessment-item ${NS}><qti-item-body><p>&secret;</p><qti-extended-text-interaction/></qti-item-body></qti-assessment-item>`;
    expect(await errCode(await preview(cid, headers, strToU8(xxe), 'application/xml'))).toBe('qimport.errUnreadable');
    const p = await previewOk(cid, headers, pack([xxe]));
    expect(p.rows[0]?.errors[0]?.message).toBe('qimport.validation.qtiUnreadableItem');
    expect(() => parseXml('<!DOCTYPE lolz [<!ENTITY lol "lol">]><a/>')).toThrow(XmlError);
    expect(() => parseXml(`${'<a>'.repeat(100)}${'</a>'.repeat(100)}`)).toThrow(XmlError);
    expect(() => parseXml(`<a>${'<b/>'.repeat(30_000)}</a>`)).toThrow(XmlError);
  });

  it('refuses a package that is too big once unpacked', async () => {
    const { cid, headers } = await setup();
    // A few KB that would inflate past the per-file cap.
    const bomb = zipSync({ 'items/big.xml': new Uint8Array(POLICY.QTI_XML_MAX_BYTES + 1) });
    expect(bomb.byteLength).toBeLessThan(10_000);
    expect(await errCode(await preview(cid, headers, bomb))).toBe('qimport.errTooLarge');
    const many: Record<string, Uint8Array> = {};
    for (let i = 0; i <= POLICY.QTI_ZIP_ENTRIES_MAX; i++) many[`f${i}`] = new Uint8Array(0);
    expect(await errCode(await preview(cid, headers, zipSync(many)))).toBe('qimport.errTooLarge');
    const images: Record<string, Uint8Array> = {};
    for (let i = 0; i < 5; i++) images[`m/${i}.png`] = new Uint8Array(POLICY.QTI_UNZIPPED_MAX_BYTES / 4);
    expect(await errCode(await preview(cid, headers, zipSync(images)))).toBe('qimport.errTooLarge');
    expect(await errCode(await preview(cid, headers, new Uint8Array(POLICY.QTI_IMPORT_BODY_MAX + 1)))).toBe('common.errPayloadTooLarge');
  });

  it('never follows a reference out of the package, and only takes real pictures', async () => {
    expect(resolvePath('items', '../media/a.png')).toBe('media/a.png');
    for (const bad of ['../../a.png', '/etc/passwd', 'http://evil.test/a.png', 'data:image/png;base64,AA', '..\\a.png', '%2e%2e/%2e%2e/a'])
      expect(resolvePath('items', bad), bad).toBeNull();

    const { cid, headers } = await setup();
    const p = await previewOk(
      cid,
      headers,
      pack(
        [
          item(`<p>Look <img src="http://169.254.169.254/latest"/><img src="../../../x.png"/><img src="../media/fake.png"/>
            <img src="../media/pic.svg"/></p><qti-extended-text-interaction/>`),
        ],
        { 'media/fake.png': strToU8('<html>not a picture</html>'), 'media/pic.svg': strToU8('<svg/>') },
      ),
    );
    expect(p.rows[0]).toMatchObject({ has_image: false, errors: [] });
    expect(p.rows[0]?.warnings.map((w) => w.code)).toEqual(['imageDropped', 'imageDropped', 'imageDropped', 'imageDropped']);
  });

  it('stays quick on markup built to be slow to flatten', async () => {
    const { cid, headers } = await setup();
    const spaces = `<pre>${' '.repeat(200_000)}x</pre>${'<br/>'.repeat(10_000)}`;
    const p = await previewOk(cid, headers, pack([item(`${spaces}<qti-extended-text-interaction/>`)]));
    expect(p.rows[0]?.errors.map((e) => e.message)).toContain('qimport.validation.promptTooLong');
  });

  it('reports an empty QTI 1.x item as one invalid row, and says when a package holds no items', async () => {
    const { cid, headers } = await setup();
    const old = zipSync({ 'quiz.xml': strToU8('<questestinterop><item/></questestinterop>') });
    const p = await previewOk(cid, headers, old);
    expect(p.total).toBe(1);
    expect(p.error_count).toBe(1);
    expect(await errCode(await preview(cid, headers, zipSync({ 'readme.xml': strToU8('<a/>') })))).toBe('qimport.errEmpty');
  });
});

describe('QTI fill-in answers (SDD §22.56.1)', () => {
  const blank = '<p>x <qti-text-entry-interaction response-identifier="RESPONSE"/> y</p>';
  const declare = (inner: string, cardinality = 'single') =>
    `<qti-response-declaration identifier="RESPONSE" cardinality="${cardinality}" base-type="string">${inner}</qti-response-declaration>`;
  const correct = (...v: string[]) =>
    `<qti-correct-response>${v.map((x) => `<qti-value>${x}</qti-value>`).join('')}</qti-correct-response>`;
  const mapping = (...e: [string, number, boolean?][]) =>
    `<qti-mapping default-value="0">${e
      .map(([k, p, cs]) => `<qti-map-entry map-key="${k}" mapped-value="${p}"${cs ? ' case-sensitive="true"' : ''}/>`)
      .join('')}</qti-mapping>`;
  const read = (declaration: string, body = blank) => {
    const [q] = readQti(pack([item(body, declaration)])).questions;
    return { answers: q?.answers, dropped: q?.warnings.find((w) => w.code === 'textKeyDropped')?.detail };
  };

  it('keeps several accepted answers, and leaves out what a key cannot hold', () => {
    expect(read(declare(correct('Paris') + mapping(['Paris', 2], ['paris city', 2], ['Pari', 1], ['no', 0])))).toEqual({
      answers: ['Paris', 'paris city'],
      dropped: 'Pari',
    });
    // Case matters for one spelling; it means nothing for text without letter case.
    expect(read(declare(mapping(['CO', 1, true], ['台北', 1, true], ['taipei', 1])))).toEqual({
      answers: ['台北', 'taipei'],
      dropped: 'CO',
    });
    expect(read(declare(correct('a', 'b'), 'multiple'))).toEqual({ answers: [], dropped: 'a / b' });
    const many = Array.from({ length: 21 }, (_, i) => `v${i}`);
    expect(read(declare(mapping(...many.map((v): [string, number] => [v, 1])))).answers).toEqual([]);
    // A model answer of a free text is no key.
    expect(read(declare(correct('Because.')), '<p>Why?</p><qti-extended-text-interaction response-identifier="RESPONSE"/>')).toEqual({
      answers: [],
      dropped: 'Because.',
    });
  });

  it('a question set keeps them, a course reports them', async () => {
    const zip = pack([item(blank, declare(correct('Paris') + mapping(['Paris', 1], ['巴黎', 1])))]);
    const { cid, headers } = await setup();
    expect((await previewOk(cid, headers, zip)).rows[0]?.warnings).toEqual([{ code: 'textKeyDropped', detail: 'Paris / 巴黎' }]);
    const saved = await request('POST', '/me/question-sets?title=fill', headers, zip, 'application/zip');
    expect(saved.status, await saved.clone().text()).toBe(201);
    const { id } = await saved.json<{ id: string }>();
    const cut = pack([item(blank, declare(mapping(['CO', 1, true], ['ok', 1])))]);
    const shown = await request('POST', '/me/question-sets/preview', headers, cut, 'application/zip');
    expect((await shown.json<Preview>()).rows[0]?.warnings).toEqual([{ code: 'textKeyUnsupported', detail: 'CO' }]);
    const set = await (await request('GET', `/me/question-sets/${id}`, headers)).json<{ items: { correct_text: string | null }[] }>();
    expect(set.items[0]?.correct_text).toBe('Paris\n巴黎');
  });
});

describe('QTI export', () => {
  it('imports back what it exported', async () => {
    const a = await setup();
    const imported = await request(
      'POST',
      `/courses/${a.cid}/question-imports`,
      a.headers,
      pack(FIVE, { 'media/a.png': PNG }),
      'application/zip',
    );
    expect(imported.status).toBe(201);
    const before = await previewOk(a.cid, a.headers, pack(FIVE, { 'media/a.png': PNG }));

    const res = await request('GET', `/courses/${a.cid}/question-exports/qti`, a.headers);
    expect(res.status).toBe(200);
    expect(res.headers.get('X-UniCou-Exported')).toBe('5');
    expect(res.headers.get('X-UniCou-Skipped')).toBe('0');
    const zip = new Uint8Array(await res.arrayBuffer());
    const entries = unzipSync(zip);
    expect(strFromU8(entries['imsmanifest.xml'] as Uint8Array)).toContain('imsqti_item_xmlv3p0');
    expect(Object.keys(entries).filter((n) => n.startsWith('media/'))).toHaveLength(2);

    const b = await setup();
    const after = await previewOk(b.cid, b.headers, zip);
    const shape = (p: Preview) =>
      p.rows
        .map((r) => ({ type: r.type, prompt: r.prompt, has_image: r.has_image, options: r.options }))
        .sort((x, y) => x.prompt.localeCompare(y.prompt));
    expect(after.error_count).toBe(0);
    expect(shape(after)).toEqual(shape(before));
  });

  it('keeps an exam text key and code layout, and lists what QTI does not cover', async () => {
    const { cid, headers } = await setup();
    const create = (body: unknown) =>
      request('POST', `/courses/${cid}/activities`, headers, strToU8(JSON.stringify(body)), 'application/json');
    expect(
      (
        await create({
          kind: 'exam',
          title: 'Midterm',
          status: 'draft',
          items: [
            { type: 'text', prompt: 'for x in y:\n    <print> "x"', correct_text: 'loop\nfor loop' },
            { type: 'image', prompt: 'Upload a sketch' },
          ],
        })
      ).status,
    ).toBe(201);
    const res = await request('GET', `/courses/${cid}/question-exports/qti`, headers);
    expect(res.headers.get('X-UniCou-Skipped')).toBe('1');
    const zip = new Uint8Array(await res.arrayBuffer());
    expect(strFromU8(unzipSync(zip)['export-report.txt'] as Uint8Array)).toContain('Upload a sketch');
    const p = await previewOk(cid, headers, zip);
    expect(p.rows).toHaveLength(1);
    expect(p.rows[0]?.prompt).toBe('for x in y:\n    <print> "x"');
    expect(p.rows[0]?.warnings).toEqual([{ code: 'textKeyDropped', detail: 'loop / for loop' }]);
    // The answers come back as they left (a set keeps them).
    expect(readQti(zip).questions[0]?.answers).toEqual(['loop', 'for loop']);
  });

  it('says so when there is nothing to export', async () => {
    const { cid, headers } = await setup();
    expect(await errCode(await request('GET', `/courses/${cid}/question-exports/qti`, headers))).toBe('qimport.errNothingToExport');
  });
});

describe('QTI import of damaged or hostile files', () => {
  const single = (mapping: [string, number][]) =>
    item(
      `<p>Pick</p>${choices(1, 'a', 'b', 'c')}`,
      `<qti-response-declaration identifier="RESPONSE" cardinality="single" base-type="identifier"><qti-mapping>${mapping
        .map(([k, v]) => `<qti-map-entry map-key="${k}" mapped-value="${v}"/>`)
        .join('')}</qti-mapping></qti-response-declaration>`,
    );
  const keys = (q: { options: { is_correct: boolean }[] } | undefined) => q?.options.map((o) => o.is_correct);

  it('takes the highest mapped value as the key of a single choice, and refuses a tie', () => {
    const { questions } = readQti(
      pack([
        single([
          ['C1', 0.5],
          ['C2', 1],
        ]),
        single([
          ['C1', 1],
          ['C3', 1],
        ]),
      ]),
    );
    expect(keys(questions[0])).toEqual([false, true, false]);
    expect(questions[0]?.errors).toEqual([]);
    expect(questions[1]?.errors).toContainEqual({ field: 'correct', message: 'qimport.validation.singleOneCorrect' });
  });

  it('lists an XML file it cannot read in a zip without a manifest, leaving macOS leftovers and other XML alone', () => {
    const good = strToU8(item('<p>Q</p><qti-extended-text-interaction/>'));
    const { questions } = readQti(
      zipSync({
        'a.xml': good,
        'b.xml': strToU8('<not-closed'),
        'other.xml': strToU8('<settings/>'),
        '__MACOSX/._a.xml': new Uint8Array([0, 5, 22, 7]),
        'sub/._a.xml': new Uint8Array([0, 5, 22, 7]),
      }),
    );
    expect(questions.map((q) => [q.source, q.errors[0]?.message])).toEqual([
      ['a.xml', undefined],
      ['b.xml', 'qimport.validation.qtiUnreadableItem'],
    ]);
  });

  it('applies the XML size cap to a bare XML upload', async () => {
    const { cid, headers } = await setup();
    const xml = strToU8(item(`<p>${' '.repeat(POLICY.QTI_XML_MAX_BYTES)}</p><qti-extended-text-interaction/>`));
    expect(await errCode(await preview(cid, headers, xml, 'application/xml'))).toBe('qimport.errTooLarge');
  });

  it('creates no chapter for a question that is skipped', async () => {
    const { cid, headers } = await setup();
    const one = (ident: string, chapter: number, body: string) =>
      `<item ident="${ident}" title="t"><class><chapter>${chapter}</chapter></class>${body}</item>`;
    const essay =
      '<presentation><material><mattext>Why?</mattext></material><response_str ident="FIB91"><render_fib prompt="Box"/></response_str></presentation>';
    const xml = strToU8(`<questestinterop>${one('a', 1, essay)}${one('b', 2, '')}</questestinterop>`);
    const p = await previewOk(cid, headers, zipSync({ 'bank.xml': xml }));
    expect(p).toMatchObject({ valid_count: 1, error_count: 1, new_folders: [expect.stringContaining('1')] });
    const res = await request('POST', `/courses/${cid}/question-imports?skip_invalid=1`, headers, xml, 'application/xml');
    expect(await res.json()).toMatchObject({ created: 1, folders_created: 1, skipped: 1 });
    expect(await d1.prepare('SELECT COUNT(*) AS n FROM folders WHERE course_id = ?').bind(cid).first('n')).toBe(1);
  });
});
