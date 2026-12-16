/**
 * Activity statistics (T-LIVE-04/05) — pure, shared by the DO (live) and the D1 path (closed), so both
 * sources produce identical shapes. Anonymous activities never carry respondent ids (D-05).
 */
import type { ActivityConfig } from '../units/activity';
import { diagnoseOrdering, type OrderingDiagnosis } from './ordering';
import { hasSpecKey, type Point } from './questionTypes';

export interface StatAnswer {
  item_id: string;
  user_id: string;
  /** `u:<user>` / `g:<group>`; respondents are counted by this key (groups count once, T-QST-09). */
  respondent_key?: string;
  answer_json: string;
  is_correct: number | null;
}

export interface ItemStats {
  item_id: string;
  type: string;
  answered_count: number;
  option_counts: Record<string, number>;
  /** P1-5: where people tapped on a hotspot item, as [x, y] fractions of the image. Never who. */
  points?: number[][];
  /** P1-31: an ordering item's diagnosis, once answering has stopped. */
  ordering?: OrderingDiagnosis;
  /** T-QST-13: answers that chose "Other" (only on items that allow it); the texts come with the answers. */
  other_count?: number;
  correct_count: number | null;
  answered_user_ids?: string[];
  /** Group activities (named only): which groups answered. */
  answered_group_ids?: string[];
}

export interface ActivityStats {
  /** Distinct respondents: students, or groups for answer_mode = group. */
  answered_count: number;
  /** Students, or snapshotted groups for answer_mode = group. */
  roster_count: number;
  items: ItemStats[];
}

export function computeStats(
  config: Pick<ActivityConfig, 'items' | 'anonymous' | 'roster_count' | 'answer_mode'>,
  answers: readonly StatAnswer[],
  /** `diagnose`: answering has stopped, so work out what costs more than counting (never while answers arrive). */
  opts: { includeUsers: boolean; diagnose?: boolean },
): ActivityStats {
  const keyOf = (a: StatAnswer) => a.respondent_key ?? `u:${a.user_id}`;
  const group = config.answer_mode === 'group';
  const respondents = new Set(answers.map(keyOf));
  return {
    answered_count: respondents.size,
    roster_count: config.roster_count,
    items: config.items.map((item) => {
      const mine = answers.filter((a) => a.item_id === item.id);
      const counts: Record<string, number> = Object.fromEntries(item.options.map((o) => [o.id, 0]));
      let other = 0;
      const points: [number, number][] = [];
      for (const a of mine) {
        const parsed = JSON.parse(a.answer_json) as { options?: string[]; other?: string; point?: Point };
        if (parsed.point !== undefined) points.push([parsed.point.x, parsed.point.y]);
        for (const id of parsed.options ?? []) if (id in counts) counts[id] = (counts[id] ?? 0) + 1;
        if (typeof parsed.other === 'string') other++;
      }
      // T-EXAM-07: an exam text item with a key is marked too.
      const hasKey =
        item.options.some((o) => o.is_correct) || (item.type === 'text' && (item.correct_text ?? null) !== null) || hasSpecKey(item);
      return {
        item_id: item.id,
        type: item.type,
        answered_count: mine.length,
        option_counts: counts,
        // Sorted, so the order says nothing about who answered when.
        ...(item.type === 'hotspot' ? { points: points.sort((p, q) => p[0] - q[0] || p[1] - q[1]) } : {}),
        ...(item.type === 'ordering' && item.ordering !== undefined && opts.diagnose === true
          ? {
              ordering: diagnoseOrdering(
                item.ordering,
                mine.map((a) => a.answer_json),
              ),
            }
          : {}),
        ...(item.allow_other === true ? { other_count: other } : {}),
        correct_count: hasKey ? mine.filter((a) => a.is_correct === 1).length : null,
        ...(opts.includeUsers && !config.anonymous
          ? group
            ? { answered_group_ids: mine.map((a) => keyOf(a).slice(2)) }
            : { answered_user_ids: mine.map((a) => a.user_id) }
          : {}),
      };
    }),
  };
}
