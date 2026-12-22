/**
 * Test-only fault injection for the database as seen by the CourseLive DO (SDD §17.1: back off when the database fails).
 * Production never sets a hook, so dbOf() returns env.UNICOU_DB unchanged. The hook sees every statement postgres.js sends
 * (drizzle's SQL: lower-case keywords, quoted identifiers; match on table names, case-insensitively); a `runBatch` is one 'batch'.
 * It is installed through the query probe of src/db/index.ts (setQueryProbe), so it applies to clients opened after the call.
 */
import { setQueryProbe } from '../db';

type Hook = (op: 'batch' | 'run' | 'first' | 'all', sql: string) => void;
let hook: Hook | null = null;

function probeOf(h: Hook | null) {
  if (h === null) return undefined;
  return {
    query(sql: string) {
      h('run', sql);
    },
    batch(_n: number, sql: string) {
      h('batch', sql);
    },
  };
}

export function setD1FaultHook(h: Hook | null): () => void {
  const prev = hook;
  hook = h;
  setQueryProbe(probeOf(h));
  return () => {
    hook = prev;
    setQueryProbe(probeOf(prev));
  };
}

export function dbOf(db: Hyperdrive): Hyperdrive {
  return db;
}
