import type { McpErrorCode, McpKind, McpScope } from '../../api/src/mcp/contract';

export type Locale = 'zh-TW' | 'en';
type Text = Record<Locale, string>;

/** The first Chinese or English in Accept-Language, which browsers send in order of preference. */
export function localeOf(request: Request): Locale {
  const first = /\b(zh|en)\b/i.exec(request.headers.get('Accept-Language') ?? 'zh')?.[1] ?? 'en';
  return first.toLowerCase() === 'zh' ? 'zh-TW' : 'en';
}

/** Above each group of permissions on the consent page. */
export const ROLES: Record<McpKind, Text> = {
  me: { 'zh-TW': '你自己的資料', en: 'Your own things' },
  student: { 'zh-TW': '你修的課', en: 'Courses you take' },
  teacher: { 'zh-TW': '你教的課與擔任助教的課', en: 'Courses you teach or assist' },
  admin: { 'zh-TW': '管理員', en: 'Administrator' },
};

/** `students`: the scope hands over personal data of other people; the consent page says so. */
export const SCOPES: Record<McpScope, { label: Text; detail: Text; students?: true }> = {
  'me:timetable': {
    label: { 'zh-TW': '你自己加的課', en: 'Classes you added yourself' },
    detail: {
      'zh-TW': '讀取、新增、修改和刪除你自己加進課表的課，包含最近刪掉的。每次修改都會標示在 App 裡，30 天內可以還原。',
      en: 'Read, add, change and delete the classes you added to your timetable, including recently deleted ones. Every change is marked in the app and can be taken back for 30 days.',
    },
  },
  'me:library': {
    label: { 'zh-TW': '題庫、複習與讀書計畫', en: 'Question sets, review and study plan' },
    detail: {
      'zh-TW':
        '讀取和編輯你自己的題庫（包含上傳題目的圖片）、複習進度、考試日期與提醒。修改會標示在 App 裡，大多可以在 30 天內還原；不能還原的會要求 AI 工具先列出內容再執行。',
      en: 'Read and edit your own question sets, including uploading pictures for them, review progress, exam dates and reminders. Changes are marked in the app, and most can be taken back for 30 days; for the rest the app has to list what it will do first.',
    },
  },
  'me:settings': {
    label: { 'zh-TW': '個人設定與通知', en: 'Settings and notifications' },
    detail: {
      'zh-TW': '讀取你的通知，修改語言、課表公開程度、通知與節次表等設定。不包含密碼、登入方式與刪除帳號。',
      en: 'Read your notifications and change settings such as language, who sees your timetable, notifications and class periods. Not passwords, sign-in methods or deleting the account.',
    },
  },
  'me:social': {
    label: { 'zh-TW': '好友與封鎖', en: 'Friends and blocking' },
    detail: {
      'zh-TW': '讀取好友與他們公開的課表，送出或接受邀請、移除好友、封鎖、檢舉。送出的邀請對方會收到。',
      en: 'Read your friends and the timetables they share, send or accept requests, remove friends, block and report people. They see the requests you send.',
    },
    students: true,
  },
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
  'student:work': {
    label: { 'zh-TW': '作業、課程與已公布的題目', en: 'Assignments, courses and published questions' },
    detail: {
      'zh-TW': '打開與回應作業回饋、加入或退出課程，讀取老師已公布的題目與你的作答。不能交作業、簽到、作答、考試或互評。',
      en: 'Open and respond to assignment feedback, join or leave courses, and read published questions with your answers. It cannot hand in work, check in, answer questions, take exams or review classmates.',
    },
  },
  'student:messages': {
    label: { 'zh-TW': '討論與私訊', en: 'Discussions and messages' },
    detail: {
      'zh-TW': '讀取並以你的名義發表討論、傳私訊給老師。送出後對方立即看得到。',
      en: 'Read and post in discussions and write to teachers in your name. Others see it at once.',
    },
    students: true,
  },
  'teacher:read': {
    label: { 'zh-TW': '課程、題目與統計', en: 'Courses, questions and statistics' },
    detail: {
      'zh-TW': '讀取你教的課、課表、題目與正解、作業、公告和全班統計，不含個別學生的資料。',
      en: 'Read the courses you teach, your timetable, questions with their answers, assignments, announcements and class statistics. No data about individual students.',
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
      'zh-TW': '只建立草稿（可以上傳題目的圖片），學生看不到，由你在 UniCou 檢查後開放。',
      en: 'Drafts only, with pictures for the questions. Students see nothing until you review and open them in UniCou.',
    },
  },
  'teacher:content': {
    label: { 'zh-TW': '編輯題目、考卷、作業與課程', en: 'Edit questions, exams, assignments and courses' },
    detail: {
      'zh-TW':
        '建立考卷與課程，修改、刪除與排程題目、作業和資料夾，發布作業（會通知全班），修改、隱藏或封存課程。每次修改都會標示在 App 裡，大多可在 30 天內還原。',
      en: 'Create exams and courses; change, delete and schedule questions, assignments and folders; publish assignments, which notifies the class; and change, hide or archive courses. Every change is marked in the app, and most can be taken back for 30 days.',
    },
  },
  'teacher:live': {
    label: { 'zh-TW': '上課與點名', en: 'Running a class and attendance' },
    detail: {
      'zh-TW':
        '開放和關閉題目與考試、公布答案與考試成績（會通知全班）、個別考試時間、點名與排程、修改出席紀錄、抽籤、課堂回饋與提問牆。學生立即看得到。',
      en: 'Open and close questions and exams, reveal answers and exam grades (which notifies the class), set individual exam times, take and schedule attendance, change attendance records, draw students, and run class feedback and the Q&A wall. Students see it at once.',
    },
    students: true,
  },
  'teacher:grades': {
    label: { 'zh-TW': '修改成績', en: 'Change grades' },
    detail: {
      'zh-TW':
        '評分、公布作業成績、更正答案、修改成績計算與預警，並讀取作答與繳交。每次修改都會標示在 App 裡；大多可在 30 天內還原，更正答案與關懷訊息不行。',
      en: 'Grade, release assignment scores, correct answer keys, change how grades are computed and early warnings, and read answers and submissions. Every change is marked in the app. Most can be taken back for 30 days; corrected answer keys and care messages cannot.',
    },
    students: true,
  },
  'teacher:roster': {
    label: { 'zh-TW': '修改名單、分組與助教', en: 'Change the roster, groups and assistants' },
    detail: {
      'zh-TW': '新增或移除學生、助教與共同教師，修改分組與加課碼，立即生效。每次修改都會標示在 App 裡，大多可在 30 天內還原。',
      en: 'Add or remove students, assistants and co-teachers, and change groups and the join code. It takes effect at once. Every change is marked in the app, and most can be taken back for 30 days.',
    },
    students: true,
  },
  'teacher:announce': {
    label: { 'zh-TW': '發布公告', en: 'Publish announcements' },
    detail: {
      'zh-TW': '以你的名義發布公告，並立即通知全班，無法收回通知。',
      en: 'Publish announcements in your name. The whole class is notified at once, and a notification cannot be taken back.',
    },
  },
  'teacher:messages': {
    label: { 'zh-TW': '討論、私訊與既有公告', en: 'Discussions, messages and existing announcements' },
    detail: {
      'zh-TW': '讀取討論與學生私訊，以你的名義回覆，修改或刪除公告與留言。送出後對方立即看得到。',
      en: 'Read discussions and messages from students, reply in your name, and edit or delete announcements and posts. Others see it at once.',
    },
    students: true,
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
  'admin:manage': {
    label: { 'zh-TW': '管理使用者、課程與學校', en: 'Manage users, courses and schools' },
    detail: {
      'zh-TW':
        '審核教師申請、處理檢舉、停用使用者，修改課程、學校、節次表與站內公告。不包含 SSO、名單來源等含金鑰的設定，也不能指派管理員。',
      en: 'Decide teacher applications and reports, suspend users, and change courses, schools, class periods and the site notice. Not settings with secrets such as SSO and roster sources, and not who is an administrator.',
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
    account: '你的帳號',
    returns: '完成後回到',
    loopback: '完成後會回到這台電腦上的程式。只有在你剛才自己從那個程式開始連接時才繼續。',
    scopes: '允許它做什麼',
    required: '必要',
    requested: '這個工具要求了這一項',
    personal: '包含其他人的個人資料',
    notice: '你勾選的資料會送到「{app}」，並依它自己的政策處理，UniCou 無法控制。包含他人個人資料時，請先確認你的學校允許。',
    admin: '給任何一項管理權限，下一步都要再登入一次，而且整個連線最長 8 小時。',
    approve: '同意並繼續',
    deny: '取消',
  },
  en: {
    title: 'Connect an AI app',
    heading: 'Let “{app}” connect to UniCou?',
    app: 'AI app',
    verified: 'domain confirmed',
    unverified: 'Not verified: the app chose this name itself',
    account: 'Your account',
    returns: 'Returns to',
    loopback:
      'You will be sent back to a program on this computer. Continue only if you just started connecting from that program yourself.',
    scopes: 'What it may do',
    required: 'Required',
    requested: 'The app asked for this',
    personal: 'Includes other people’s personal data',
    notice:
      'The data you tick is sent to “{app}” and handled under its own policy, which UniCou does not control. Where it includes other people’s personal data, check that your school allows this first.',
    admin: 'With any administrator permission you sign in once more next, and the whole connection lasts at most 8 hours.',
    approve: 'Agree and continue',
    deny: 'Cancel',
  },
} satisfies Record<Locale, Record<string, string>>;

export type PageError = McpErrorCode | 'other_account' | 'invalid_request' | 'client_unreachable' | 'rate_limited' | 'internal';

const ERRORS: Record<PageError, { title: Text; body: Text }> = {
  disabled: {
    title: { 'zh-TW': '目前無法連接', en: 'Connections are switched off' },
    body: { 'zh-TW': 'UniCou 目前沒有開放連接 AI 工具。', en: 'UniCou does not accept connections from AI apps at the moment.' },
  },
  invalid_code: {
    title: { 'zh-TW': '登入已過期', en: 'The sign-in expired' },
    body: { 'zh-TW': '請回到 AI 工具重新連接一次。', en: 'Go back to the AI app and connect again.' },
  },
  role_not_allowed: {
    title: { 'zh-TW': '你的身分剛才有變動', en: 'Your role has just changed' },
    body: { 'zh-TW': '請回到 AI 工具重新連接一次。', en: 'Go back to the AI app and connect again.' },
  },
  other_account: {
    title: { 'zh-TW': '兩次登入的帳號不同', en: 'You signed in with another account' },
    body: {
      'zh-TW': '再次登入時要用同一個帳號。請回到 AI 工具重新連接一次。',
      en: 'The second sign-in must use the same account. Go back to the AI app and connect again.',
    },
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

export function errorText(code: PageError, locale: Locale): { title: string; body: string } {
  const { title, body } = ERRORS[code];
  return { title: title[locale], body: body[locale] };
}

export const LINKS = {
  back: { 'zh-TW': '回到 AI 工具', en: 'Back to the AI app' },
  unicou: { 'zh-TW': '開啟 UniCou', en: 'Open UniCou' },
} satisfies Record<string, Text>;
