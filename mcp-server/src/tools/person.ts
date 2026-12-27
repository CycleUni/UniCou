/**
 * Asking the person themselves (docs/11-mcp-server.md §3). An AI app that can show a question of ours (MCP elicitation) shows this one and
 * sends the answer itself, so the model can neither give it nor skip it. A weaker model does confirm its own confirm code.
 */
import type { Locale } from '../i18n';
import { row, type Row } from './shape';

/** The person at the other end, when their app can ask them. */
export interface Person {
  locale: Locale;
  /** What they answered to the question sent before, and the code that question carried. */
  answer?: { code: string; agreed: boolean } | undefined;
}

/** Not a failure: the call goes on when the person has answered. mcp.ts turns it into the question. */
export class AskPerson extends Error {
  readonly code: string;
  constructor(question: string, code: string) {
    super(question);
    this.code = code;
  }
}

const MAX_QUESTION = 2000;
const HEAD: Record<Locale, (title: string) => string> = {
  'zh-TW': (title) => `AI 工具要在 UniCou 執行「${title}」。請確認內容，勾選同意才會執行：`,
  en: (title) => `An AI tool wants to do this in UniCou: ${title}. It is only done if you tick the box and accept:`,
};
const CUT: Record<Locale, string> = {
  'zh-TW': '…（內容太長，沒有全部列出。不確定時請拒絕。）',
  en: '… (Too long to show in full. Decline if you are not sure.)',
};

/** Ids say nothing to a person. */
const shown = (key: string) => key !== 'id' && !key.endsWith('_id') && !key.endsWith('_ids');

const plain = (v: unknown): string => (typeof v === 'string' ? v : JSON.stringify(v));

function lines(value: unknown, indent: string): string[] {
  if (Array.isArray(value)) {
    return value.flatMap((v: unknown) => {
      const [first, ...rest] = lines(v, `${indent}  `);
      return first === undefined ? [] : [`${indent}- ${first.trimStart()}`, ...rest];
    });
  }
  if (typeof value !== 'object' || value === null) return [`${indent}${plain(value)}`];
  return Object.entries(row(value))
    .filter(([key, v]) => shown(key) && v !== undefined && v !== null && v !== '' && !(Array.isArray(v) && v.length === 0))
    .flatMap(([key, v]) => {
      const label = `${indent}${key.replaceAll('_', ' ')}:`;
      return typeof v === 'object' ? [label, ...lines(v, `${indent}  `)] : [`${label} ${plain(v).replaceAll('\n', `\n${indent}  `)}`];
    });
}

// The names confirmations give to what is there now and to what replaces it.
const isOld = (key: string) => ['now', 'replaced', 'replaces', 'removed_or_replaced'].includes(key) || /_(now|before)$/.test(key);
const isNew = (key: string) => ['becomes', 'changes', 'new', 'after', 'then'].includes(key) || /_(then|after)$|^new_/.test(key);

const clip = (value: unknown, max: number): unknown => {
  if (max === 0) return '…';
  if (typeof value === 'string') return value.length > max ? `${value.slice(0, max)}…` : value;
  if (Array.isArray(value)) return value.map((v: unknown) => clip(v, max));
  if (typeof value !== 'object' || value === null) return value;
  return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, clip(v, max)]));
};

/** The new value before the one it replaces, at every depth; with `max`, old values are shortened to that many characters. */
function newFirst(value: unknown, max?: number): unknown {
  if (Array.isArray(value)) return value.map((v: unknown) => newFirst(v, max));
  if (typeof value !== 'object' || value === null) return value;
  const entries = Object.entries(value).map(([key, v]): [string, unknown] => [
    key,
    isOld(key) && max !== undefined ? clip(v, max) : newFirst(v, max),
  ]);
  const last = entries.findLastIndex(([key]) => isNew(key));
  const late = entries.filter(([key], i) => i < last && isOld(key));
  const early = entries.filter((e) => !late.includes(e));
  early.splice(last - late.length + 1, 0, ...late);
  return Object.fromEntries(early);
}

export function question(title: string, will: Row, locale: Locale): string {
  const written = (max?: number) => [HEAD[locale](title), '', ...lines(newFirst(will, max), '')].join('\n');
  let text = written();
  if (text.length <= MAX_QUESTION) return text;
  // What it replaces gives way first: the person can do without the old text, not without the new one.
  for (const max of [200, 40, 0]) {
    text = written(max);
    if (text.length <= MAX_QUESTION) break;
  }
  return `${text.slice(0, MAX_QUESTION)}\n${CUT[locale]}`;
}
