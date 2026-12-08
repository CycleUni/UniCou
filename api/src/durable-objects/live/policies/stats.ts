/**
 * Activity statistics (T-LIVE-04/05) — pure, shared by the DO (live) and the D1 path (closed), so both
 * sources produce identical shapes. Anonymous activities never carry respondent ids (D-05).
 */
import type { ActivityConfig } from '../units/activity';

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
  opts: { includeUsers: boolean },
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
      for (const a of mine) {
        const parsed = JSON.parse(a.answer_json) as { options?: string[]; other?: string };
        for (const id of parsed.options ?? []) if (id in counts) counts[id] = (counts[id] ?? 0) + 1;
        if (typeof parsed.other === 'string') other++;
      }
      // T-EXAM-07: an exam text item with a key is marked too.
      const hasKey = item.options.some((o) => o.is_correct) || (item.type === 'text' && (item.correct_text ?? null) !== null);
      return {
        item_id: item.id,
        type: item.type,
        answered_count: mine.length,
        option_counts: counts,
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
