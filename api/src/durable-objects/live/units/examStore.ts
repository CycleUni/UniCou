/**
 * M5-B06 additions to the CourseLive SQLite storage: `live_answers.score` (automatic exam score) and
 * `live_submissions.order_seed`. Added with guarded ALTERs so objects created before this change gain them
 * on their next construction; existing rows read NULL. Later columns of those tables are added the same way.
 */
const COLUMNS: { table: string; column: string; type: string }[] = [
  { table: 'live_answers', column: 'score', type: 'REAL' },
  { table: 'live_submissions', column: 'order_seed', type: 'INTEGER' },
  // T-EXAM-13 (SDD §22.32.2): the drawn paper.
  { table: 'live_submissions', column: 'assigned_json', type: 'TEXT' },
  // SDD §22.70: 1 = taken from the server's draft at the page's request; the other device may still replace it.
  { table: 'live_submissions', column: 'from_draft', type: 'INTEGER' },
  // The request a check-in or an answer came with (requestJson in store.ts), instead of a row of its own in `idem`.
  { table: 'live_checkins', column: 'request_json', type: 'TEXT' },
  { table: 'live_answers', column: 'request_json', type: 'TEXT' },
];

/** Part of the storage schema version: adding a column here changes it. */
export const EXAM_COLUMNS_SIGNATURE = JSON.stringify(COLUMNS);

export function ensureExamColumns(sql: SqlStorage): void {
  for (const c of COLUMNS) {
    const has = sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM pragma_table_info(?) WHERE name = ?`, c.table, c.column).one().n > 0;
    if (!has) sql.exec(`ALTER TABLE ${c.table} ADD COLUMN ${c.column} ${c.type}`);
  }
}
