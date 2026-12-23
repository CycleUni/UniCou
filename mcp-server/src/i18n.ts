import type { McpErrorCode, McpKind, McpScope } from '../../api/src/mcp/contract';

export type Locale = 'zh-TW' | 'en';
type Text = Record<Locale, string>;

/** The first Chinese or English in Accept-Language, which browsers send in order of preference. */
export function localeOf(request: Request): Locale {
  const first = /\b(zh|en)\b/i.exec(request.headers.get('Accept-Language') ?? 'zh')?.[1] ?? 'en';
  return first.toLowerCase() === 'zh' ? 'zh-TW' : 'en';
}

export const SERVER_NAMES: Record<McpKind, Text> = {
  student: { 'zh-TW': 'UniCou 學生', en: 'UniCou for students' },
  teacher: { 'zh-TW': 'UniCou 教師', en: 'UniCou for teachers' },
  admin: { 'zh-TW': 'UniCou 管理員', en: 'UniCou for administrators' },
};

/** `students`: the scope hands over personal data of other people; the consent page says so. */
export const SCOPES: Record<McpScope, { label: Text; detail: Text; students?: true }> = {
  'student:read': {
    label: { 'zh-TW': '課程、作業與公告', en: 'Courses, assignments and announcements' },
    detail: {
      'zh-TW': '讀取你修的課、課表、作業說明、期限與公告。',
      en: 'Read your courses, timetable, assignment instructions, due dates and announcements.',
    },
  },
  'student:records': {
    label: { 'zh-TW': '你的成績與出席', en: 'Your grades and attendance' },
    detail: {
      'zh-TW': '讀取你自己的成績、作業評語、出席、作答統計與讀書計畫。',
      en: 'Read your own grades, assignment feedback, attendance, answer statistics and study plan.',
    },
  },
  'student:plan': {
    label: { 'zh-TW': '新增考試到讀書計畫', en: 'Add exams to your study plan' },
    detail: {
      'zh-TW': '在你自己的讀書計畫加入考試日期，別人看不到。',
      en: 'Add exam dates to your own study plan. Nobody else sees them.',
    },
  },
  'teacher:read': {
    label: { 'zh-TW': '課程、題目與統計', en: 'Courses, questions and statistics' },
    detail: {
      'zh-TW': '讀取你教的課、題目與正解、作業、公告和全班統計，不含個別學生的資料。',
      en: 'Read the courses you teach, questions with their answers, assignments, announcements and class statistics. No data about individual students.',
    },
  },
  'teacher:students': {
    label: { 'zh-TW': '學生名單、成績與作答', en: 'Student roster, grades and answers' },
    detail: {
      'zh-TW': '讀取學生的姓名、學號、出席、成績、作答、繳交紀錄與學習預警。',
      en: 'Read student names, student numbers, attendance, grades, answers, submissions and early warnings.',
    },
    students: true,
  },
  'teacher:draft': {
    label: { 'zh-TW': '建立題目與作業草稿', en: 'Create question and assignment drafts' },
    detail: {
      'zh-TW': '只建立草稿，學生看不到，由你在 UniCou 檢查後開放。',
      en: 'Drafts only. Students see nothing until you review and open them in UniCou.',
    },
  },
  'teacher:announce': {
    label: { 'zh-TW': '發布公告', en: 'Publish announcements' },
    detail: {
      'zh-TW': '以你的名義發布公告，並立即通知全班，無法收回通知。',
      en: 'Publish announcements in your name. The whole class is notified at once, and a notification cannot be taken back.',
    },
  },
  'admin:read': {
    label: { 'zh-TW': '統計、學校與課程', en: 'Statistics, schools and courses' },
    detail: {
      'zh-TW': '讀取使用量統計、學校與課程清單。',
      en: 'Read usage statistics and the lists of schools and courses.',
    },
  },
  'admin:people': {
    label: { 'zh-TW': '使用者與教師申請', en: 'Users and teacher applications' },
    detail: {
      'zh-TW': '搜尋使用者，讀取姓名與角色（不含 Email）；讀取教師申請，含申請人的 Email。',
      en: "Search users and read their names and roles, without email addresses; read teacher applications, including the applicant's email address.",
    },
    students: true,
  },
  'admin:audit': {
    label: { 'zh-TW': '稽核紀錄', en: 'Audit log' },
    detail: {
      'zh-TW': '讀取誰在什麼時候做了什麼操作（限平台管理員）。',
      en: 'Read who did what and when (platform administrators only).',
    },
    students: true,
  },
};

/** The consent page. `{app}` is the client's name. */
export const CONSENT = {
  'zh-TW': {
    title: '連接 AI 工具',
    heading: '要讓「{app}」連接 UniCou 嗎？',
    app: 'AI 工具',
    verified: '網域已確認',
    unverified: '未驗證：這個名稱由對方自己填寫',
    server: '連接到',
    returns: '完成後回到',
    loopback: '完成後會回到這台電腦上的程式。只有在你剛才自己從那個程式開始連接時才繼續。',
    scopes: '允許它做什麼',
    required: '必要',
    requested: '這個工具要求了這一項',
    personal: '包含其他人的個人資料',
    notice: '你勾選的資料會送到「{app}」，並依它自己的政策處理，UniCou 無法控制。包含他人個人資料時，請先確認你的學校允許。',
    next: '下一步會用 CycleUni 帳號登入。',
    approve: '同意並繼續',
    deny: '取消',
  },
  en: {
    title: 'Connect an AI app',
    heading: 'Let “{app}” connect to UniCou?',
    app: 'AI app',
    verified: 'domain confirmed',
    unverified: 'Not verified: the app chose this name itself',
    server: 'Connects to',
    returns: 'Returns to',
    loopback:
      'You will be sent back to a program on this computer. Continue only if you just started connecting from that program yourself.',
    scopes: 'What it may do',
    required: 'Required',
    requested: 'The app asked for this',
    personal: 'Includes other people’s personal data',
    notice:
      'The data you tick is sent to “{app}” and handled under its own policy, which UniCou does not control. Where it includes other people’s personal data, check that your school allows this first.',
    next: 'Next you sign in with your CycleUni account.',
    approve: 'Agree and continue',
    deny: 'Cancel',
  },
} satisfies Record<Locale, Record<string, string>>;

