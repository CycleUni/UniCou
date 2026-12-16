/**
 * QTI import (P1-3, SDD §22.56.1): a QTI 3.0 content package (zip with imsmanifest.xml), a zip of item files, or one
 * item XML → questions of the three types UniCou can store, plus their pictures. The 2.x element names
 * (`choiceInteraction`) are read the same way as the 3.0 ones (`qti-choice-interaction`).
 *
 * The upload is untrusted: the zip is inflated in memory only, under caps on entries and sizes; references are
 * resolved inside the zip and never fetched; XML goes through lib/xml (no DTD); markup becomes plain text.
 * Whatever cannot be carried over is reported on its question (`errors`: the question is not imported;
 * `warnings`: it is imported without that part).
 */
import { unzipSync } from 'fflate';
import { AppError } from '../../../lib/errors';
import { sniff } from '../../../lib/media';
import { POLICY } from '../../../lib/policy';
import { parseXml, XmlError, type XmlElement, type XmlNode } from '../../../lib/xml';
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
  image: string | null;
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
/** `qti-choice-interaction` and `choiceInteraction` → `choiceinteraction`. */
const tag = (e: XmlElement) => e.name.toLowerCase().replace(/^qti-/, '').replaceAll('-', '');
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
const SKIP = new Set(['script', 'style', 'stylesheet', 'templateblock', 'templateinline', 'companionmaterialsinfo', 'cataloginfo']);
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

/** Correct responses of a declaration: `<correctResponse>`, else the mapping entries worth points. */
function correctValues(declaration: XmlElement | undefined): { correct: string[]; mapped: string[] } {
  if (declaration === undefined) return { correct: [], mapped: [] };
  const mapping = child(declaration, 'mapping');
  const mapped = (mapping === undefined ? [] : children(mapping, 'mapentry'))
    .filter((m) => Number(attr(m, 'mappedvalue')) > 0)
    .map((m) => (attr(m, 'mapkey') ?? '').trim())
    .filter((v) => v !== '');
  return { correct: values(child(declaration, 'correctresponse')), mapped };
}

const letter = (i: number) => String.fromCharCode(65 + (i % 26));

export function parseItem(root: XmlElement, row: number, source: string, ctx: ItemContext): QtiQuestion {
  const q: QtiQuestion = { row, source, type: null, prompt: '', options: [], image: null, errors: [], warnings: [] };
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
  const { correct, mapped } = correctValues(declaration);
  const rendered: Rendered[] = [prompt];

  if (interaction === undefined) err('type', 'qtiNoInteraction');
  else if (second !== undefined) err('type', 'qtiMultipleInteractions', String(interactions.length));
  else if (kind === 'choiceinteraction') {
    const max = Number(attr(interaction, 'maxchoices') ?? '1');
    const cardinality = declaration === undefined ? undefined : attr(declaration, 'cardinality');
    q.type = cardinality === 'multiple' || (cardinality !== 'single' && max !== 1) ? 'multi' : 'single';
    const keys = new Set(correct.length > 0 ? correct : q.type === 'multi' ? mapped : mapped.slice(0, 1));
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
    // Only a scored exam has an answer key for text (SDD §22.31): say which answers are left behind.
    const answers = [...new Set([...correct, ...mapped])];
    if (answers.length > 0) warn({ code: 'textKeyDropped', detail: answers.join(' / ').slice(0, 300) });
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

export function readQti(bytes: Uint8Array): QtiPackage {
  const images = new Map<string, QtiImage>();
  const one = (root: XmlElement | null, row: number, source: string, files: Map<string, Uint8Array>): QtiQuestion =>
    root === null
      ? {
          row,
          source,
          type: null,
          prompt: '',
          options: [],
          image: null,
          errors: [{ field: 'type', message: 'qimport.validation.qtiUnreadableItem' }],
          warnings: [],
        }
      : parseItem(root, row, source, { dir: dirOf(source), files, images });

  if (!isZip(bytes)) {
    const root = parseDocument(bytes);
    if (root === null) throw new AppError('qimport.errUnreadable');
    if (tag(root) === 'questestinterop') throw new AppError('qimport.errQtiVersion');
    if (tag(root) !== 'assessmentitem') throw new AppError('qimport.errUnreadable');
    return { questions: [one(root, 1, '', new Map())], images };
  }

  const files = unzip(bytes);
  const manifestPath = [...files.keys()]
    .filter((p) => p === 'imsmanifest.xml' || p.endsWith('/imsmanifest.xml'))
    .sort((a, b) => a.length - b.length)[0];
  let listed: string[] = [];
  let oldFormat = false;
  if (manifestPath !== undefined) {
    const manifest = parseDocument(files.get(manifestPath) as Uint8Array);
    if (manifest === null) throw new AppError('qimport.errUnreadable');
    ({ paths: listed, oldFormat } = manifestItems(manifest, dirOf(manifestPath)));
  }
  const roots = new Map<string, XmlElement | null>();
  if (listed.length === 0) {
    // No manifest (or one that names no items): every XML file that is an item.
    for (const [path, data] of files) {
      if (!XML_NAME.test(path) || path === manifestPath) continue;
      const root = parseDocument(data);
      if (root !== null && tag(root) === 'questestinterop') oldFormat = true;
      if (root !== null && tag(root) === 'assessmentitem') {
        listed.push(path);
        roots.set(path, root);
      }
    }
    listed.sort();
  }
  if (listed.length === 0) throw new AppError(oldFormat ? 'qimport.errQtiVersion' : 'qimport.errEmpty');
  if (listed.length > POLICY.QUESTION_IMPORT_MAX_ROWS)
    throw new AppError('qimport.errTooManyRows', { extra: { max: POLICY.QUESTION_IMPORT_MAX_ROWS } });

  const questions = listed.map((path, i) => {
    const data = files.get(path);
    if (data === undefined) {
      const q = one(null, i + 1, path, files);
      q.errors = [{ field: 'type', message: 'qimport.validation.qtiMissingFile' }];
      return q;
    }
    return one(roots.has(path) ? (roots.get(path) ?? null) : parseDocument(data), i + 1, path, files);
  });
  // Only the pictures a question kept (parsing also looked at the ones of questions that are not imported).
  const used = new Set(
    questions.filter((q) => q.errors.length === 0).flatMap((q) => [q.image, ...q.options.map((o) => o.image)].filter((p) => p !== null)),
  );
  for (const path of images.keys()) if (!used.has(path)) images.delete(path);
  if (images.size > POLICY.QTI_IMAGES_MAX) throw new AppError('qimport.errTooLarge');
  return { questions, images };
}
