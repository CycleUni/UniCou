/**
 * What makes two student numbers the same one (SDD §22.69): surrounding spaces and letter case do not count. Numbers are stored and
 * shown as they were typed; only comparisons use this. `studentNoKeySql` (services/roster/studentNo.ts) is the same rule in SQL, and mcp-server/src/tools/roster.ts repeats it.
 */
export const numberKey = (s: string): string => s.trim().toUpperCase();

/**
 * Which rows of a class list may not be added because another row has their number: a row that adds nobody (a member already, or in
 * error), wherever it stands, or an earlier row that does. The same person's own second row does not count.
 */
export function numbersHeldTwice(rows: readonly { email: string; student_no: string | null; adds: boolean }[]): boolean[] {
  const held = new Map<string, Set<string>>();
  for (const r of rows)
    if (!r.adds && r.student_no !== null) {
      const key = numberKey(r.student_no);
      held.set(key, (held.get(key) ?? new Set()).add(r.email));
    }
  const added = new Set<string>();
  return rows.map((r) => {
    if (!r.adds || r.student_no === null) return false;
    const key = numberKey(r.student_no);
    const others = held.get(key);
    if (added.has(key) || (others !== undefined && (others.size > 1 || !others.has(r.email)))) return true;
    added.add(key);
    return false;
  });
}
