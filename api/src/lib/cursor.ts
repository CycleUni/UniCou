/**
 * Opaque cursors (SDD §9.1): base64url(JSON {k: sort key, id}). `id` is the UUIDv7 tiebreaker.
 * Lists return { results, next_cursor }; decode failures are validation errors, never 500s.
 */
import { z } from 'zod';
import { UUID_RE } from './ids';
import { POLICY } from './policy';

export const cursorPayload = z.object({
  k: z.union([z.string().max(200), z.number()]),
  id: z.string().regex(UUID_RE),
});
export type Cursor = z.infer<typeof cursorPayload>;

const MAX_ENCODED = 512;

function toBase64Url(bytes: Uint8Array): string {
  let bin = '';
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function fromBase64Url(s: string): Uint8Array {
  const b64 = s.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - (s.length % 4)) % 4);
  const bin = atob(b64);
  return Uint8Array.from(bin, (ch) => ch.charCodeAt(0));
}

export function encodeCursor(c: Cursor): string {
  return toBase64Url(new TextEncoder().encode(JSON.stringify({ k: c.k, id: c.id })));
}

/** Returns null for anything that is not a cursor we could have issued. */
export function decodeCursor(raw: string): Cursor | null {
  if (raw.length === 0 || raw.length > MAX_ENCODED || !/^[A-Za-z0-9_-]+$/.test(raw)) return null;
  try {
    const parsed = cursorPayload.safeParse(
      JSON.parse(new TextDecoder('utf-8', { fatal: true, ignoreBOM: false }).decode(fromBase64Url(raw))),
    );
    return parsed.success ? parsed.data : null;
  } catch {
    return null;
  }
}

/**
 * zod query schema fragment: `?cursor=&limit=` for cursor-paginated lists. The cap is always
 * POLICY.PAGE_LIMIT_MAX; a list whose rows are small may pass a larger default page size.
 */
export function pageQueryWithDefault(defaultLimit: number) {
  return z.object({
    cursor: z
      .string()
      .optional()
      .transform((v, ctx) => {
        if (v === undefined || v === '') return undefined;
        const c = decodeCursor(v);
        if (c === null) {
          ctx.addIssue({ code: 'custom', message: 'common.validation.invalidCursor' });
          return z.NEVER;
        }
        return c;
      }),
    limit: z.coerce
      .number()
      .int('common.validation.invalidLimit')
      .min(1, 'common.validation.invalidLimit')
      .max(POLICY.PAGE_LIMIT_MAX, 'common.validation.invalidLimit')
      .default(defaultLimit),
  });
}

export const pageQuery = pageQueryWithDefault(POLICY.PAGE_LIMIT_DEFAULT);
export type PageQuery = z.output<typeof pageQuery>;

export interface Page<T> {
  results: T[];
  next_cursor: string | null;
}

/**
 * Build a page from rows fetched with `LIMIT limit + 1` (one extra row tells whether more exist).
 * `key` extracts the sort key the query orders by; `toJson` shapes each row for the response.
 */
export function toPage<R extends { id: string }, T>(
  rows: R[],
  limit: number,
  key: (r: R) => string | number,
  toJson: (r: R) => T,
): Page<T> {
  const more = rows.length > limit;
  const slice = more ? rows.slice(0, limit) : rows;
  const last = slice.at(-1);
  return { results: slice.map(toJson), next_cursor: more && last ? encodeCursor({ k: key(last), id: last.id }) : null };
}
