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

export function question(title: string, will: Row, locale: Locale): string {
  const text = [HEAD[locale](title), '', ...lines(will, '')].join('\n');
  return text.length <= MAX_QUESTION ? text : `${text.slice(0, MAX_QUESTION)}\n${CUT[locale]}`;
}
