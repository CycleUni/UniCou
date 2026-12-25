/**
 * Structured notification text: producers pass a template plus its parameters, and inbox.ts renders
 * the frame in each recipient's locale at write time, so the stored title/body snapshot is already
 * in that recipient's language. Teacher-written content (announcement title/body, assignment and
 * exam names, discussion topic/body) is inserted as given and never translated.
 */

export type NotifyLocale = 'zh-TW' | 'en';

export type NotifyText =
  | { template: 'announcement'; title: string; body?: string | null }
  | {
      template:
        | 'assignment_published'
        | 'assignment_due_changed'
        | 'assignment_due_soon'
        | 'grade_published'
        | 'peer_assigned'
        | 'exam_open'
        | 'exam_time_changed';
      name: string;
    }
  | { template: 'grade_scheme_published' }
  | {
      template: 'export_done';
      exportKind: 'attendance' | 'grade_summary' | 'activity_result' | 'exam_scores' | 'weighted_grades';
    }
  | { template: 'discussion_reply'; topic: string; body: string }
  | { template: 'learning_alert'; count: number }
  | { template: 'student_no_conflict_join' }
  | { template: 'join_pending' }
  | { template: 'student_no_conflict_roster'; count: number }
  | { template: 'question_set_expiring'; count: number; title: string; days: number }
  | { template: 'site_notice'; zh: string; en: string };

const EXPORT_LABELS: Record<
  'attendance' | 'grade_summary' | 'activity_result' | 'exam_scores' | 'weighted_grades',
  Record<NotifyLocale, string>
> = {
  attendance: { 'zh-TW': '點名', en: 'Attendance' },
  grade_summary: { 'zh-TW': '成績總表', en: 'Grade summary' },
  activity_result: { 'zh-TW': '作答結果', en: 'Response results' },
  exam_scores: { 'zh-TW': '考卷成績', en: 'Exam scores' },
  weighted_grades: { 'zh-TW': '平時成績', en: 'Coursework grades' },
};

/** Render one notification's title/body frame in `locale`; content parameters pass through as given. */
export function renderNotifyText(text: NotifyText, locale: NotifyLocale): { title: string; body: string | null } {
  const en = locale === 'en';
  switch (text.template) {
    case 'announcement':
      return { title: text.title, body: text.body ?? null };
    case 'assignment_published':
      return { title: en ? `New assignment: ${text.name}` : `新作業：${text.name}`, body: null };
    case 'assignment_due_changed':
      return { title: en ? `Assignment deadline changed: ${text.name}` : `作業截止時間變更：${text.name}`, body: null };
    case 'assignment_due_soon':
      return { title: en ? `Assignment due soon: ${text.name}` : `作業即將截止：${text.name}`, body: null };
    case 'grade_published':
      return { title: en ? `Grades published: ${text.name}` : `成績已發布：${text.name}`, body: null };
    case 'grade_scheme_published':
      return { title: en ? 'Coursework grades published' : '平時成績已發布', body: null };
    case 'export_done': {
      const label = EXPORT_LABELS[text.exportKind][locale];
      return { title: en ? `Export complete: ${label}` : `匯出完成：${label}`, body: null };
    }
    case 'discussion_reply':
      return { title: en ? `Discussion reply: ${text.topic}` : `討論回覆：${text.topic}`, body: text.body };
    case 'peer_assigned':
      return { title: en ? `Peer review assigned: ${text.name}` : `互評指派：${text.name}`, body: null };
    case 'exam_open':
      return { title: en ? `Exam open: ${text.name}` : `考試開放作答：${text.name}`, body: null };
    case 'exam_time_changed':
      return { title: en ? `Exam time changed: ${text.name}` : `考試時間變更：${text.name}`, body: null };
    case 'learning_alert':
      return {
        title: en
          ? text.count === 1
            ? 'Learning alert: 1 student newly flagged'
            : `Learning alert: ${text.count} students newly flagged`
          : `學習預警：${text.count} 位學生新增預警`,
        body: null,
      };
    case 'student_no_conflict_join':
      return {
        title: en
          ? 'Student number conflict: a student joined with a student number already in use'
          : '學號衝突待裁決：有學生以已被使用的學號加入',
        body: null,
      };
    case 'join_pending':
      return {
        title: en ? 'A student joined the course; student number confirmation pending' : '有學生加入課程，學號待確認',
        body: null,
      };
    case 'student_no_conflict_roster':
      return {
        title: en
          ? `Student number conflicts to resolve (${text.count} ${text.count === 1 ? 'student' : 'students'})`
          : `學號衝突待裁決（${text.count} 人）`,
        body: null,
      };
    case 'question_set_expiring': {
      const one = text.count === 1;
      if (en)
        return {
          title: one
            ? `Question set to be deleted in ${text.days} days: ${text.title}`
            : `${text.count} question sets to be deleted in ${text.days} days`,
          body: one
            ? 'Nobody has used it for a year. Open it once to keep it.'
            : 'Nobody has used them for a year. Open the ones you want to keep.',
        };
      return {
        title: one ? `題目集將在 ${text.days} 天後清除：${text.title}` : `${text.count} 份題目集將在 ${text.days} 天後清除`,
        body: one ? '已經一年沒有人使用。想保留的話，打開一次就可以。' : '已經一年沒有人使用。想保留的題目集，打開一次就可以。',
      };
    }
    case 'site_notice':
      return { title: en && text.en !== '' ? text.en : text.zh, body: null };
  }
}
