/** E-mail templates (SDD §14.1). zh-TW is primary; en lands fully with C-AUTH-05 (v1.1). */
import type { EmailTemplate } from '../enqueue';

export interface TemplateInput {
  name: string;
  /** Action link (absent for pure notifications). */
  link?: string;
  /** Link lifetime in hours, when relevant. */
  hours?: number;
}

type Locale = 'zh-TW' | 'en';
type Copy = { subject: string; lead: string; action?: string; note?: (i: TemplateInput) => string };

const COPY: Record<Locale, Record<EmailTemplate, Copy>> = {
  'zh-TW': {
    verify_email: {
      subject: 'UniCou：請驗證您的電子郵件',
      lead: '感謝註冊 UniCou，請點下方連結完成信箱驗證。',
      action: '驗證電子郵件',
      note: (i) => `連結 ${i.hours ?? 24} 小時內有效。`,
    },
    activate: {
      subject: 'UniCou：啟用您的帳號',
      lead: '您的老師已將您加入 UniCou 課程，請點下方連結設定密碼並啟用帳號。',
      action: '設定密碼',
      note: (i) => `連結 ${i.hours ?? 72} 小時內有效。`,
    },
    reset_password: {
      subject: 'UniCou：重設密碼',
      lead: '我們收到重設密碼的要求，請點下方連結設定新密碼。若不是您本人操作，請忽略此信。',
      action: '重設密碼',
      note: (i) => `連結 ${i.hours ?? 1} 小時內有效。`,
    },
    teacher_approved: { subject: 'UniCou：教師帳號已開通', lead: '您的教師帳號已開通，現在可以建立課程了。', action: '前往 UniCou' },
  },
  en: {
    verify_email: {
      subject: 'UniCou: verify your e-mail',
      lead: 'Thanks for signing up. Please confirm your e-mail address.',
      action: 'Verify e-mail',
      note: (i) => `This link is valid for ${i.hours ?? 24} hours.`,
    },
    activate: {
      subject: 'UniCou: activate your account',
      lead: 'Your teacher added you to a UniCou course. Set a password to activate your account.',
      action: 'Set password',
      note: (i) => `This link is valid for ${i.hours ?? 72} hours.`,
    },
    reset_password: {
      subject: 'UniCou: reset your password',
      lead: 'We received a password reset request. If it was not you, ignore this e-mail.',
      action: 'Reset password',
      note: (i) => `This link is valid for ${i.hours ?? 1} hour(s).`,
    },
    teacher_approved: {
      subject: 'UniCou: teacher account approved',
      lead: 'Your teacher account is approved. You can now create courses.',
      action: 'Open UniCou',
    },
  },
};

export function escapeHtml(s: string): string {
  return s.replace(/[&<>"']/g, (ch) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[ch] ?? ch);
}

export function renderTemplate(
  template: EmailTemplate,
  locale: Locale,
  input: TemplateInput,
): { subject: string; text: string; html: string } {
  const c = COPY[locale][template];
  const greeting = locale === 'en' ? `Hi ${input.name},` : `${input.name} 您好：`;
  const note = c.note?.(input);
  const text = [greeting, '', c.lead, ...(input.link ? ['', input.link] : []), ...(note ? ['', note] : [])].join('\n');
  const button = input.link && c.action ? `<p><a href="${escapeHtml(input.link)}">${escapeHtml(c.action)}</a></p>` : '';
  const html = `<!doctype html><html><body><p>${escapeHtml(greeting)}</p><p>${escapeHtml(c.lead)}</p>${button}${note ? `<p>${escapeHtml(note)}</p>` : ''}</body></html>`;
  return { subject: c.subject, text, html };
}
