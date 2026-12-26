/** Sending an enrolment file to one school (SDD §22.20). */
import { api } from './api';
import { batches, parseEnrolments, readText, type Parsed, type SyncRow } from './enrolments';
import { messageFor } from './errors';
import { t } from './i18n';
import { confirmDialog } from './ui';

interface Summary {
  courses: number;
  courses_created: number;
  added: number;
  removed: number;
  results: { course_code: string; errors: { email: string; error: string }[] }[];
}

/** The rows of the file last chosen. A file still being read when it is replaced or cleared is dropped. */
export function chosenFile() {
  let latest = 0;
  return {
    rows: [] as SyncRow[],
    clear(): void {
      latest++;
      this.rows = [];
    },
    async pick(file: File): Promise<Parsed | null> {
      this.clear();
      const mine = latest;
      const parsed = parseEnrolments(await readText(file));
      if (mine !== latest) return null;
      this.rows = parsed.rows;
      return parsed;
    },
  };
}

/**
 * Asks, then sends every batch to the school given here: a sync removes students, so none may follow a change of the picker.
 * `controls` stay disabled meanwhile. Null when the person declined.
 */
export async function uploadRoster(o: {
  school: { id: string; name: string };
  term: string;
  rows: readonly SyncRow[];
  controls: readonly { disabled: boolean }[];
  progress: (done: number, total: number) => void;
}) {
  const { id, name } = o.school;
  const lock = (on: boolean) => o.controls.forEach((c) => (c.disabled = on));
  lock(true);
  try {
    const courses = new Set(o.rows.map((r) => r.course_code)).size;
    const question = t('要把 {courses} 門課、{rows} 列選課資料同步到「{name}」的學期「{term}」嗎？這些課程裡由校務資料帶入、但檔案中沒有的學生會被移出。', {
      name,
      term: o.term,
      courses,
      rows: o.rows.length,
    });
    if (!(await confirmDialog(question, t('開始同步')))) return null;
    const all = batches(o.rows);
    const total = { courses: 0, created: 0, added: 0, removed: 0, issues: [] as { where: string; email: string; problem: string }[] };
    for (const [i, rows] of all.entries()) {
      o.progress(i, all.length);
      const s = await api<Summary>('POST', `/admin/schools/${id}/roster-sync`, { term: o.term, rows });
      total.courses += s.courses;
      total.created += s.courses_created;
      total.added += s.added;
      total.removed += s.removed;
      for (const r of s.results) for (const p of r.errors) total.issues.push({ where: r.course_code, email: p.email, problem: messageFor(p.error) });
    }
    return total;
  } finally {
    lock(false);
  }
}
