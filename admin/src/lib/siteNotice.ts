import { t } from './i18n';
import { confirmDialog, fmtTime } from './ui';

export interface NoticeDraft {
  level: 'info' | 'warning';
  message_zh: string;
  message_en: string;
  ends_at: number | null;
}

/** Builds the pre-publish confirmation text summarizing impact, content, and withdrawal schedule. */
export function publishConfirmMessage(draft: NoticeDraft): string {
  const levelLabel = t(draft.level === 'warning' ? '維護或服務異常' : '一般公告');
  const enText = draft.message_en || t('未填寫（顯示中文）');
  const endsText = draft.ends_at !== null ? fmtTime(draft.ends_at) : t('無（不自動撤下）');
  return [
    t('發布後，所有使用者將立即看到此公告。確定要發布嗎？'),
    t('類型：{value}', { value: levelLabel }),
    t('中文內容：{value}', { value: draft.message_zh }),
    t('英文內容：{value}', { value: enText }),
    t('自動撤下時間：{value}', { value: endsText }),
  ].join('\n');
}

/** Prompts for confirmation before calling the publish handler; returns null when declined. */
export async function confirmAndPublishNotice<T>(
  draft: NoticeDraft,
  send: (body: NoticeDraft) => Promise<T>,
): Promise<T | null> {
  if (!(await confirmDialog(publishConfirmMessage(draft), t('發布')))) return null;
  return send(draft);
}
