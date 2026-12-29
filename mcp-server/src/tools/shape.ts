/** Turning API answers into what a model needs: fewer fields, readable times, and a size that fits its context. */

export type Row = Record<string, unknown>;

export const MAX_BYTES = 50_000;
export const DEFAULT_LIMIT = 20;
export const MAX_LIMIT = 50;

export const row = (value: unknown): Row => (typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Row) : {});
export const rows = (value: unknown): Row[] => (Array.isArray(value) ? value.map(row) : []);

/** The first words of a text that only says which one is meant, so that it does not push the rest out of a confirmation. */
export const start = (text: unknown, max = 200): unknown =>
  typeof text === 'string' && text.length > max ? `${text.slice(0, max)}…` : text;

/** An allow-list, so a field added to the API later does not reach an AI app by itself. */
export function pick(value: unknown, ...keys: string[]): Row {
  const from = row(value);
  return Object.fromEntries(keys.filter((key) => from[key] !== undefined).map((key) => [key, from[key]]));
}

export function omit(value: unknown, ...keys: string[]): Row {
  return Object.fromEntries(Object.entries(row(value)).filter(([key]) => !keys.includes(key)));
}

/** Taiwan has no daylight saving time, so its offset is a constant. */
export function taipei(ms: number): string {
  return new Date(ms + 8 * 3_600_000).toISOString().replace(/\.\d{3}Z$/, '+08:00');
}

export const WEEKDAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'] as const;

/** Epoch milliseconds become ISO 8601 and weekday numbers become names, wherever they are. */
export function readable(value: unknown, key = ''): unknown {
  if (Array.isArray(value)) return value.map((item) => readable(item));
  if (typeof value === 'object' && value !== null) return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, readable(v, k)]));
  if (typeof value === 'number') {
    // Past 1e11 (1973) it is a time, not a count that happens to have such a name.
    if (/(^|_)(at|since)$/.test(key) && value > 1e11) return taipei(value);
    if (key === 'weekday') return WEEKDAYS[value] ?? value;
  }
  return value;
}

const encoder = new TextEncoder();
const utf8Length = (text: string): number => encoder.encode(text).length;
export const bytes = (value: unknown): number => utf8Length(JSON.stringify(value));

/**
 * How many items from the start fit in one answer together with `header`; at least one, or paging would never get past it.
 * Measured as they will be sent: readable() makes times longer.
 */
export function fitting(items: readonly unknown[], header: Row = {}): number {
  let left = MAX_BYTES - 500 - bytes(readable(header));
  for (const [i, item] of items.entries()) {
    left -= bytes(readable(item)) + 1;
    if (left < 0) return Math.max(1, i);
  }
  return items.length;
}

function shorten(value: unknown, maxText: number, maxItems: number): unknown {
  if (typeof value === 'string') {
    return value.length > maxText ? `${value.slice(0, maxText)}… [${value.length - maxText} more characters]` : value;
  }
  if (Array.isArray(value)) {
    const kept = value.slice(0, maxItems).map((item) => shorten(item, maxText, maxItems));
    return value.length > maxItems ? [...kept, `[${value.length - maxItems} more items]`] : kept;
  }
  if (typeof value === 'object' && value !== null) {
    return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, shorten(v, maxText, maxItems)]));
  }
  return value;
}

/** The JSON text of an answer, within MAX_BYTES. What was left out is marked where it was, and at the top. */
export function render(value: object): string {
  const data = readable(value);
  const full = JSON.stringify(data);
  if (utf8Length(full) <= MAX_BYTES) return full;
  const steps: [maxText: number, maxItems: number][] = [
    [2000, Infinity],
    [500, Infinity],
    [500, 50],
    [200, 20],
    [100, 5],
  ];
  for (const [maxText, maxItems] of steps) {
    const cut = {
      truncated: 'The answer was over 50 KB. Long texts and lists were cut where marked.',
      ...row(shorten(data, maxText, maxItems)),
    };
    const json = JSON.stringify(cut);
    if (utf8Length(json) <= MAX_BYTES) return json;
  }
  return JSON.stringify({ truncated: 'The answer is too large to return. Ask for less at a time, or look at it in UniCou.' });
}
