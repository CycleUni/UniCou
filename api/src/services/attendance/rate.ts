/** How often a student has each status on the closed sheets they have a record on. */
export type AttendanceCounts = Record<'on_time' | 'late' | 'absent' | 'leave', number>;

/**
 * The attendance rate, the same wherever one is shown (SDD §10.6): on time or late, out of the closed sheets the student has a
 * record on. A sheet from before they joined has none and does not count, as in the coursework grade and the alerts; a leave
 * counts as not there. Null when no sheet counts.
 */
export function attendanceRate(c: AttendanceCounts): number | null {
  const sheets = c.on_time + c.late + c.absent + c.leave;
  return sheets > 0 ? Math.round(((c.on_time + c.late) / sheets) * 10_000) / 10_000 : null;
}