export type PageError = McpErrorCode | 'invalid_request' | 'client_unreachable' | 'rate_limited' | 'internal';

const ERRORS: Record<PageError, { title: Text; body: Text }> = {
  disabled: {
    title: { 'zh-TW': '目前無法連接', en: 'Connections are switched off' },
    body: { 'zh-TW': 'UniCou 目前沒有開放連接 AI 工具。', en: 'UniCou does not accept connections from AI apps at the moment.' },
  },
  invalid_code: {
    title: { 'zh-TW': '登入已過期', en: 'The sign-in expired' },
    body: { 'zh-TW': '請回到 AI 工具重新連接一次。', en: 'Go back to the AI app and connect again.' },
  },
  // Replaced by ROLE_ERRORS where the server is known.
  role_not_allowed: {
    title: { 'zh-TW': '這個帳號不能使用', en: 'This account cannot be used here' },
    body: { 'zh-TW': '請改用符合身分的帳號。', en: 'Use an account with the right role.' },
  },
  terms_required: {
    title: { 'zh-TW': '請先同意 UniCou 條款', en: 'Accept the UniCou terms first' },
    body: {
      'zh-TW': '先登入 UniCou 並同意服務條款，再回到 AI 工具重新連接。',
      en: 'Sign in to UniCou and accept the terms, then connect again from the AI app.',
    },
  },
  passkey_required: {
    title: { 'zh-TW': '需要使用通行密鑰登入', en: 'A passkey is required' },
    body: {
      'zh-TW': '管理員必須以通行密鑰登入。請回到 AI 工具重新連接，並在登入時使用通行密鑰。',
      en: 'Administrators must sign in with a passkey. Connect again from the AI app and use your passkey to sign in.',
    },
  },
  account_disabled: {
    title: { 'zh-TW': '帳號已停用', en: 'This account is disabled' },
    body: { 'zh-TW': '這個帳號目前無法使用 UniCou。', en: 'This account cannot use UniCou at the moment.' },
  },
  revoked: {
    title: { 'zh-TW': '連線已結束', en: 'The connection has ended' },
    body: { 'zh-TW': '請回到 AI 工具重新連接一次。', en: 'Go back to the AI app and connect again.' },
  },
  forbidden: {
    title: { 'zh-TW': '無法完成連接', en: 'The connection was refused' },
    body: { 'zh-TW': '請回到 AI 工具重新連接一次。', en: 'Go back to the AI app and connect again.' },
  },
  unavailable: {
    title: { 'zh-TW': 'UniCou 暫時無法使用', en: 'UniCou is temporarily unavailable' },
    body: { 'zh-TW': '請稍候幾分鐘，再從 AI 工具重新連接。', en: 'Wait a few minutes, then connect again from the AI app.' },
  },
  invalid_request: {
    title: { 'zh-TW': '這個連接請求無效', en: 'This request is not valid' },
    body: {
      'zh-TW': '它可能已經過期、已經用過，或在另一個瀏覽器開始。請回到 AI 工具重新連接一次。',
      en: 'It may have expired, been used already, or been started in another browser. Go back to the AI app and connect again.',
    },
  },
  client_unreachable: {
    title: { 'zh-TW': '無法確認這個 AI 工具', en: 'The AI app could not be verified' },
    body: {
      'zh-TW': 'UniCou 讀不到這個工具公開的資料，因此不能連接。請稍後再試，或聯絡該工具的開發者。',
      en: 'UniCou could not read the information the app publishes about itself. Try again later, or contact the app’s developer.',
    },
  },
  rate_limited: {
    title: { 'zh-TW': '嘗試次數太多', en: 'Too many attempts' },
    body: { 'zh-TW': '請等一分鐘再試。', en: 'Wait a minute and try again.' },
  },
  internal: {
    title: { 'zh-TW': '發生錯誤', en: 'Something went wrong' },
    body: { 'zh-TW': '請稍後再從 AI 工具重新連接。', en: 'Try connecting again from the AI app later.' },
  },
};

const ROLE_ERRORS: Partial<Record<McpKind, Text>> = {
  teacher: {
    'zh-TW': '你登入的帳號沒有任何教授的課程。請改用教師帳號，或改為連接學生端。',
    en: 'The account you signed in with does not teach any course. Use a teacher account, or connect to the student server instead.',
  },
  admin: {
    'zh-TW': '你登入的帳號不是管理員。請改用管理員帳號，或改為連接教師端或學生端。',
    en: 'The account you signed in with is not an administrator. Use an administrator account, or connect to the teacher or student server instead.',
  },
};

export function errorText(code: PageError, locale: Locale, kind?: McpKind): { title: string; body: string } {
  const text = ERRORS[code];
  const role = code === 'role_not_allowed' && kind ? ROLE_ERRORS[kind] : undefined;
  return { title: text.title[locale], body: (role ?? text.body)[locale] };
}

export const LINKS = {
  back: { 'zh-TW': '回到 AI 工具', en: 'Back to the AI app' },
  unicou: { 'zh-TW': '開啟 UniCou', en: 'Open UniCou' },
} satisfies Record<string, Text>;
