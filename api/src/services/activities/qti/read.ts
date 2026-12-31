/**
 * QTI import (P1-3, SDD §22.56.1): a QTI 3.0 content package (zip with imsmanifest.xml), a zip of item files, or one
 * item XML → questions of the three types UniCou can store, plus their pictures. The 2.x element names
 * (`choiceInteraction`) are read the same way as the 3.0 ones (`qti-choice-interaction`). IMS QTI v1.2 in the
 * Wisdom Master shape (`questestinterop`, docs/09 §14) is read too: its six types map onto the same three
 * (true/false → two-option single, fill-in/essay → text, matching → one single per left item), and the
 * `wm:class` / `wm:hardlevel` extensions become a folder name and tags.
 *
 * The upload is untrusted: the zip is inflated in memory only, under caps on entries and sizes; references are
 * resolved inside the zip and never fetched; XML goes through lib/xml (no DTD); markup becomes plain text.
 * Whatever cannot be carried over is reported on its question (`errors`: the question is not imported;
 * `warnings`: it is imported without that part).
 */
import { unzipSync } from 'fflate';
import { AppError } from '../../../lib/errors';
import { localized, type UiLocale } from '../../../lib/localeText';
import { sniff } from '../../../lib/media';
import { POLICY } from '../../../lib/policy';
import { decodeEntities, parseXml, XmlError, type XmlElement, type XmlNode } from '../../../lib/xml';
import { isZip } from '../../../lib/xlsxRead';

export interface ImportNote {
  code: string;
  detail?: string;
}

export interface QtiQuestion {
  /** 1-based position in the package. */
  row: number;
  /** The item's file inside the package ('' for a single XML upload). */
  source: string;
  type: 'single' | 'multi' | 'text' | null;
  prompt: string;
  options: { label: string; is_correct: boolean; image: string | null }[];
  /** Accepted answers of a fill-in, those UniCou can grade with (SDD §22.56.1); the others are in `warnings`. */
  answers: string[];
  image: string | null;
  /** Folder the question is filed under (QTI 1.2 `wm:class`); null when the source names none. */
  folder: string | null;
  /** Source metadata kept as tags (QTI 1.2 `wm:class` / `wm:hardlevel`, matching groups). */
  tags: string[];
  errors: { field: string; message: string; detail?: string }[];
  warnings: ImportNote[];
}

export interface QtiImage {
  bytes: Uint8Array;
  type: string;
}

export interface QtiPackage {
  questions: QtiQuestion[];
  /** Every picture a question refers to, by its path inside the zip. */
  images: Map<string, QtiImage>;
}

const OPTION_MAX_CHARS = 500;
const IMAGE_NAME = /\.(jpe?g|png|webp|hei[cf])$/i;
const XML_NAME = /\.(xml|qti)$/i;
/** What macOS adds beside the files of a zip it makes. */
const MAC_LEFTOVER = /(^|\/)(__MACOSX\/|\._[^/]*$)/;

// ── zip ─────────────────────────────────────────────────
function unzip(bytes: Uint8Array): Map<string, Uint8Array> {
  let entries = 0;
  let total = 0;
  let xmlTotal = 0;
  const tooLarge = () => new AppError('qimport.errTooLarge');
  try {
    const out = unzipSync(bytes, {
      filter: (f) => {
        if (++entries > POLICY.QTI_ZIP_ENTRIES_MAX) throw tooLarge();
        const xml = XML_NAME.test(f.name);
        if (!xml && !IMAGE_NAME.test(f.name)) return false;
        // A stored entry is copied by its compressed size, a deflated one inflated into its declared size.
        const size = Math.max(f.size, f.originalSize);
        if (xml) {
          xmlTotal += size;
          if (size > POLICY.QTI_XML_MAX_BYTES || xmlTotal > POLICY.QTI_XML_TOTAL_MAX_BYTES) throw tooLarge();
        } else if (size > POLICY.IMAGE_MAX_BYTES) return false; // reported as a missing picture on its question
        total += size;
        if (total > POLICY.QTI_UNZIPPED_MAX_BYTES) throw tooLarge();
        return true;
      },
    });
    return new Map(Object.entries(out));
  } catch (e) {
    if (e instanceof AppError) throw e;
    throw new AppError('qimport.errUnreadable');
  }
}

