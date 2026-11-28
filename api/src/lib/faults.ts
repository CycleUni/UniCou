/**
 * Test-only fault injection for D1 as seen by the CourseLive DO (SDD §17.1: "D1 故障時退避…").
 * Production never sets a hook, so dbOf() returns env.UNICOU_DB unchanged. Wrap BEFORE createDb(): drizzle
 * calls prepare/bind/run/all/raw/batch on the binding, so the hook sees drizzle's generated SQL
 * (lower-case keywords, quoted identifiers — match on table names, case-insensitively).
 */
type Hook = (op: 'batch' | 'run' | 'first' | 'all', sql: string) => void;
let hook: Hook | null = null;

export function setD1FaultHook(h: Hook | null): () => void {
  const prev = hook;
  hook = h;
  return () => {
    hook = prev;
  };
}

export function dbOf(db: D1Database): D1Database {
  if (hook === null) return db;
  const h = hook;
  const wrapStmt = (stmt: D1PreparedStatement, sql: string): D1PreparedStatement =>
    new Proxy(stmt, {
      get(target, prop, receiver) {
        if (prop === 'bind') return (...args: unknown[]) => wrapStmt(target.bind(...args), sql);
        if (prop === 'run' || prop === 'first' || prop === 'all' || prop === 'raw') {
          return (...args: unknown[]) => {
            h(prop === 'raw' ? 'all' : prop, sql);
            return (target[prop] as (...a: unknown[]) => unknown).apply(target, args);
          };
        }
        if (prop === '__sql') return sql;
        if (prop === '__target') return target;
        return Reflect.get(target, prop, receiver) as unknown;
      },
    });
  return new Proxy(db, {
    get(target, prop, receiver) {
      if (prop === 'prepare') return (sql: string) => wrapStmt(target.prepare(sql), sql);
      if (prop === 'batch') {
        return (stmts: D1PreparedStatement[]) => {
          h('batch', stmts.map((s) => (s as unknown as { __sql?: string }).__sql ?? '').join('\n'));
          // Unwrap proxies: D1 batch needs the real statement objects.
          return target.batch(stmts.map((s) => (s as unknown as { __target?: D1PreparedStatement }).__target ?? s));
        };
      }
      return Reflect.get(target, prop, receiver) as unknown;
    },
  });
}
