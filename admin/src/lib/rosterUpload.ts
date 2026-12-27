/** Sending an enrolment file to one school (SDD §22.20). */
import { api } from './api';
import { batches, parseEnrolments, readText, type Parsed, type SyncRow } from './enrolments';
import { messageFor } from './errors';
import { t, tr } from './i18n';
import { h } from './ui';

interface Summary {
  courses: number;
  courses_created: number;
  added: number;
  removed: number;
  results: { course_code: string; removed?: number; errors: { email: string; error: string }[] }[];
}

const REMOVAL_LIST_MAX = 10;
let dialogSeq = 0;

interface PreviewTotals {
  name: string;
  term: string;
  courses: number;
  created: number;
  added: number;
  removed: number;
  removals: { course_code: string; removed: number }[];
}

function confirmSync(p: PreviewTotals): Promise<boolean> {
  return new Promise((resolve) => {
    const labelId = `roster-sync-dlg-${++dialogSeq}`;
    const dlg = h('dialog', { class: 'dlg', 'aria-labelledby': labelId });
    const finish = (v: boolean) => {
      dlg.close();
      dlg.remove();
      resolve(v);
    };
    dlg.append(
      h(
        'p',
        { id: labelId },
        tr('同步到「{name}」學期「{term}」：{courses} 門課（新建 {created}），加入 {added} 人、移出 {removed} 人。', {
          name: p.name,
          term: p.term,
          courses: p.courses,
          created: p.created,
          added: p.added,
          removed: p.removed,
        }),
      ),
    );
    if (p.removed > 0) {
      dlg.append(h('p', { class: 'alert' }, tr('被移出的學生會失去課程存取權，原有紀錄會保留。')));
      if (p.removals.length > 0) {
        const shown = p.removals.slice(0, REMOVAL_LIST_MAX);
        const extra = p.removals.length - shown.length;
        const items = shown.map((r) => h('li', {}, tr('{code}：移出 {n} 人', { code: r.course_code, n: r.removed })));
        if (extra > 0) items.push(h('li', { class: 'muted' }, tr('另有 {n} 門課', { n: extra })));
        dlg.append(h('ul', {}, ...items));
      }
    }
    dlg.append(
      h(
        'div',
        { class: 'row end' },
        h('button', { class: 'btn', type: 'button', onclick: () => finish(false) }, t('取消')),
        h('button', { class: 'btn primary', type: 'button', onclick: () => finish(true) }, t('開始同步')),
      ),
    );
    dlg.addEventListener('cancel', () => finish(false));
    document.body.append(dlg);
    dlg.showModal();
  });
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
 * Dry-runs every batch first, asks with the exact add/remove counts, then sends every batch to the school captured at
 * the start: a sync removes students, so none may follow a change of the picker. `controls` stay disabled meanwhile.
 * Returns null when the person declined.
 */
export async function uploadRoster(o: {
  school: { id: string; name: string };
  term: string;
  rows: readonly SyncRow[];
  controls: readonly { disabled: boolean }[];
  progress: (text: string) => void;
}) {
  const { id, name } = o.school;
  const lock = (on: boolean) => o.controls.forEach((c) => (c.disabled = on));
  lock(true);
  try {
    const all = batches(o.rows);
    const preview = { courses: 0, created: 0, added: 0, removed: 0, removals: [] as { course_code: string; removed: number }[] };
    o.progress(tr('檢查中…'));
    try {
      for (const rows of all) {
        const s = await api<Summary>('POST', `/admin/schools/${id}/roster-sync`, { term: o.term, rows, dry_run: true });
        preview.courses += s.courses;
        preview.created += s.courses_created;
        preview.added += s.added;
        preview.removed += s.removed;
        for (const r of s.results) {
          const n = r.removed ?? 0;
          if (n > 0) preview.removals.push({ course_code: r.course_code, removed: n });
        }
      }
    } catch (e) {
      o.progress('');
      throw e;
    }
    if (!(await confirmSync({ name, term: o.term, ...preview }))) {
      o.progress('');
      return null;
    }
    const total = { courses: 0, created: 0, added: 0, removed: 0, issues: [] as { where: string; email: string; problem: string }[] };
    for (const [i, rows] of all.entries()) {
      o.progress(t('同步中… {done}／{total} 批', { done: String(i), total: String(all.length) }));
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