/** `ref` as written in `baseDir`'s file → a path inside the zip; null for URLs and anything leaving the package. */
export function resolvePath(baseDir: string, ref: string): string | null {
  let path: string;
  try {
    path = decodeURIComponent(ref.split(/[?#]/)[0] ?? '');
  } catch {
    return null;
  }
  if (path === '' || path.startsWith('/') || path.includes('\\') || path.includes('\u0000') || /^[a-z][a-z0-9+.-]*:/i.test(path))
    return null;
  const out: string[] = [];
  for (const part of `${baseDir}/${path}`.split('/')) {
    if (part === '' || part === '.') continue;
    if (part === '..') {
      if (out.pop() === undefined) return null;
    } else out.push(part);
  }
  return out.join('/');
}

const dirOf = (path: string) => path.slice(0, Math.max(path.lastIndexOf('/'), 0));

// ── XML helpers ─────────────────────────────────────────
/** `qti-choice-interaction` and `choiceInteraction` → `choiceinteraction`. lib/xml already strips a namespace
 * prefix (`wm:hardlevel` → `hardlevel`); strip again so a prefixed name is read the same way. */
const tag = (e: XmlElement) =>
  e.name
    .toLowerCase()
    .replace(/^[^:]*:/, '')
    .replace(/^qti-/, '')
    .replaceAll('-', '');
const elementsOf = (e: XmlElement): XmlElement[] => e.children.filter((c): c is XmlElement => typeof c !== 'string');
const children = (e: XmlElement, name: string) => elementsOf(e).filter((c) => tag(c) === name);
const child = (e: XmlElement, name: string) => children(e, name)[0];
function* descendants(e: XmlElement): Generator<XmlElement> {
  for (const c of elementsOf(e)) {
    yield c;
    yield* descendants(c);
  }
}
/** An attribute by its name without dashes and case (`max-choices` = `maxChoices`). */
function attr(e: XmlElement, name: string): string | undefined {
  for (const [k, v] of e.attrs) if (k.toLowerCase().replaceAll('-', '') === name) return v;
  return undefined;
}
const rawText = (n: XmlNode): string => (typeof n === 'string' ? n : n.children.map(rawText).join(''));

// ── markup → plain text ─────────────────────────────────
const SKIP = new Set([
  'script',
  'style',
  'stylesheet',
  'templateblock',
  'templateinline',
  'companionmaterialsinfo',
  'cataloginfo',
  // Wisdom Master metadata (QTI 1.2): read as folder/tags, never as question text.
  'hardlevel',
  'refurl',
]);
const FEEDBACK = new Set(['feedbackinline', 'feedbackblock', 'modalfeedback', 'rubricblock']);
const MEDIA = new Set(['object', 'audio', 'video', 'iframe', 'embed', 'svg', 'mediainteraction']);
const BLOCK = new Set([
  'p',
  'div',
  'li',
  'ul',
  'ol',
  'tr',
  'table',
  'pre',
  'blockquote',
  'figure',
  'figcaption',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'dt',
  'dd',
  'caption',
]);

/** Past this nothing more is collected: the text is over every limit already (prompt 5000, option 500). */
const TEXT_MAX = POLICY.PROMPT_MAX_CHARS * 2;

/** Without a regex: `/ +$/` rescans every run of spaces in the string. */
function trimSpaces(s: string): string {
  let end = s.length;
  while (end > 0 && s.charCodeAt(end - 1) === 32) end--;
  return s.slice(0, end);
}

class Rendered {
  private out = '';
  images: { src: string; alt: string }[] = [];
  formulaLost = false;
  feedback = false;
  media = false;
  /** Text was left out, so the question must not be imported as if it were whole. */
  overflow = false;

  text(s: string, pre: boolean): void {
    if (this.out.length + s.length > TEXT_MAX) {
      this.overflow = true;
      return;
    }
    if (pre) {
      this.out += s;
      return;
    }
    let t = s.replace(/[ \t\r\n\f]+/g, ' ');
    if (this.out === '' || this.out.endsWith('\n') || this.out.endsWith(' ')) t = t.replace(/^ /, '');
    this.out += t;
  }

  newline(): void {
    this.out = trimSpaces(this.out);
    if (this.out !== '' && !this.out.endsWith('\n')) this.out += '\n';
  }

  lineBreak(): void {
    if (this.out.length < TEXT_MAX) this.out = `${trimSpaces(this.out)}\n`;
    else this.overflow = true;
  }

  value(): string {
    return (
      this.out
        // eslint-disable-next-line no-control-regex
        .replace(/[\x00-\x08\x0b-\x1f\x7f]/g, '')
        .replace(/\n{3,}/g, '\n\n')
        .trim()
    );
  }
}

/** MathML → the TeX it carries, in the delimiters of SDD §22.53.1. Without TeX the formula cannot be kept. */
function renderMath(math: XmlElement, r: Rendered): void {
  for (const a of descendants(math)) {
    if (tag(a) !== 'annotation' || !/tex/i.test(attr(a, 'encoding') ?? '')) continue;
    const tex = rawText(a).trim();
    if (tex === '') continue;
    r.text(attr(math, 'display') === 'block' ? `\\[${tex}\\]` : `\\(${tex}\\)`, false);
    return;
  }
  r.formulaLost = true;
}

function render(node: XmlNode, r: Rendered, onInteraction: (e: XmlElement, parent: XmlElement) => void, parent: XmlElement, pre = false) {
  if (typeof node === 'string') {
    r.text(node, pre);
    return;
  }
  const name = tag(node);
  if (SKIP.has(name)) return;
  if (FEEDBACK.has(name)) {
    r.feedback = true;
    return;
  }
  if (MEDIA.has(name)) {
    r.media = true;
    return;
  }
  if (name.endsWith('interaction')) {
    onInteraction(node, parent);
    return;
  }
  if (name === 'math') {
    renderMath(node, r);
    return;
  }
  if (name === 'img') {
    r.images.push({ src: attr(node, 'src') ?? '', alt: (attr(node, 'alt') ?? '').trim() });
    return;
  }
  if (name === 'br') {
    r.lineBreak();
    return;
  }
  const block = BLOCK.has(name);
  if (block) r.newline();
  // Plain text has no superscript: keep what it means (10^3, x_i).
  if (name === 'sup' || name === 'sub') {
    const t = rawText(node).trim();
    if (t !== '') r.text(`${name === 'sup' ? '^' : '_'}${Array.from(t).length === 1 ? t : `{${t}}`}`, false);
    return;
  }
  for (const c of node.children) render(c, r, onInteraction, node, pre || name === 'pre');
  if (name === 'td' || name === 'th') r.text(' ', false);
  if (block) r.newline();
}

function renderChildren(e: XmlElement, r: Rendered, onInteraction: (i: XmlElement, parent: XmlElement) => void = () => undefined) {
  for (const c of e.children) render(c, r, onInteraction, e);
}

// ── one item ────────────────────────────────────────────
interface ItemContext {
  dir: string;
  files: Map<string, Uint8Array>;
  images: Map<string, QtiImage>;
  /** The importing teacher's locale: generated folder names and true/false labels are stored in it. */
  locale: UiLocale;
}

/** The picture behind `src`, checked by its bytes (the same sniffing as an upload); null = cannot be used. */
function picture(ctx: ItemContext, src: string): string | null {
  const path = resolvePath(ctx.dir, src);
  if (path === null) return null;
  if (ctx.images.has(path)) return path;
  const bytes = ctx.files.get(path);
  if (bytes === undefined || bytes.byteLength > POLICY.IMAGE_MAX_BYTES) return null;
  const type = sniff(bytes);
  if (type === null || !(POLICY.IMAGE_TYPES as readonly string[]).includes(type)) return null;
  ctx.images.set(path, { bytes, type });
  return path;
}

/** The first usable picture; the others are reported. */
function firstPicture(ctx: ItemContext, images: Rendered['images'], warn: (n: ImportNote) => void): string | null {
  let first: string | null = null;
  for (const img of images) {
    const path = picture(ctx, img.src);
    const detail = img.src.startsWith('data:') ? 'data:' : img.src.slice(0, 100);
    if (path === null) warn({ code: 'imageDropped', detail });
    else if (first === null) first = path;
    else warn({ code: 'extraImageDropped', detail });
  }
  return first;
}

const values = (e: XmlElement | undefined) =>
  e === undefined
    ? []
    : children(e, 'value')
        .map((v) => rawText(v).trim())
        .filter((v) => v !== '');

/**
 * Correct responses of a declaration: `<correctResponse>`, else the mapping entries worth points. `best` is the one
 * worth the most, the key of a single choice; a tie gives them all, which the check of a single choice then refuses.
 */
function correctValues(declaration: XmlElement | undefined): { correct: string[]; mapped: string[]; best: string[] } {
  if (declaration === undefined) return { correct: [], mapped: [], best: [] };
  const mapping = child(declaration, 'mapping');
  const scored = (mapping === undefined ? [] : children(mapping, 'mapentry'))
    .map((m) => ({ key: (attr(m, 'mapkey') ?? '').trim(), points: Number(attr(m, 'mappedvalue')) }))
    .filter((e) => e.points > 0 && e.key !== '');
  const top = Math.max(...scored.map((e) => e.points));
  return {
    correct: values(child(declaration, 'correctresponse')),
    mapped: scored.map((e) => e.key),
    best: scored.filter((e) => e.points === top).map((e) => e.key),
  };
}

const letter = (i: number) => String.fromCharCode(65 + (i % 26));

// ── accepted answers of a fill-in ───────────────────────
interface TextAnswer {
  value: string;
  /** What it scores; NaN when the source does not say. */
  points: number;
  caseSensitive: boolean;
}

const cased = (s: string) => s.toLowerCase() !== s.toUpperCase();

/**
 * What a text key (SDD §22.31: one accepted answer per line, letter case ignored) can hold of [answers]. Left out, to be
 * reported: partial credit, an answer whose letter case matters, one spanning lines, and all of them when they are over
 * the limits of a key (a part of them would mark right answers wrong).
 */
function textKey(answers: readonly TextAnswer[]): { kept: string[]; dropped: string[] } {
  const worth = answers.filter((a) => !(a.points <= 0) && a.value.trim() !== '');
  const top = Math.max(0, ...worth.map((a) => a.points).filter((n) => Number.isFinite(n)));
  const fits = (a: TextAnswer) => !(a.points < top) && !/[\r\n]/.test(a.value.trim()) && !(a.caseSensitive && cased(a.value));
  const kept = [...new Set(worth.filter(fits).map((a) => a.value.trim()))];
  const dropped = [...new Set(worth.map((a) => a.value.trim()).filter((v) => !kept.includes(v)))];
  if (kept.length > POLICY.TEXT_KEY_ANSWERS_MAX || kept.join('\n').length > POLICY.TEXT_KEY_MAX_CHARS)
    return { kept: [], dropped: [...kept, ...dropped] };
  return { kept, dropped };
}

/** QTI 2.x / 3.0: `correctResponse` and the `mapping` entries worth the most; an entry says whether case matters. */
function declaredAnswers(declaration: XmlElement | undefined): { kept: string[]; dropped: string[] } {
  if (declaration === undefined) return { kept: [], dropped: [] };
  const mapping = child(declaration, 'mapping');
  const entries: TextAnswer[] = (mapping === undefined ? [] : children(mapping, 'mapentry')).map((m) => ({
    value: (attr(m, 'mapkey') ?? '').trim(),
    points: Number(attr(m, 'mappedvalue')),
    caseSensitive: attr(m, 'casesensitive') === 'true',
  }));
  const correct = values(child(declaration, 'correctresponse'));
  // With no mapping (or none that scores), the correct response says nothing about points.
  const top = Math.max(0, ...entries.map((e) => e.points).filter((n) => Number.isFinite(n))) || NaN;
  const all = [
    ...correct.map((value) => ({ value, points: top, caseSensitive: entries.some((e) => e.value === value && e.caseSensitive) })),
    ...entries.filter((e) => !correct.includes(e.value)),
  ];
  // One box holding several values is not a choice between spellings.
  const several = (attr(declaration, 'cardinality') ?? 'single') !== 'single';
  return several ? { kept: [], dropped: [...new Set(all.map((a) => a.value))] } : textKey(all);
}

export function parseItem(root: XmlElement, row: number, source: string, ctx: ItemContext): QtiQuestion {
  const q: QtiQuestion = {
    row,
    source,
    type: null,
    prompt: '',
    options: [],
    answers: [],
    image: null,
    folder: null,
    tags: [],
    errors: [],
    warnings: [],
  };
  const err = (field: string, message: string, detail?: string) => {
    if (!q.errors.some((e) => e.field === field))
      q.errors.push({ field, message: `qimport.validation.${message}`, ...(detail === undefined ? {} : { detail }) });
  };
  const warn = (n: ImportNote) => {
    if (!q.warnings.some((w) => w.code === n.code && w.detail === n.detail)) q.warnings.push(n);
  };
  const title = (attr(root, 'title') ?? '').trim().slice(0, 200);
  const body = child(root, 'itembody');
  if (tag(root) !== 'assessmentitem' || body === undefined) {
    q.prompt = title;
    err('type', 'qtiUnreadableItem');
    return q;
  }

  const prompt = new Rendered();
  const interactions: XmlElement[] = [];
  renderChildren(body, prompt, (interaction, parent) => {
    interactions.push(interaction);
    const p = child(interaction, 'prompt');
    if (p !== undefined) {
      prompt.newline();
      renderChildren(p, prompt);
      prompt.newline();
    }
    // A blank inside a sentence stays visible; one that stands alone is just the answer box.
    if (tag(interaction) === 'textentryinteraction' && parent.children.some((c) => c !== interaction && rawText(c).trim() !== ''))
      prompt.text('____', false);
  });
  q.prompt = prompt.value();

  const [interaction, second] = interactions;
  const kind = interaction === undefined ? '' : tag(interaction);
  const declarations = children(root, 'responsedeclaration');
  const identifier = interaction === undefined ? undefined : attr(interaction, 'responseidentifier');
  const declaration = declarations.find((d) => attr(d, 'identifier') === identifier) ?? declarations[0];
  const { correct, mapped, best } = correctValues(declaration);
  const rendered: Rendered[] = [prompt];

  if (interaction === undefined) err('type', 'qtiNoInteraction');
  else if (second !== undefined) err('type', 'qtiMultipleInteractions', String(interactions.length));
  else if (kind === 'choiceinteraction') {
    const max = Number(attr(interaction, 'maxchoices') ?? '1');
    const cardinality = declaration === undefined ? undefined : attr(declaration, 'cardinality');
    q.type = cardinality === 'multiple' || (cardinality !== 'single' && max !== 1) ? 'multi' : 'single';
    const keys = new Set(correct.length > 0 ? correct : q.type === 'multi' ? mapped : best);
    const choices = children(interaction, 'simplechoice');
    const known = new Set<string>();
    choices.forEach((c, i) => {
      const id = attr(c, 'identifier') ?? '';
      known.add(id);
      const r = new Rendered();
      renderChildren(c, r);
      rendered.push(r);
      const image = firstPicture(ctx, r.images, warn);
      let label = r.value();
      if (label === '') {
        // An option needs a text: the picture's description, else its letter.
        label = r.images.find((x) => x.alt !== '')?.alt ?? '';
        if (label === '' && image !== null) {
          label = letter(i);
          warn({ code: 'optionLabelAdded', detail: label });
        }
      }
      if (label === '') err('options', 'qtiEmptyOption');
      if (label.length > OPTION_MAX_CHARS) err('options', 'optionTooLong');
      q.options.push({ label, is_correct: keys.has(id), image });
    });
    if ([...keys].some((k) => !known.has(k))) err('correct', 'correctInvalid');
    if (q.options.length < 2) err('options', 'needTwoOptions');
    if (q.options.length > POLICY.OPTIONS_MAX) err('options', 'tooManyOptions');
    if (q.type === 'single' && q.options.filter((o) => o.is_correct).length > 1) err('correct', 'singleOneCorrect');
  } else if (kind === 'textentryinteraction' || kind === 'extendedtextinteraction') {
    q.type = 'text';
    // An extended text's correct response is a model answer, which an exact match cannot grade.
    const { kept, dropped } =
      kind === 'textentryinteraction' ? declaredAnswers(declaration) : { kept: [], dropped: [...new Set([...correct, ...mapped])] };
    q.answers = kept;
    if (dropped.length > 0) warn({ code: 'textKeyDropped', detail: dropped.join(' / ').slice(0, 300) });
  } else err('type', 'qtiUnsupportedType', interaction.name.slice(0, 60));

  q.image = firstPicture(ctx, prompt.images, warn);
  // A question that is only a picture still needs some text.
  if (q.prompt === '') q.prompt = prompt.images.find((x) => x.alt !== '')?.alt ?? '';
  if (q.prompt === '') {
    q.prompt = title;
    if (q.errors.length === 0 && title !== '') warn({ code: 'titleAsPrompt' });
  }
  if (q.prompt === '') err('prompt', 'promptRequired');
  else if (q.prompt.length > POLICY.PROMPT_MAX_CHARS) err('prompt', 'promptTooLong');

  if (prompt.overflow) err('prompt', 'promptTooLong');
  if (rendered.some((r) => r !== prompt && r.overflow)) err('options', 'optionTooLong');
  // Importing a formula as the loose characters of its MathML would change the question.
  if (rendered.some((r) => r.formulaLost)) err('prompt', 'qtiFormula');
  if (rendered.some((r) => r.feedback) || elementsOf(root).some((e) => tag(e) === 'modalfeedback')) warn({ code: 'feedbackDropped' });
  if (rendered.some((r) => r.media)) warn({ code: 'mediaDropped' });
  return q;
}

// ── QTI 1.2 (Wisdom Master shape, docs/09 §14) ──────────
interface Fragment {
  text: string;
  images: Rendered['images'];
  overflow: boolean;
  formulaLost: boolean;
  feedback: boolean;
  media: boolean;
}

/** An HTML fragment that arrived as escaped text (`&lt;b&gt;…`) → plain text; pictures are kept as references. */
function stripHtml(t: string, images: Rendered['images']): string {
  let s = t.replace(/<(script|style)\b[\s\S]*?<\/\1\s*>/gi, ' ');
  s = s.replace(/<img\b[^>]*>/gi, (m) => {
    const src = /src\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/i.exec(m);
    const alt = /alt\s*=\s*(?:"([^"]*)"|'([^']*)')/i.exec(m);
    images.push({ src: src?.[1] ?? src?.[2] ?? src?.[3] ?? '', alt: (alt?.[1] ?? alt?.[2] ?? '').trim() });
    return ' ';
  });
  s = s.replace(/<(sup|sub)\b[^>]*>([\s\S]*?)<\/\1\s*>/gi, (_m, kind: string, inner: string) => {
    const x = inner.replace(/<[^>]+>/g, '').trim();
    return x === '' ? '' : `${kind.toLowerCase() === 'sup' ? '^' : '_'}${Array.from(x).length === 1 ? x : `{${x}}`}`;
  });
  s = s.replace(/<br\b[^>]*>/gi, '\n').replace(/<\/(?:p|div|li|tr|h[1-6]|blockquote|pre)\s*>/gi, '\n');
  s = decodeEntities(s.replace(/<[^>]+>/g, ''));
  return s
    .split('\n')
    .map((l) => l.replace(/[ \t\r\f]+/g, ' ').trim())
    .join('\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

/** `material`/`mattext` (or a label/feedback element): real child markup and escaped HTML both become text. */
function fragment(e: XmlElement): Fragment {
  const r = new Rendered();
  renderChildren(e, r);
  const images = [...r.images];
  let text = r.value();
  if (/<\/?[a-z][^>]*>/i.test(text)) text = stripHtml(text, images);
  const media = r.media || [...descendants(e)].some((d) => tag(d).startsWith('mat') && tag(d) !== 'material' && tag(d) !== 'mattext');
  return { text, images, overflow: r.overflow, formulaLost: r.formulaLost, feedback: r.feedback, media };
}

const labelFragment = (label: XmlElement): Fragment => {
  const material = [...descendants(label)].find((d) => tag(d) === 'material');
  return fragment(material ?? label);
};

interface ConditionValues {
  /** `points`: what the condition scores; NaN when it does not say. */
  equals: { respident: string | undefined; value: string; points?: number; caseSensitive: boolean }[];
  subsets: string[];
}

/** The answers a `respcondition` asserts. A `varequal` under `<not>` asserts the opposite and is left out. */
function conditionValues(condition: XmlElement): ConditionValues {
  const out: ConditionValues = { equals: [], subsets: [] };
  const walk = (e: XmlElement, negated: boolean): void => {
    for (const c of elementsOf(e)) {
      const name = tag(c);
      if (name === 'not') walk(c, true);
      else if (name === 'varequal' && !negated) {
        const value = rawText(c).trim();
        const caseSensitive = (attr(c, 'case') ?? '').toLowerCase() === 'yes';
        if (value !== '') out.equals.push({ respident: attr(c, 'respident'), value, caseSensitive });
      } else if (name === 'varsubset' && !negated) {
        const value = rawText(c).trim();
        if (value !== '') out.subsets.push(value);
      } else walk(c, negated);
    }
  };
  for (const v of children(condition, 'conditionvar')) walk(v, false);
  return out;
}

/**
 * The correct-answer conditions of an item: those marked Correct/AllCorrect (title or feedback link) or scoring
 * points; when nothing is marked, every condition that asserts an answer. Partial-credit and wrong-answer
 * conditions are not the key, and neither is one that takes points away.
 */
function correctValues12(item: XmlElement): ConditionValues {
  const conditions = [...descendants(item)].filter((e) => tag(e) === 'respcondition');
  const scored = conditions.flatMap((c) => {
    const title = attr(c, 'title') ?? '';
    const link = [...descendants(c)].find((d) => tag(d) === 'displayfeedback');
    const linkId = link === undefined ? '' : (attr(link, 'linkrefid') ?? '');
    const setvars = [...descendants(c)].filter((d) => tag(d) === 'setvar');
    const setvar = setvars.find((d) => (attr(d, 'action') ?? '').toLowerCase() !== 'subtract');
    if (setvar === undefined && setvars.length > 0) return [];
    const points = setvar === undefined ? NaN : Number(rawText(setvar).trim());
    const marked =
      (/correct/i.test(title) && !/incorrect/i.test(title)) || (/correct/i.test(linkId) && !/incorrect/i.test(linkId)) || points > 0;
    const { equals, subsets } = conditionValues(c);
    return [{ marked, values: { equals: equals.map((e) => ({ ...e, points })), subsets } }];
  });
  const has = (s: (typeof scored)[number]) => s.values.equals.length > 0 || s.values.subsets.length > 0;
  const chosen = scored.some((s) => s.marked && has(s)) ? scored.filter((s) => s.marked && has(s)) : scored.filter(has);
  return {
    equals: chosen.flatMap((s) => s.values.equals),
    subsets: chosen.flatMap((s) => s.values.subsets),
  };
}

/**
 * `((answer))` → ＿＿, with the answers: what `/\(\(([\s\S]*?)\)\)/g` finds, without its rescan to the end from every
 * `((` that never closes.
 */
function hideBlanks(s: string): { text: string; answers: string[] } {
  let text = '';
  let from = 0;
  const answers: string[] = [];
  for (let start = s.indexOf('(('); start !== -1; start = s.indexOf('((', from)) {
    const end = s.indexOf('))', start + 2);
    if (end === -1) break;
    text += `${s.slice(from, start)}＿＿`;
    answers.push(s.slice(start + 2, end));
    from = end + 2;
  }
  return { text: text + s.slice(from), answers };
}

/** `wm:class` (five numeric levels, 0 = unclassified) and `wm:hardlevel` → folder name and tags (docs/09 §14.8). */
function wmMeta(item: XmlElement, locale: UiLocale): { folder: string | null; tags: string[] } {
  const tags: string[] = [];
  let folder: string | null = null;
  const cls = child(item, 'class') ?? [...descendants(item)].find((e) => tag(e) === 'class');
  if (cls !== undefined) {
    const levels = ['version', 'volume', 'chapter', 'paragraph', 'section'].map((name) => {
      const el = child(cls, name);
      const n = el === undefined ? 0 : Number.parseInt(rawText(el).trim(), 10);
      return Number.isFinite(n) ? n : 0;
    });
    tags.push(`wm-class:${levels.join('-')}`);
    let deepest = -1;
    levels.forEach((n, i) => {
      if (n !== 0) deepest = i;
    });
    if (deepest >= 0)
      folder = localized(locale, `分類 ${levels.slice(0, deepest + 1).join('-')}`, `Category ${levels.slice(0, deepest + 1).join('-')}`);
  }
  const hard = child(item, 'hardlevel') ?? [...descendants(item)].find((e) => tag(e) === 'hardlevel');
  if (hard !== undefined) {
    const n = Number.parseInt(rawText(hard).trim(), 10);
    if (Number.isFinite(n)) tags.push(`wm-hardlevel:${n}`);
  }
  return { folder, tags };
}

/** Explanation / hint / reference URL from `itemfeedback`: UniCou has no field for them, so they are reported, not kept. */
function feedbackTexts(item: XmlElement): string[] {
  const texts: string[] = [];
  for (const fb of children(item, 'itemfeedback')) {
    const flowMat = child(fb, 'flow_mat');
    const material = flowMat === undefined ? undefined : [...descendants(flowMat)].find((d) => tag(d) === 'material');
    if (material !== undefined) texts.push(fragment(material).text);
    for (const e of descendants(fb)) {
      if (!['solution', 'hint', 'refurl'].includes(tag(e))) continue;
      texts.push(fragment(e).text);
    }
  }
  return [...new Set(texts.filter((t) => t !== '' && !/^https?:\/\/$/.test(t)))];
}

/** The prompt materials of a presentation, in order; fill-in blanks stay visible as ＿＿ between the fragments. */
function presentationPrompt(presentation: XmlElement, blanks: boolean): Fragment {
  const pieces: string[] = [];
  const out: Fragment = { text: '', images: [], overflow: false, formulaLost: false, feedback: false, media: false };
  const walk = (e: XmlElement): void => {
    for (const c of elementsOf(e)) {
      const name = tag(c);
      if (name === 'material') {
        const f = fragment(c);
        if (f.text !== '') pieces.push(f.text);
        out.images.push(...f.images);
        out.overflow ||= f.overflow;
        out.formulaLost ||= f.formulaLost;
        out.feedback ||= f.feedback;
        out.media ||= f.media;
      } else if (name === 'response_str') {
        if (blanks) pieces.push('＿＿');
      } else if (name !== 'response_lid' && name !== 'response_grp') walk(c);
    }
  };
  walk(presentation);
  if (blanks) {
    let text = '';
    for (const p of pieces) {
      if (text !== '' && /[A-Za-z0-9]$/.test(text) && /^[A-Za-z0-9＿]/.test(p)) text += ' ';
      else if (text.endsWith('＿＿') && /^[A-Za-z0-9]/.test(p)) text += ' ';
      text += p;
    }
    out.text = text;
  } else out.text = pieces.join('\n');
  return out;
}

const err12 = (q: QtiQuestion, field: string, message: string, detail?: string): void => {
  if (!q.errors.some((e) => e.field === field))
    q.errors.push({ field, message: `qimport.validation.${message}`, ...(detail === undefined ? {} : { detail }) });
};
const warn12 = (q: QtiQuestion, n: ImportNote): void => {
  if (!q.warnings.some((w) => w.code === n.code && w.detail === n.detail)) q.warnings.push(n);
};

/** Prompt, picture and the shared limits, mirroring parseItem. */
function finish12(q: QtiQuestion, prompt: Fragment, title: string, ctx: ItemContext): void {
  q.prompt = prompt.text;
  q.image = firstPicture(ctx, prompt.images, (n) => {
    warn12(q, n);
  });
  if (q.prompt === '') q.prompt = prompt.images.find((x) => x.alt !== '')?.alt ?? '';
  if (q.prompt === '') {
    q.prompt = title;
    if (q.errors.length === 0 && title !== '') warn12(q, { code: 'titleAsPrompt' });
  }
  if (q.prompt === '') err12(q, 'prompt', 'promptRequired');
  else if (q.prompt.length > POLICY.PROMPT_MAX_CHARS) err12(q, 'prompt', 'promptTooLong');
  if (prompt.overflow) err12(q, 'prompt', 'promptTooLong');
  if (prompt.formulaLost) err12(q, 'prompt', 'qtiFormula');
  if (prompt.feedback) warn12(q, { code: 'feedbackDropped' });
  if (prompt.media) warn12(q, { code: 'mediaDropped' });
}

function validateOptions12(q: QtiQuestion, known: Set<string>, keys: Set<string>): void {
  if ([...keys].some((k) => !known.has(k))) err12(q, 'correct', 'correctInvalid');
  if (q.options.length < 2) err12(q, 'options', 'needTwoOptions');
  if (q.options.length > POLICY.OPTIONS_MAX) err12(q, 'options', 'tooManyOptions');
  if (q.type === 'single' && q.options.filter((o) => o.is_correct).length > 1) err12(q, 'correct', 'singleOneCorrect');
}

/** One QTI 1.2 `item` → one question, except matching, which splits into one single per left item (§14.7). */
function parseItem12(item: XmlElement, row: number, source: string, ctx: ItemContext): QtiQuestion[] {
  const meta = wmMeta(item, ctx.locale);
  const base = (r: number, tags: string[] = meta.tags): QtiQuestion => ({
    row: r,
    source,
    type: null,
    prompt: '',
    options: [],
    answers: [],
    image: null,
    folder: meta.folder,
    tags: [...tags],
    errors: [],
    warnings: [],
  });
  const titleRaw = (attr(item, 'title') ?? '').trim();
  // Fill-in answers are embedded in the title as ((answer)); a prompt taken from it shows the blank, not the answer.
  const blanked = hideBlanks(titleRaw);
  // Cut before the markup goes: the tag patterns rescan a long text from every `<`.
  const title = stripHtml(blanked.text.slice(0, TEXT_MAX), []).slice(0, 200);
  const presentation = child(item, 'presentation') ?? [...descendants(item)].find((e) => tag(e) === 'presentation');
  const responses =
    presentation === undefined
      ? []
      : [...descendants(presentation)].filter((e) => ['response_lid', 'response_str', 'response_grp'].includes(tag(e)));
  const feedback = feedbackTexts(item);
  const noteFeedback = (q: QtiQuestion): void => {
    if (feedback.length > 0) warn12(q, { code: 'feedbackDropped', detail: feedback.join(' / ').slice(0, 300) });
  };
  if (presentation === undefined || responses.length === 0) {
    const q = base(row);
    q.prompt = title;
    err12(q, 'type', 'qtiUnsupportedType', responses[0]?.name.slice(0, 60) ?? 'item');
    noteFeedback(q);
    return [q];
  }
  const key = correctValues12(item);
  const grp = responses.find((e) => tag(e) === 'response_grp');
  const lid = responses.find((e) => tag(e) === 'response_lid');
  const strs = responses.filter((e) => tag(e) === 'response_str');

  if (grp !== undefined) {
    const labels = [...descendants(grp)].filter((e) => tag(e) === 'response_label');
    const identOf = (l: XmlElement) => (attr(l, 'ident') ?? '').trim();
    const left = labels.filter((l) => attr(l, 'match_group') !== undefined || /^[A-Za-z]+$/.test(identOf(l)));
    const right = labels.filter((l) => !left.includes(l));
    const prompt = presentationPrompt(presentation, false);
    if (left.length === 0 || right.length === 0) {
      const q = base(row);
      err12(q, 'type', 'qtiUnsupportedType', 'response_grp');
      finish12(q, prompt, title, ctx);
      noteFeedback(q);
      return [q];
    }
    const groupTag = `wm-matching:${(attr(item, 'ident') ?? `row${row}`).slice(0, 100)}`;
    const rightOptions = right.map((l) => ({ ident: identOf(l), frag: labelFragment(l) }));
    const known = new Set(rightOptions.map((o) => o.ident));
    // varsubset order corresponds to the left labels' order (docs/09 §14.4); varequal is read the same way.
    const pairs = key.subsets.length > 0 ? key.subsets : key.equals.map((e) => e.value);
    return left.map((l, i) => {
      const q = base(row + i, [...meta.tags, groupTag]);
      q.type = 'single';
      const keys = new Set(
        (pairs[i] ?? '')
          .split(',')
          .map((v) => v.trim())
          .filter((v) => v !== ''),
      );
      rightOptions.forEach((o, j) => {
        const image = firstPicture(ctx, o.frag.images, (n) => {
          warn12(q, n);
        });
        let label = o.frag.text;
        if (label === '') label = o.frag.images.find((x) => x.alt !== '')?.alt ?? '';
        if (label === '' && image !== null) {
          label = letter(j);
          warn12(q, { code: 'optionLabelAdded', detail: label });
        }
        if (label === '') err12(q, 'options', 'qtiEmptyOption');
        if (label.length > OPTION_MAX_CHARS) err12(q, 'options', 'optionTooLong');
        if (o.frag.overflow) err12(q, 'options', 'optionTooLong');
        if (o.frag.formulaLost) err12(q, 'prompt', 'qtiFormula');
        if (o.frag.media) warn12(q, { code: 'mediaDropped' });
        q.options.push({ label, is_correct: keys.has(o.ident), image });
      });
      validateOptions12(q, known, keys);
      const leftFrag = labelFragment(l);
      const text = [prompt.text, leftFrag.text].filter((t) => t !== '').join('\n');
      finish12(q, { ...prompt, text, images: [...prompt.images, ...leftFrag.images] }, title, ctx);
      if (i === 0) noteFeedback(q);
      return q;
    });
  }

  if (lid !== undefined) {
    const q = base(row);
    const labels = [...descendants(lid)].filter((e) => tag(e) === 'response_label');
    const idents = labels.map((l) => (attr(l, 'ident') ?? '').trim());
    const lidIdent = attr(lid, 'ident');
    const own = key.equals.filter((e) => e.respident === undefined || lidIdent === undefined || e.respident === lidIdent);
    let answers = own.length > 0 ? own : key.equals;
    const prompt = presentationPrompt(presentation, false);
    const trueFalse = labels.length === 2 && idents.every((id) => id === 'T' || id === 'F') && new Set(idents).size === 2;
    q.type = !trueFalse && (attr(lid, 'rcardinality') ?? '').toLowerCase() === 'multiple' ? 'multi' : 'single';
    // Only one answer can be chosen: an answer scoring less than another is partial credit, not the key.
    if (q.type === 'single') {
      const top = Math.max(0, ...answers.map((e) => e.points ?? 0).filter((n) => Number.isFinite(n)));
      answers = answers.filter((e) => !((e.points ?? 0) > 0) || e.points === top);
    }
    const keys = new Set(answers.map((e) => e.value));
    if (trueFalse) {
      q.options = [
        { label: localized(ctx.locale, '是', 'True'), is_correct: keys.has('T'), image: null },
        { label: localized(ctx.locale, '否', 'False'), is_correct: keys.has('F'), image: null },
      ];
    } else {
      labels.forEach((l, i) => {
        const frag = labelFragment(l);
        const image = firstPicture(ctx, frag.images, (n) => {
          warn12(q, n);
        });
        let label = frag.text;
        if (label === '') label = frag.images.find((x) => x.alt !== '')?.alt ?? '';
        if (label === '' && image !== null) {
          label = letter(i);
          warn12(q, { code: 'optionLabelAdded', detail: label });
        }
        if (label === '') err12(q, 'options', 'qtiEmptyOption');
        if (label.length > OPTION_MAX_CHARS) err12(q, 'options', 'optionTooLong');
        if (frag.overflow) err12(q, 'options', 'optionTooLong');
        if (frag.formulaLost) err12(q, 'prompt', 'qtiFormula');
        if (frag.media) warn12(q, { code: 'mediaDropped' });
        q.options.push({ label, is_correct: keys.has(idents[i] ?? ''), image });
      });
    }
    validateOptions12(q, new Set(idents), keys);
    finish12(q, prompt, title, ctx);
    noteFeedback(q);
    return [q];
  }

  // Fill-in (render_fib String, FIB01…) and essay (render_fib Box, FIB91) both land as text.
  const q = base(row);
  q.type = 'text';
  const essay = strs.some((s) => {
    const fib = [...descendants(s)].find((e) => tag(e) === 'render_fib');
    return (attr(s, 'ident') ?? '') === 'FIB91' || (fib !== undefined && (attr(fib, 'prompt') ?? '').toLowerCase() === 'box');
  });
  const prompt = presentationPrompt(presentation, !essay);
  prompt.text = hideBlanks(prompt.text).text;
  const idents = strs.map((s) => attr(s, 'ident') ?? '');
  const [only] = idents;
  // A text key holds the answers of one blank: several blanks, or an essay, keep none.
  const single = !essay && strs.length === 1;
  const read = single
    ? textKey(
        key.equals
          .filter((e) => e.respident === undefined || only === '' || e.respident === only)
          .map((e) => ({ value: e.value, points: e.points ?? NaN, caseSensitive: e.caseSensitive })),
      )
    : null;
  q.answers = read?.kept ?? [];
  const ordered = idents.flatMap((id) => key.equals.filter((e) => e.respident === id).map((e) => e.value));
  const stated = read?.dropped ?? (ordered.length > 0 ? ordered : key.equals.map((e) => e.value));
  // Nothing asserted anywhere: the answers written into the title are not taken as the key, only reported.
  const fromTitle = key.equals.length > 0 ? [] : blanked.answers.map((v) => v.trim()).filter((v) => v !== '');
  const dropped = [...new Set(stated.length > 0 ? stated : fromTitle)];
  if (dropped.length > 0) warn12(q, { code: 'textKeyDropped', detail: dropped.join(' / ').slice(0, 300) });
  finish12(q, prompt, title, ctx);
  noteFeedback(q);
  return [q];
}

/** Every `item` under a `questestinterop` root, rows numbered from `startRow` (matching splits take more). */
function questestinteropQuestions(root: XmlElement, startRow: number, source: string, ctx: ItemContext): QtiQuestion[] {
  const out: QtiQuestion[] = [];
  let row = startRow;
  for (const item of children(root, 'item')) {
    const produced = parseItem12(item, row, source, ctx);
    out.push(...produced);
    row += produced.length;
  }
  return out;
}

// ── the package ─────────────────────────────────────────
function decode(bytes: Uint8Array): string | null {
  const utf16 = (bytes[0] === 0xff && bytes[1] === 0xfe) || (bytes[0] === 0xfe && bytes[1] === 0xff);
  try {
    return new TextDecoder(utf16 ? (bytes[0] === 0xff ? 'utf-16le' : 'utf-16be') : 'utf-8', { fatal: true, ignoreBOM: false }).decode(
      bytes,
    );
  } catch {
    return null;
  }
}

function parseDocument(bytes: Uint8Array): XmlElement | null {
  const text = decode(bytes);
  if (text === null) return null;
  try {
    return parseXml(text);
  } catch (e) {
    if (e instanceof XmlError) return null;
    throw e;
  }
}

/** The item files the manifest lists, in its order. */
function manifestItems(manifest: XmlElement, base: string): { paths: string[]; oldFormat: boolean } {
  const paths: string[] = [];
  let oldFormat = false;
  for (const r of descendants(manifest)) {
    if (tag(r) !== 'resource') continue;
    const type = (attr(r, 'type') ?? '').toLowerCase();
    if (type.includes('xmlv1p2')) oldFormat = true;
    if (!type.startsWith('imsqti_item')) continue;
    const file = child(r, 'file');
    const href = attr(r, 'href') ?? (file === undefined ? undefined : attr(file, 'href'));
    const path = href === undefined ? null : resolvePath(base, href);
    // An unusable reference keeps its place, so it is reported rather than lost.
    paths.push(path ?? (href ?? '?').slice(0, 200));
  }
  return { paths: [...new Set(paths)], oldFormat };
}

export function readQti(bytes: Uint8Array, locale: UiLocale = 'zh-TW'): QtiPackage {
  const images = new Map<string, QtiImage>();
  const one = (root: XmlElement | null, row: number, source: string, files: Map<string, Uint8Array>): QtiQuestion =>
    root === null
      ? {
          row,
          source,
          type: null,
          prompt: '',
          options: [],
          answers: [],
          image: null,
          folder: null,
          tags: [],
          errors: [{ field: 'type', message: 'qimport.validation.qtiUnreadableItem' }],
          warnings: [],
        }
      : parseItem(root, row, source, { dir: dirOf(source), files, images, locale });

  const tooMany = () => new AppError('qimport.errTooManyRows', { extra: { max: POLICY.QUESTION_IMPORT_MAX_ROWS } });
  if (!isZip(bytes)) {
    if (bytes.byteLength > POLICY.QTI_XML_MAX_BYTES) throw new AppError('qimport.errTooLarge');
    const root = parseDocument(bytes);
    if (root === null) throw new AppError('qimport.errUnreadable');
    if (tag(root) === 'questestinterop') {
      const questions = questestinteropQuestions(root, 1, '', { dir: '', files: new Map(), images, locale });
      if (questions.length === 0) throw new AppError('qimport.errEmpty');
      if (questions.length > POLICY.QUESTION_IMPORT_MAX_ROWS) throw tooMany();
      return { questions, images };
    }
    if (tag(root) !== 'assessmentitem') throw new AppError('qimport.errUnreadable');
    return { questions: [one(root, 1, '', new Map())], images };
  }

  const files = unzip(bytes);
  const manifestPath = [...files.keys()]
    .filter((p) => p === 'imsmanifest.xml' || p.endsWith('/imsmanifest.xml'))
    .sort((a, b) => a.length - b.length)[0];
  let listed: string[] = [];
  if (manifestPath !== undefined) {
    const manifest = parseDocument(files.get(manifestPath) as Uint8Array);
    if (manifest === null) throw new AppError('qimport.errUnreadable');
    listed = manifestItems(manifest, dirOf(manifestPath)).paths;
  }
  const roots = new Map<string, XmlElement | null>();
  if (listed.length === 0) {
    // No manifest (or one that names no items): every XML file that is an item, QTI 1.2 banks included
    // (a Wisdom Master export zip holds one questestinterop XML beside its CSV, which is not read). One that cannot
    // be parsed may be an item, so it is listed and reported.
    for (const [path, data] of files) {
      if (!XML_NAME.test(path) || path === manifestPath || MAC_LEFTOVER.test(path)) continue;
      const root = parseDocument(data);
      if (root === null || tag(root) === 'assessmentitem' || tag(root) === 'questestinterop') {
        listed.push(path);
        roots.set(path, root);
      }
    }
    listed.sort();
  }
  if (listed.length === 0) throw new AppError('qimport.errEmpty');
  if (listed.length > POLICY.QUESTION_IMPORT_MAX_ROWS) throw tooMany();

  const questions: QtiQuestion[] = [];
  for (const path of listed) {
    const row = questions.length + 1;
    const data = files.get(path);
    if (data === undefined) {
      const q = one(null, row, path, files);
      q.errors = [{ field: 'type', message: 'qimport.validation.qtiMissingFile' }];
      questions.push(q);
    } else {
      const root = roots.has(path) ? (roots.get(path) ?? null) : parseDocument(data);
      if (root !== null && tag(root) === 'questestinterop')
        questions.push(...questestinteropQuestions(root, row, path, { dir: dirOf(path), files, images, locale }));
      else questions.push(one(root, row, path, files));
    }
    // A 1.2 bank holds many items in one file, and matching splits: the cap counts questions, not files.
    if (questions.length > POLICY.QUESTION_IMPORT_MAX_ROWS) throw tooMany();
  }
  if (questions.length === 0) throw new AppError('qimport.errEmpty');
  // Only the pictures a question kept (parsing also looked at the ones of questions that are not imported).
  const used = new Set(
    questions.filter((q) => q.errors.length === 0).flatMap((q) => [q.image, ...q.options.map((o) => o.image)].filter((p) => p !== null)),
  );
  for (const path of images.keys()) if (!used.has(path)) images.delete(path);
  if (images.size > POLICY.QTI_IMAGES_MAX) throw new AppError('qimport.errTooLarge');
  return { questions, images };
}
