/**
 * A read described as its statements and how to make the answer from their rows, so that independent reads of one
 * request can be sent as ONE statement (`runBatch` merges selects; SDD §22.77): on their own (`runRead`), together
 * (`readTogether`), or in the sign-in check's statement (middleware/auth.ts `signedInWith`). Statements must be builder
 * selects that need nothing from each other.
 */
import { runBatch, type Database, type Statement } from './index';

export interface Read<T> {
  statements: readonly Statement[];
  of: (rows: readonly unknown[]) => T;
}

type Rows<S extends readonly Statement[]> = { -readonly [K in keyof S]: Awaited<S[K]> };

export function read<const S extends readonly Statement[], T>(statements: S, of: (rows: Rows<S>) => T): Read<T> {
  return { statements, of: (rows) => of(rows as unknown as Rows<S>) };
}

export function readTogether<R extends Record<string, Read<unknown>>>(reads: R): Read<{ [K in keyof R]: ReturnType<R[K]['of']> }> {
  const parts = Object.entries(reads);
  return {
    statements: parts.flatMap(([, r]) => r.statements),
    of: (rows) => {
      let from = 0;
      const out = parts.map(([name, r]) => [name, r.of(rows.slice(from, (from += r.statements.length)))] as const);
      return Object.fromEntries(out) as { [K in keyof R]: ReturnType<R[K]['of']> };
    },
  };
}

export async function runRead<T>(db: Database, r: Read<T>): Promise<T> {
  return r.of(await runBatch(db, r.statements));
}

/** The part of a merged read this request does not need: sends nothing and answers [value]. */
export const nothing = <T>(value: T): Read<T> => ({ statements: [], of: () => value });
