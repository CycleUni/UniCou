/** How often a student has each status on the closed sheets they have a record on. */
export type AttendanceCounts = Record<'on_time' | 'late' | 'absent' | 'leave', number>;

/**
 * The attendance rate, the same wherever one is shown (SDD §10.6): on time or late, out of the closed sheets the student has a
 * record on. Who was not in the class when a sheet opened, and did not check in, has none on it: it does not count, as in the
 * coursework grade and the alerts. A leave counts as not there. Null when no sheet counts.
 */
export function attendanceRate(c: AttendanceCounts): number | null {
  const sheets = c.on_time + c.late + c.absent + c.leave;
  return sheets > 0 ? Math.round(((c.on_time + c.late) / sheets) * 10_000) / 10_000 : null;
}
