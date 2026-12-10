/**
 * A small XML reader for untrusted uploads (QTI import, SDD §22.56). It builds a tree and nothing else:
 * no DTD (a `<!DOCTYPE` or `<!ENTITY` refuses the file, so there is nothing external to fetch and nothing to
 * expand), only the five predefined entities and numeric references, bounded depth and node count, and one
 * linear pass over the input.
 */
export class XmlError extends Error {}

export interface XmlElement {
  /** As written, without the namespace prefix. */
  name: string;
  /** Attribute names without their prefix, except `xml:…` and `xmlns…`. */
  attrs: Map<string, string>;
  children: XmlNode[];
}
export type XmlNode = XmlElement | string;

const DEPTH_MAX = 64;
const NODES_MAX = 20_000;
const ATTRS_MAX = 64;

const ENTITIES: Record<string, string> = { lt: '<', gt: '>', amp: '&', quot: '"', apos: "'", nbsp: ' ' };

export function decodeEntities(s: string): string {
  if (!s.includes('&')) return s;
  return s.replace(/&(#x[0-9a-fA-F]{1,6}|#[0-9]{1,7}|[a-zA-Z]{2,4});/g, (whole, e: string) => {
    if (!e.startsWith('#')) return ENTITIES[e] ?? whole;
    const n = e.startsWith('#x') ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
    return n <= 0x10ffff ? String.fromCodePoint(n) : '';
  });
}

const localName = (n: string) => (n.startsWith('xml') ? n : n.slice(n.indexOf(':') + 1));

const ATTR = /\s*([^\s=/<>"']+)\s*=\s*(?:"([^"]*)"|'([^']*)')/y;

/** `a="1" b='2'` → map; anything that is not an attribute is an error. */
function parseAttrs(s: string): Map<string, string> {
  const out = new Map<string, string>();
  let at = 0;
  while (at < s.length) {
    ATTR.lastIndex = at;
    const m = ATTR.exec(s);
    if (m === null) {
      if (s.slice(at).trim() === '') break;
      throw new XmlError('bad attribute');
    }
    out.set(localName(m[1] ?? ''), decodeEntities(m[2] ?? m[3] ?? ''));
    if (out.size > ATTRS_MAX) throw new XmlError('too many attributes');
    at = ATTR.lastIndex;
  }
  return out;
}

/** Index of the `>` that closes the tag starting at `from`, skipping quoted attribute values. */
function tagEnd(xml: string, from: number): number {
  let quote = '';
  for (let i = from; i < xml.length; i++) {
    const c = xml.charAt(i);
    if (quote !== '') {
      if (c === quote) quote = '';
    } else if (c === '"' || c === "'") quote = c;
    else if (c === '>') return i;
    else if (c === '<') break;
  }
  throw new XmlError('unclosed tag');
}

/** The document's root element. */
export function parseXml(xml: string): XmlElement {
  if (/<!(DOCTYPE|ENTITY)/i.test(xml)) throw new XmlError('doctype not allowed');
  const top: XmlElement = { name: '', attrs: new Map(), children: [] };
  const stack: XmlElement[] = [top];
  let nodes = 0;
  const push = (n: XmlNode) => {
    if (++nodes > NODES_MAX) throw new XmlError('too many nodes');
    (stack[stack.length - 1] as XmlElement).children.push(n);
  };
  const skipPast = (end: string, from: number) => {
    const i = xml.indexOf(end, from);
    if (i === -1) throw new XmlError('unterminated');
    return i + end.length;
  };
  let pos = 0;
  while (pos < xml.length) {
    const lt = xml.indexOf('<', pos);
    const textEnd = lt === -1 ? xml.length : lt;
    if (textEnd > pos) push(decodeEntities(xml.slice(pos, textEnd)));
    if (lt === -1) break;
    if (xml.startsWith('<!--', lt)) pos = skipPast('-->', lt + 4);
    else if (xml.startsWith('<![CDATA[', lt)) {
      pos = skipPast(']]>', lt + 9);
      push(xml.slice(lt + 9, pos - 3));
    } else if (xml.startsWith('<?', lt)) pos = skipPast('?>', lt + 2);
    else if (xml.startsWith('<!', lt)) throw new XmlError('declaration not allowed');
    else if (xml.startsWith('</', lt)) {
      const gt = tagEnd(xml, lt + 2);
      const el = stack.pop() as XmlElement;
      if (stack.length === 0 || localName(xml.slice(lt + 2, gt).trim()) !== el.name) throw new XmlError('mismatched tag');
      pos = gt + 1;
    } else {
      const gt = tagEnd(xml, lt + 1);
      const selfClosing = xml.charAt(gt - 1) === '/';
      const body = xml.slice(lt + 1, selfClosing ? gt - 1 : gt);
      const name = /^[^\s/<>"'=]+/.exec(body)?.[0];
      if (name === undefined) throw new XmlError('bad tag');
      const el: XmlElement = { name: localName(name), attrs: parseAttrs(body.slice(name.length)), children: [] };
      push(el);
      if (!selfClosing) {
        stack.push(el);
        if (stack.length > DEPTH_MAX) throw new XmlError('too deep');
      }
      pos = gt + 1;
    }
  }
  if (stack.length !== 1) throw new XmlError('unclosed element');
  const roots = top.children.filter((c): c is XmlElement => typeof c !== 'string');
  if (roots.length !== 1 || !roots[0]) throw new XmlError('no single root element');
  return roots[0];
}

/** Text content for XML output: escaped, with the characters XML 1.0 cannot hold removed. */
export function escapeXml(s: string): string {
  return (
    s
      // eslint-disable-next-line no-control-regex
      .replace(/[\x00-\x08\x0b\x0c\x0e-\x1f￾￿]|[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]/g, '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
  );
}
