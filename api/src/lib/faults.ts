/**
 * Test-only fault injection for the database as seen by the CourseLive DO (SDD §17.1: "資料庫故障時退避…").
 * Production never sets a hook, so dbOf() returns env.UNICOU_DB unchanged. The hook sees every statement postgres.js sends
 * (drizzle's SQL: lower-case keywords, quoted identifiers; match on table names, case-insensitively); a `runBatch` is one 'batch'.
 * It is installed through the query probe of src/db/index.ts (setQueryProbe), so it applies to clients opened after the call.
 */
import { setQueryProbe } from '../db';

type Hook = (op: 'batch' | 'run' | 'first' | 'all', sql: string) => void;
let hook: Hook | null = null;

export function setD1FaultHook(h: Hook | null): () => void {
  const prev = hook;
  hook = h;
  setQueryProbe(h === null ? undefined : { query: (sql) => h('run', sql), batch: () => h('batch', 'batch') });
  return () => {
    hook = prev;
    setQueryProbe(prev === null ? undefined : { query: (sql) => prev('run', sql), batch: () => prev('batch', 'batch') });
  };
}

export function dbOf(db: Hyperdrive): Hyperdrive {
  return db;
}
