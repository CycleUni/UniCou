/**
 * What makes two student numbers the same one (SDD §22.69): surrounding spaces and letter case do not count. Numbers are stored and
 * shown as they were typed; only comparisons use this. `studentNoKeySql` (services/roster/studentNo.ts) is the same rule in SQL, and mcp-server/src/tools/roster.ts repeats it.
 */
export const numberKey = (s: string): string => s.trim().toUpperCase();
