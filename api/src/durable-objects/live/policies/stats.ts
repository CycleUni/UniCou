/**
 * Activity statistics (T-LIVE-04/05) — pure, shared by the DO (live) and the D1 path (closed), so both
 * sources produce identical shapes. Anonymous activities never carry respondent ids (D-05).
 */
import type { ActivityConfig } from '../units/activity';

export interface StatAnswer {
  item_id: string;
  user_id: string;
  answer_json: string;
  is_correct: number | null;
}

export interface ItemStats {
  item_id: string;
  type: string;
  answered_count: number;
  option_counts: Record<string, number>;
  correct_count: number | null;
  answered_user_ids?: string[];
}

export interface ActivityStats {
  answered_count: number;
  roster_count: number;
  items: ItemStats[];
}

export function computeStats(
  config: Pick<ActivityConfig, 'items' | 'anonymous' | 'roster_count'>,
  answers: readonly StatAnswer[],
  opts: { includeUsers: boolean },
): ActivityStats {
  const respondents = new Set(answers.map((a) => a.user_id));
  return {
    answered_count: respondents.size,
    roster_count: config.roster_count,
    items: config.items.map((item) => {
      const mine = answers.filter((a) => a.item_id === item.id);
      const counts: Record<string, number> = Object.fromEntries(item.options.map((o) => [o.id, 0]));
      for (const a of mine) {
        const parsed = JSON.parse(a.answer_json) as { options?: string[] };
        for (const id of parsed.options ?? []) if (id in counts) counts[id] = (counts[id] ?? 0) + 1;
      }
      const hasKey = item.options.some((o) => o.is_correct);
      return {
        item_id: item.id,
        type: item.type,
        answered_count: mine.length,
        option_counts: counts,
        correct_count: hasKey ? mine.filter((a) => a.is_correct === 1).length : null,
        ...(opts.includeUsers && !config.anonymous ? { answered_user_ids: mine.map((a) => a.user_id) } : {}),
      };
    }),
  };
}
