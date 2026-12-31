/**
 * School review pack / data trust pack (SDD §22.44): one self-contained HTML document a school's reviewers can read and print.
 * Rules for editing it: every statement names where it comes from (the basis column or a note), numbers are read from
 * POLICY (never typed in), whether an optional third party is on is read from this deployment's settings (names only,
 * never values), and nothing claims a certification or a legal conclusion. A new outbound call or a new cleanup step
 * belongs here too (test/services/trustPack.test.ts checks the outbound hosts).
 *
 * Every report string is a zh/en pair picked with localized(); the default locale keeps the Chinese output unchanged.
 * Proper nouns (UniCou, CycleUni, service names, source paths) and numbers are shared by both versions.
 */
import { desc } from 'drizzle-orm';
import { strToU8, zipSync } from 'fflate';
import { auditEvents, createDb } from '../../db';
import type { Env } from '../../env';
import { toCsv } from '../../lib/csv';
import { localized, type UiLocale } from '../../lib/localeText';
import { POLICY } from '../../lib/policy';
import { DAY, HOUR, MINUTE } from '../../lib/time';
import { appleAudiences } from '../accounts/apple';
import { parseServiceAccount } from '../notify/fcm';

/** Picks one side of a zh/en template pair for a locale; bound once per function so pairs stay side by side. */
type Text = (zh: string, en: string) => string;
const text =
  (locale: UiLocale): Text =>
  (zh, en) =>
    localized(locale, zh, en);

export interface Processor {
  name: string;
  /** Hosts the Worker, the web App or the admin console contact for it. */
  hosts: string[];
  /** Whether this deployment's settings turn it on. */
  enabled: boolean;
  purpose: string;
  data: string;
  source: string;
}

const set = (v: string | undefined): boolean => (v?.trim() ?? '') !== '';

export function processors(env: Env, locale: UiLocale = 'zh-TW'): Processor[] {
  const t = text(locale);
  const uniauth = env.AUTH_BACKEND === 'uniauth';
  const push = parseServiceAccount(env.FCM_SERVICE_ACCOUNT) !== null;
  return [
    {
      name: t(
        'Cloudflare（Workers、Hyperdrive、KV、R2、Durable Objects、Queues、Analytics Engine、Workers Logs）',
        'Cloudflare (Workers, Hyperdrive, KV, R2, Durable Objects, Queues, Analytics Engine, Workers Logs)',
      ),
      hosts: ['api.cloudflare.com'],
      enabled: true,
      purpose: t(
        '主機、資料庫連線、檔案儲存、即時課堂、背景工作、限流、日誌與用量統計',
        'Hosting, database connections, file storage, live classes, background jobs, rate limiting, logs, and usage statistics',
      ),
      data: t(
        '系統內全部資料都經過 Cloudflare；檔案、快取與進行中的課堂存放在 Cloudflare。日誌每筆請求記路由、狀態、耗時與已登入者的使用者 ID；活躍人數統計記使用者 ID、學校 ID、角色。設定檔未指定資料儲存地區。',
        'All data in the system passes through Cloudflare; files, caches, and classes in progress are stored there. Each request log records the route, status, duration, and the signed-in user ID; active-user statistics record the user ID, school ID, and role. The configuration does not specify a data storage region.',
      ),
      source: t(
        'api/wrangler.jsonc、api/src/middleware/observe.ts、api/src/services/admin/activity.ts',
        'api/wrangler.jsonc, api/src/middleware/observe.ts, api/src/services/admin/activity.ts',
      ),
    },
    {
      name: t('Neon（Postgres 資料庫）', 'Neon (Postgres database)'),
      hosts: [],
      enabled: true,
      purpose: t(
        '主資料庫：帳號資料、課程、名冊、作答、成績、出席與稽核紀錄',
        'Main database: account data, courses, rosters, answers, grades, attendance, and the audit log',
      ),
      data: t(
        '系統內全部文字資料，含姓名、email、學號。上傳的檔案不在這裡。資料庫所在地區由營運者建立專案時選定，程式碼看不出來：【待填】。',
        'All text data in the system, including names, email addresses, and student numbers. Uploaded files are not stored here. The database region was chosen when the operator created the project and cannot be told from the code: [To be completed].',
      ),
      source: t('docs/database.md、api/wrangler.jsonc（hyperdrive）', 'docs/database.md, api/wrangler.jsonc (hyperdrive)'),
    },
    {
      name: t('Google Identity Services 腳本', 'Google Identity Services script'),
      hosts: ['accounts.google.com'],
      enabled: set(env.GOOGLE_CLIENT_ID),
      purpose: t('網頁版 Google 登入按鈕使用的腳本', 'The script behind the Google sign-in button in the web app'),
      data: t(
        '網頁版 App 顯示 Google 登入按鈕時，瀏覽器會向 Google 下載此腳本，Google 因此會收到使用者的 IP 與瀏覽器資訊。',
        "The browser downloads this script from Google when the web app shows the Google sign-in button, so Google receives the user's IP address and browser information.",
      ),
      source: t(
        'app/tool/gen_headers.dart（設定 GOOGLE_CLIENT_ID 時 CSP 才允許）',
        'app/tool/gen_headers.dart (the CSP allows it only with GOOGLE_CLIENT_ID)',
      ),
    },
    {
      name: t('Google 登入', 'Google sign-in'),
      hosts: ['www.googleapis.com'],
      enabled: set(env.GOOGLE_CLIENT_ID),
      purpose: t('以 Google 帳號登入', 'Sign-in with a Google account'),
      data: t(
        '使用者在 Google 端完成登入，UniCou 收到 ID Token（含 email、姓名）。伺服器向 Google 下載公鑰時不傳送使用者資料。',
        'The user signs in on Google\u2019s side, and UniCou receives an ID token (including email and name). The server sends no user data when it downloads public keys from Google.',
      ),
      source: 'api/src/services/accounts/google.ts',
    },
    {
      name: 'Sign in with Apple',
      hosts: ['appleid.apple.com', 'appleid.cdn-apple.com'],
      enabled: appleAudiences(env).length > 0,
      purpose: t('以 Apple 帳號登入', 'Sign-in with an Apple account'),
      data: t(
        '使用者在 Apple 端完成登入，UniCou 收到 ID Token。伺服器向 Apple 下載公鑰時不傳送使用者資料。',
        'The user signs in on Apple\u2019s side, and UniCou receives an ID token. The server sends no user data when it downloads public keys from Apple.',
      ),
      source: t('api/src/services/accounts/apple.ts、app/lib/shared/apple/', 'api/src/services/accounts/apple.ts, app/lib/shared/apple/'),
    },
    {
      name: t(
        'Google Firebase Cloud Messaging（iOS 另經 Apple 推播服務）',
        'Google Firebase Cloud Messaging (on iOS, also via the Apple push service)',
      ),
      hosts: ['fcm.googleapis.com', 'oauth2.googleapis.com'],
      enabled: push,
      purpose: t('手機 App 推播', 'Push notifications for the mobile app'),
      data: t(
        '裝置推播權杖、通知標題（課程名稱）與內文（公告或題目標題；教師寫給單一學生的關懷訊息全文；給教師的預警人數；教師申請結果）、相關資料的 ID。不含作答內容與分數欄位。',
        'Device push tokens, notification titles (course names) and bodies (announcement or question titles; the full text of a care message a teacher writes to an individual student; early-warning headcounts for teachers; teacher application results), and the IDs of the related records. Answer content and score fields are not included.',
      ),
      source: t(
        'api/src/services/notify/push.ts、fcm.ts、services/alerts/alerts.ts（sendCare）',
        'api/src/services/notify/push.ts, fcm.ts, services/alerts/alerts.ts (sendCare)',
      ),
    },
    {
      name: 'Google Analytics 4',
      hosts: ['www.googletagmanager.com', '*.google-analytics.com'],
      enabled: set(env.GA_MEASUREMENT_ID),
      purpose: t('網頁版使用量分析', 'Usage analytics for the web app'),
      data: t(
        '頁面路徑（網址中的 UUID 與加課碼以代號取代，公開個人頁的使用者名稱也以代號取代）、登入／加課／簽到／作答等事件名稱、是否登入與角色。不傳使用者 ID。另有 Google 腳本自行蒐集的瀏覽器資訊與 Cookie。設有 GA_GATEWAY_PATH 時，腳本與數據經由本站網址、由 Cloudflare 轉送給 Google，瀏覽器會在這些請求附上本站的 Cookie（含登入 Cookie）；Google 說明非 Google 的 Cookie 會被丟棄，不處理也不儲存，本專案未能驗證。',
        'Page paths (UUIDs and course join codes in URLs are replaced with placeholders, as are usernames on public profile pages), event names such as sign-in, course join, attendance, and answering, and whether the user is signed in and their role. No user ID is sent. The Google script also collects browser information and cookies on its own. When GA_GATEWAY_PATH is set, the script and its data travel through this site\u2019s own address and Cloudflare passes them on to Google; the browser attaches this site\u2019s cookies, the sign-in cookie included, to those requests. Google states that non-Google cookies are dropped and neither processed nor stored; this project has not been able to verify it.',
      ),
      source: t(
        'app/web/analytics.js、app/lib/core/analytics/analytics.dart',
        'app/web/analytics.js, app/lib/core/analytics/analytics.dart',
      ),
    },
    {
      name: t('Microsoft Clarity（畫面錄製分析）', 'Microsoft Clarity (session-recording analytics)'),
      hosts: ['www.clarity.ms', '*.clarity.ms', 'c.bing.com'],
      enabled: set(env.CLARITY_PROJECT_ID),
      purpose: t('網頁版操作錄製與熱點分析', 'Session recording and heatmap analysis for the web app'),
      data: t(
        'App 要求 Clarity 在所有有內容的頁面暫停畫面錄製（只有空白的啟動畫面例外）。腳本只在空白的啟動畫面載入，載入後仍會送出事件名稱、是否登入與角色，另有 Clarity 自行蒐集的瀏覽器資訊與 Cookie。暫停的實際效果由 Microsoft 的腳本決定，本專案未能驗證。',
        'The app asks Clarity to pause session recording on every page with content (only the blank splash screen is excepted). The script is loaded only on that blank screen; once loaded, it still sends event names and whether the user is signed in and their role, and Clarity also collects browser information and cookies on its own. The actual effect of pausing is determined by Microsoft\u2019s script and has not been verified by this project.',
      ),
      source: t(
        'app/web/analytics.js、app/lib/core/analytics/analytics.dart（isSensitivePath）',
        'app/web/analytics.js, app/lib/core/analytics/analytics.dart (isSensitivePath)',
      ),
    },
    {
      name: 'Cloudflare Web Analytics',
      hosts: ['static.cloudflareinsights.com'],
      enabled: env.CF_WEB_ANALYTICS === '1',
      purpose: t('網頁版流量與載入速度統計', 'Traffic and page-speed statistics for the web app'),
      data: t(
        '由 Cloudflare 自動加入網頁的腳本送出：頁面路徑（不含 query 與 #，但路徑中的課程代號、公開個人頁的使用者名稱會照原樣送出）、來源頁、載入時間與瀏覽器類型。腳本不使用 Cookie。管理後台與示範站不載入。',
        'Sent by a script Cloudflare adds to the page: the page path (without query or fragment, but course ids and usernames of public profiles in the path are sent as they are), referring page, load timings, and browser type. The script uses no cookies. It is not loaded in the admin console or the demo.',
      ),
      source: t('api/wrangler.jsonc、app/tool/gen_headers.dart', 'api/wrangler.jsonc, app/tool/gen_headers.dart'),
    },
    {
      name: t('Sentry（錯誤回報）', 'Sentry (error reporting)'),
      hosts: [t('SENTRY_DSN 指定的主機', 'The host specified by SENTRY_DSN')],
      enabled: set(env.SENTRY_DSN),
      purpose: t('伺服器錯誤追蹤', 'Server error tracking'),
      data: t(
        '例外訊息、路由、版本、使用者 ID。請求內容、Cookie、標頭與查詢字串在送出前移除；其餘由 Sentry SDK 附帶的資訊（例如請求網址路徑）仍會送出。',
        'Exception messages, routes, version, and user IDs. Request bodies, cookies, headers, and query strings are removed before sending; other information attached by the Sentry SDK (such as the request URL path) is still sent.',
      ),
      source: 'api/src/lib/sentry.ts',
    },
    {
      name: t(
        'UniAuth（CycleUni 共用帳號平台）與其寄信服務 Mailjet',
        'UniAuth (the shared CycleUni account platform) and its mail service, Mailjet',
      ),
      hosts: ['UniAuth Service Binding', t('api.mailjet.com（由 UniAuth 呼叫）', 'api.mailjet.com (called by UniAuth)')],
      enabled: uniauth,
      purpose: t('帳號、登入、註冊、密碼重設與帳號信件', 'Accounts, sign-in, registration, password resets, and account email'),
      data: t(
        '登入時的 email、密碼或 Google／Apple 憑證、IP；邀請名單時的 email 與姓名。帳號信件由 UniAuth 透過 Mailjet 寄出。UniCou 本身不寄信。',
        'At sign-in, the email address, password or Google/Apple credential, and IP address; for roster invites, email addresses and names. Account email is sent by UniAuth through Mailjet. UniCou itself sends no email.',
      ),
      source: t(
        'api/src/lib/uniauth.ts、api/src/services/accounts/uniauth.ts；Mailjet 見 UniAuth 專案的 wrangler.jsonc 與 src/mail/queue.ts',
        'api/src/lib/uniauth.ts, api/src/services/accounts/uniauth.ts; for Mailjet, see wrangler.jsonc and src/mail/queue.ts in the UniAuth project',
      ),
    },
  ];
}

export interface Retention {
  category: string;
  items: string;
  retention: string;
  source: string;
}

const days = (t: Text, ms: number): string => {
  const n = Math.round(ms / DAY);
  return t(`${n} 天`, `${n} ${n === 1 ? 'day' : 'days'}`);
};
const hours = (t: Text, ms: number): string => {
  const n = Math.round(ms / HOUR);
  return t(`${n} 小時`, `${n} ${n === 1 ? 'hour' : 'hours'}`);
};
const minutes = (t: Text, ms: number): string => {
  const n = Math.round(ms / MINUTE);
  return t(`${n} 分鐘`, `${n} ${n === 1 ? 'minute' : 'minutes'}`);
};

export function retentionRows(locale: UiLocale = 'zh-TW'): Retention[] {
  const t = text(locale);
  return [
    {
      category: t('帳號資料', 'Account data'),
      items: t(
        'email、姓名、學號、使用者名稱、密碼雜湊、學校、語言、個人題目集與練習結果',
        'Email, name, student number, username, password hash, school, language, personal question sets and practice results',
      ),
      retention: t(
        '保留到本人刪除帳號。刪除時清除 email、姓名、預設學號、密碼、使用者名稱、登入方式（含 passkey）、個人題目集，以及各課程名冊中的學號；課程紀錄（作答、成績、出席、繳交的作業）保留，顯示為「已刪除的使用者」。',
        'Kept until the person deletes the account. Deletion clears the email, name, default student number, password, username, sign-in methods (including passkeys), personal question sets, and the student number in every course roster; course records (answers, grades, attendance, submitted homework) are kept (shown as \u201cDeleted user\u201d).',
      ),
      source: 'services/accounts/deletion.ts',
    },
    {
      category: t('可還原的舊內容', 'Earlier versions that can be put back'),
      items: t(
        '改過或刪掉的自訂課表；透過 AI 工具（MCP）修改的項目與修改前後的內容，可能包含學生姓名與成績',
        'Edited or deleted classes of a personal timetable; what was changed through an AI tool (MCP), with the content before and after, which can include students’ names and grades',
      ),
      retention: t(
        `${days(t, POLICY.AI_CHANGE_RETENTION)}後刪除；本人刪除帳號或教師刪除課程時一併刪除。`,
        `Deleted after ${days(t, POLICY.AI_CHANGE_RETENTION)}, or with the account or the course.`,
      ),
      source: 'POLICY.TIMETABLE_HISTORY_RETENTION, POLICY.AI_CHANGE_RETENTION',
    },
    {
      category: t('尚未啟用的邀請帳號', 'Invited accounts not yet activated'),
      items: t('名單匯入或邀請助教時預建的帳號', 'Accounts pre-created by roster import or teaching-assistant invites'),
      retention: t(
        `${days(t, POLICY.INVITE_TTL)}未啟用即刪除；課程仍在上課時自動展延。`,
        `Deleted if not activated within ${days(t, POLICY.INVITE_TTL)}; automatically extended while the course is still running.`,
      ),
      source: t('services/accounts/invitations.ts；POLICY.INVITE_TTL', 'services/accounts/invitations.ts; POLICY.INVITE_TTL'),
    },
    {
      category: t('教學紀錄', 'Teaching records'),
      items: t(
        '課程、名冊、分組、點名結果、題目與作答、成績、作業與檔案、公告、討論',
        'Courses, rosters, groups, attendance results, questions and answers, grades, assignments and files, announcements, discussions',
      ),
      retention: t(
        '沒有自動到期（作業檔案與學號另有期限，見下列）。教師刪除整門課程後，下一次清理會永久刪除該課程的全部紀錄與檔案，無法復原；只刪除單一活動時，註冊帳號在該活動的作答與成績仍留在資料庫，直到課程被刪除。',
        'No automatic expiry (homework files and student numbers have their own limits, below). When a teacher deletes a whole course, the next cleanup permanently deletes all of its records and files, with no way back; when only one activity is deleted, registered accounts\u2019 answers and scores in it stay in the database until the course is deleted.',
      ),
      source: t(
        'jobs/purgeCourses.ts、jobs/deletedData.ts、services/courses/lifecycle.ts',
        'jobs/purgeCourses.ts, jobs/deletedData.ts, services/courses/lifecycle.ts',
      ),
    },
    {
      category: t('刪除單一活動時會清除的部分', 'What is cleared when a single activity is deleted'),
      items: t('考試監控事件與紀錄、SEB 頁面紀錄', 'Exam monitoring events and records, SEB page records'),
      retention: t('下一次每日清理時移除（資料量大時分批）。', 'Removed at the next daily cleanup (in batches when the volume is large).'),
      source: t('jobs/deletedData.ts、jobs/cleanup.ts', 'jobs/deletedData.ts, jobs/cleanup.ts'),
    },
    {
      category: t('學生繳交的作業檔案', 'Homework files students hand in'),
      items: t(
        '上傳的作業檔案（成績、評語與繳交紀錄不在此列）',
        'Uploaded homework files (not the grades, feedback, or submission records)',
      ),
      retention: t(
        `截止日（沒有截止日則為建立日）後 ${POLICY.HW_FILE_RETENTION_DAYS} 天刪除；教師可延長一次，最長 ${POLICY.HW_FILE_MAX_KEEP_DAYS} 天。刪除前 ${POLICY.HW_FILE_NOTICE_DAYS} 天通知教師。`,
        `Deleted ${POLICY.HW_FILE_RETENTION_DAYS} days after the due date (or the creation date when there is none); teachers may extend once, up to ${POLICY.HW_FILE_MAX_KEEP_DAYS} days in all. Teachers are notified ${POLICY.HW_FILE_NOTICE_DAYS} days before.`,
      ),
      source: t('services/assignments/fileRetention.ts；POLICY.HW_FILE_*', 'services/assignments/fileRetention.ts; POLICY.HW_FILE_*'),
    },
    {
      category: t('離開或封存課程後的學號', 'Student numbers after leaving or archiving a course'),
      items: t('課程名冊中的學號', 'The student number in a course roster'),
      retention: t(
        `學生退出或被移除 ${days(t, POLICY.STUDENT_NO_REMOVED_RETENTION)}後、課程封存 ${days(t, POLICY.STUDENT_NO_ARCHIVED_RETENTION)}後清除。`,
        `Cleared ${days(t, POLICY.STUDENT_NO_REMOVED_RETENTION)} after the student leaves or is removed, and ${days(t, POLICY.STUDENT_NO_ARCHIVED_RETENTION)} after the course is archived.`,
      ),
      source: t('jobs/cleanup.ts；POLICY.STUDENT_NO_*', 'jobs/cleanup.ts; POLICY.STUDENT_NO_*'),
    },
    {
      category: t('GPS 點名座標', 'GPS attendance coordinates'),
      items: t(
        '學生簽到座標、精確度、距離、教師設定的中心點（含週期點名排程固定的中心點）',
        'Student check-in coordinates, accuracy, distance, and the center point set by the teacher (including the fixed center point of a recurring attendance schedule)',
      ),
      retention: t(
        `每次點名結束（含取消、結算失敗）滿 ${POLICY.ATT_GPS_RETENTION_DAYS} 天後清除該次的座標與中心點；週期點名排程被刪除或結束日滿同樣天數後清除其中心點（每日清理一次，資料量大時分批）；出席結果與場外標記保留。`,
        `The coordinates and center point of each attendance session are cleared ${POLICY.ATT_GPS_RETENTION_DAYS} days after the session ends (including cancellation or a failed settlement); the center point of a recurring attendance schedule is cleared the same number of days after the schedule is deleted or its end date passes (cleaned once daily, in batches when the volume is large). Attendance results and out-of-area marks are kept.`,
      ),
      source: t(
        'services/attendance/attendance.ts（purgeAttendanceCoords）、jobs/index.ts（0 19 * * *）；POLICY.ATT_GPS_RETENTION_DAYS',
        'services/attendance/attendance.ts (purgeAttendanceCoords), jobs/index.ts (0 19 * * *); POLICY.ATT_GPS_RETENTION_DAYS',
      ),
    },
    {
      category: t('考試監控事件', 'Exam monitoring events'),
      items: t(
        '離開畫面時間、裝置與瀏覽器種類、裝置代號；貼上／複製／剪下、離開全螢幕、視窗失焦、不在全螢幕與使用檔案或相機選取視窗的時間與次數；監控資料是否中斷（不含瀏覽器字串與剪貼內容）。要求 SEB 或 Take a Test 的考試，另有進入檢查的紀錄，含瀏覽器字串',
        'Times of leaving the screen, device and browser types, device identifiers; times and counts of paste/copy/cut, leaving full screen, window focus loss, time outside full screen and use of the file or camera picker; whether monitoring data is missing (not including browser strings or clipboard content). Exams that require SEB or Take a Test also keep a record of the entry checks, with the browser string',
      ),
      retention: t(
        '保留到該考卷或課程被刪除，於下一次每日清理時移除。',
        'Kept until the exam paper or course is deleted, then removed at the next daily cleanup.',
      ),
      source: t(
        'db/schema.ts（exam_monitor_events、exam_monitor_signals、exam_monitor_beats）、db/seb.ts（seb_events）、jobs/deletedData.ts',
        'db/schema.ts (exam_monitor_events, exam_monitor_signals, exam_monitor_beats), db/seb.ts (seb_events), jobs/deletedData.ts',
      ),
    },
    {
      category: t('稽核紀錄', 'Audit log'),
      items: t('操作者 ID、動作、對象、時間、IP、瀏覽器字串', 'Actor ID, action, target, time, IP address, browser string'),
      retention: t(`${POLICY.AUDIT_RETENTION_DAYS} 天`, `${POLICY.AUDIT_RETENTION_DAYS} days`),
      source: t(
        'services/admin/audit.ts、jobs/cleanup.ts；POLICY.AUDIT_RETENTION_DAYS',
        'services/admin/audit.ts, jobs/cleanup.ts; POLICY.AUDIT_RETENTION_DAYS',
      ),
    },
    {
      category: t('登入工作階段', 'Sign-in sessions'),
      items: t('refresh token 紀錄', 'Refresh token records'),
      retention: t(`最長 ${days(t, POLICY.REFRESH_TTL)}，過期後清除。`, `At most ${days(t, POLICY.REFRESH_TTL)}; cleared after expiry.`),
      source: t('jobs/cleanup.ts；POLICY.REFRESH_TTL', 'jobs/cleanup.ts; POLICY.REFRESH_TTL'),
    },
    {
      category: t('推播裝置權杖', 'Push device tokens'),
      items: t('手機推播權杖、平台、App 版本', 'Mobile push tokens, platform, app version'),
      retention: t(
        `每人最多 ${POLICY.PUSH_TOKENS_PER_USER_MAX} 筆；推播服務回報失效或本人刪除帳號時移除。`,
        `At most ${POLICY.PUSH_TOKENS_PER_USER_MAX} per person; removed when the push service reports one invalid or the person deletes the account.`,
      ),
      source: t(
        'services/notify/deviceTokens.ts、services/accounts/deletion.ts',
        'services/notify/deviceTokens.ts, services/accounts/deletion.ts',
      ),
    },
    {
      category: t('名單匯入預覽', 'Roster import previews'),
      items: t('上傳名單中的學號、姓名、email', 'Student numbers, names, and email addresses in an uploaded roster'),
      retention: t(
        `預覽有效 ${minutes(t, POLICY.ROSTER_IMPORT_PREVIEW_TTL)}，過期 ${days(t, POLICY.ROSTER_IMPORT_RETENTION)}後刪除。`,
        `A preview is valid for ${minutes(t, POLICY.ROSTER_IMPORT_PREVIEW_TTL)} and is deleted ${days(t, POLICY.ROSTER_IMPORT_RETENTION)} after it expires.`,
      ),
      source: t(
        'jobs/cleanup.ts；POLICY.ROSTER_IMPORT_PREVIEW_TTL、ROSTER_IMPORT_RETENTION',
        'jobs/cleanup.ts; POLICY.ROSTER_IMPORT_PREVIEW_TTL, ROSTER_IMPORT_RETENTION',
      ),
    },
    {
      category: t('老師保留的課程名單', 'Class lists kept by a teacher'),
      items: t(
        '名單上的學號、姓名與組別，包括尚未加入課程的學生',
        'Student numbers, names, and groups on the list, including students who have not joined',
      ),
      retention: t(
        `學期結束、課程封存或刪除，或保留滿 ${days(t, POLICY.SAVED_ROSTER_RETENTION)}時失效並由每日清理刪除；老師可隨時刪除。學生刪除帳號不會移除名單上的那一列。`,
        `It stops being usable when the term ends, the course is archived or deleted, or ${days(t, POLICY.SAVED_ROSTER_RETENTION)} after it was saved, and the daily cleanup deletes it. Teachers can delete it at any time. A student deleting their account does not remove their line.`,
      ),
      source: t(
        'services/roster/savedRoster.ts；POLICY.SAVED_ROSTER_RETENTION',
        'services/roster/savedRoster.ts; POLICY.SAVED_ROSTER_RETENTION',
      ),
    },
    {
      category: t('校務名單同步紀錄', 'School roster sync records'),
      items: t('無法排入課程的資料列的 email 與原因', 'Email addresses of rows that could not be placed, and why'),
      retention: t(`${days(t, POLICY.ROSTER_SYNC_RETENTION)}後刪除。`, `Deleted after ${days(t, POLICY.ROSTER_SYNC_RETENTION)}.`),
      source: t('jobs/cleanup.ts；POLICY.ROSTER_SYNC_RETENTION', 'jobs/cleanup.ts; POLICY.ROSTER_SYNC_RETENTION'),
    },
    {
      category: t('校務資料匯入的暫存列', 'Staged rows of school data imports'),
      items: t('匯入檔案中的學號、姓名、email', 'Student numbers, names, and email addresses in an imported file'),
      retention: t(
        `匯入結束 ${days(t, POLICY.SCHOOL_IMPORT_ROWS_RETENTION)}後刪除；${hours(t, POLICY.SCHOOL_IMPORT_UNFINISHED_TTL)}未套用的匯入先取消。`,
        `Deleted ${days(t, POLICY.SCHOOL_IMPORT_ROWS_RETENTION)} after the import ends; an import not applied within ${hours(t, POLICY.SCHOOL_IMPORT_UNFINISHED_TTL)} is cancelled first.`,
      ),
      source: t(
        'jobs/cleanup.ts；POLICY.SCHOOL_IMPORT_ROWS_RETENTION、SCHOOL_IMPORT_UNFINISHED_TTL',
        'jobs/cleanup.ts; POLICY.SCHOOL_IMPORT_ROWS_RETENTION, SCHOOL_IMPORT_UNFINISHED_TTL',
      ),
    },
    {
      category: t('匯出檔案', 'Export files'),
      items: t('教師匯出的 CSV／Excel', 'CSV/Excel files exported by teachers'),
      retention: t(
        `${POLICY.EXPORT_RETENTION_DAYS} 天後刪除檔案；失敗或過期的匯出紀錄再保留 ${days(t, POLICY.EXPORT_JOB_RETENTION)}。`,
        `Files are deleted after ${POLICY.EXPORT_RETENTION_DAYS} days; failed or expired export records are kept for a further ${days(t, POLICY.EXPORT_JOB_RETENTION)}.`,
      ),
      source: t('services/exports/exports.ts、jobs/cleanup.ts', 'services/exports/exports.ts, jobs/cleanup.ts'),
    },
    {
      category: t('未完成或被取代的上傳檔', 'Incomplete or superseded uploads'),
      items: t('上傳中斷的檔案、重新上傳後的舊檔', 'Files from interrupted uploads and old files replaced by a re-upload'),
      retention: t(
        `未完成者 ${hours(t, POLICY.PENDING_UPLOAD_TTL)}後刪除；被取代者下一次每日清理刪除。`,
        `Incomplete uploads are deleted after ${hours(t, POLICY.PENDING_UPLOAD_TTL)}; superseded ones are deleted at the next daily cleanup.`,
      ),
      source: t('services/files/uploads.ts（cleanupFiles）', 'services/files/uploads.ts (cleanupFiles)'),
    },
    {
      category: t('免登入訪客', 'Guests without an account'),
      items: t(
        '教師開放訪客時，未登入作答的訪客、其暱稱與答案',
        'Where a teacher lets guests in: people answering without signing in, their nicknames and answers',
      ),
      retention: t(
        `未認領者 ${days(t, POLICY.GUEST_RETENTION)}後連同答案刪除；登入認領後成為該帳號的作答紀錄，但仍不計入任何統計或成績。`,
        `Unclaimed guests are deleted with their answers after ${days(t, POLICY.GUEST_RETENTION)}; once claimed by signing in, the answers are that account's records, and still count in no statistic or grade.`,
      ),
      source: t(
        'jobs/cleanup.ts、jobs/deletedData.ts；POLICY.GUEST_RETENTION',
        'jobs/cleanup.ts, jobs/deletedData.ts; POLICY.GUEST_RETENTION',
      ),
    },
    {
      category: t('教師身分申請', 'Teacher identity applications'),
      items: t('單位、職稱、備註、審核結果', 'Unit, job title, notes, review result'),
      retention: t(
        `結案後 ${days(t, POLICY.TEACHER_APPLICATION_RETENTION)}刪除。`,
        `Deleted ${days(t, POLICY.TEACHER_APPLICATION_RETENTION)} after the case is closed.`,
      ),
      source: t('jobs/cleanup.ts；POLICY.TEACHER_APPLICATION_RETENTION', 'jobs/cleanup.ts; POLICY.TEACHER_APPLICATION_RETENTION'),
    },
    {
      category: t('自行啟用的教師身分', 'Self-service teacher access'),
      items: t('啟用時間、通知時間', 'When it was enabled, when the person was notified'),
      retention: t(
        `建立課程，或由學校或管理員確認後刪除；${days(t, POLICY.SELF_TEACHER_UNUSED_AFTER)}未建立課程，先通知，再改回學生並刪除。`,
        `Deleted once the person creates a course or the school or an administrator confirms them; without a course for ${days(t, POLICY.SELF_TEACHER_UNUSED_AFTER)}, the person is notified first, then becomes a student again and the record is deleted.`,
      ),
      source: t(
        'jobs/selfTeacherExpiry.ts；POLICY.SELF_TEACHER_UNUSED_AFTER',
        'jobs/selfTeacherExpiry.ts; POLICY.SELF_TEACHER_UNUSED_AFTER',
      ),
    },
    {
      category: t('短期技術紀錄', 'Short-lived technical records'),
      items: t(
        '帳號合併遭拒紀錄、佇列去重鍵、匯入與複製課程的冪等鍵',
        'Account-merge refusal records, queue deduplication keys, idempotency keys for imports and course copies',
      ),
      retention: t(
        `合併遭拒 ${days(t, POLICY.MERGE_REFUSAL_RETENTION)}；佇列去重 ${days(t, POLICY.QUEUE_DEDUPE_TTL)}；冪等鍵 ${hours(t, POLICY.IDEMPOTENCY_TTL)}。`,
        `Merge refusals ${days(t, POLICY.MERGE_REFUSAL_RETENTION)}; queue deduplication ${days(t, POLICY.QUEUE_DEDUPE_TTL)}; idempotency keys ${hours(t, POLICY.IDEMPOTENCY_TTL)}.`,
      ),
      source: 'jobs/cleanup.ts',
    },
    {
      category: t('平台日誌、用量統計與資料庫時間點還原', 'Platform logs, usage statistics, and database point-in-time restore'),
      items: t('Workers Logs、Analytics Engine、Neon 時間點還原', 'Workers Logs, Analytics Engine, Neon point-in-time restore'),
      retention: t(
        '保存期由 Cloudflare 與 Neon 依帳號方案決定，本系統沒有設定。已刪除的資料在 Neon 的還原視窗內仍可被還原。請營運者提供實際方案的期限：【待填】。',
        'The retention periods are set by Cloudflare and Neon according to the account plans; this system does not configure them. Deleted data can still be restored within the Neon restore window. The operator should provide the actual plan limit: [To be completed].',
      ),
      source: t(
        'api/wrangler.jsonc（observability）、docs/runbook-launch.md §4',
        'api/wrangler.jsonc (observability), docs/runbook-launch.md §4',
      ),
    },
  ];
}

type Block = { h: string } | { p: string } | { list: string[] } | { table: { head: string[]; rows: string[][] } } | { pre: string };

const flow = (t: Text): string =>
  t(
    `使用者（瀏覽器／手機 App）
   │  HTTPS
   ▼
UniCou（Cloudflare Workers）── Neon Postgres 資料庫（經 Hyperdrive）、KV 快取、R2 檔案、Durable Objects 即時課堂、Queues 背景工作
   │
   ├─（依設定）人機驗證、Google／Apple 登入、推播、錯誤回報、UniAuth 帳號平台   ← 見「子處理者清單」
   └─（學校自行設定時）學校的單一登入（OpenID Connect）與選課資料 API

網頁版瀏覽器另外直接連線：Google 登入腳本、人機驗證腳本、（依設定）Apple 登入、網站分析`,
    `User (browser / mobile app)
   │  HTTPS
   ▼
UniCou (Cloudflare Workers) ── Neon Postgres database (through Hyperdrive), KV cache, R2 files, Durable Objects live classes, Queues background jobs
   │
   ├─ (depending on settings) bot verification, Google/Apple sign-in, push, error reporting, UniAuth account platform   ← see \u201cSub-processor list\u201d
   └─ (when the school configures it) the school\u2019s single sign-on (OpenID Connect) and course-enrollment data API

The web browser also connects directly to: the Google sign-in script, the bot-verification script, (depending on settings) Apple sign-in, and web analytics`,
  );

function sections(env: Env, locale: UiLocale): { title: string; blocks: Block[] }[] {
  const t = text(locale);
  const list = processors(env, locale);
  const passwords =
    env.AUTH_BACKEND === 'uniauth'
      ? t(
          '帳號、密碼與登入失敗限制由 CycleUni 帳號平台（UniAuth）處理',
          'Accounts, passwords, and limits on failed sign-ins are handled by the CycleUni account platform (UniAuth)',
        )
      : t(
          `密碼以 PBKDF2-SHA256（${POLICY.PBKDF2_ITERATIONS} 次）加鹽雜湊；同一帳號 ${minutes(t, POLICY.LOGIN_FAIL_LIMIT.windowMs)}內登入失敗 ${POLICY.LOGIN_FAIL_LIMIT.limit} 次即暫停`,
          `Passwords are hashed with salted PBKDF2-SHA256 (${POLICY.PBKDF2_ITERATIONS} iterations); ${POLICY.LOGIN_FAIL_LIMIT.limit} failed sign-ins for the same account within ${minutes(t, POLICY.LOGIN_FAIL_LIMIT.windowMs)} suspend further attempts`,
        );
  const analytics = list.filter((p) => p.enabled && /^(Google Analytics|Microsoft Clarity|Cloudflare Web Analytics)/.test(p.name));
  const joiner = t('、', ', ');
  return [
    {
      title: t('一、資料流向', '1. Data flows'),
      blocks: [
        { pre: flow(t) },
        { h: t('關於第三方 AI 模型', 'About third-party AI models') },
        {
          p: t(
            'UniCou 的伺服器、網頁與 App 程式沒有呼叫任何生成式 AI 或大型語言模型服務，相依套件中也沒有這類 SDK，Worker 設定沒有 AI 綁定。依據：api/package.json、app/pubspec.yaml、admin/package.json、api/wrangler.jsonc；伺服器的對外連線即下列清單。',
            'The UniCou server, web, and app code calls no generative AI or large language model service, its dependencies contain no such SDK, and the Worker configuration has no AI binding. Basis: api/package.json, app/pubspec.yaml, admin/package.json, api/wrangler.jsonc; the server\u2019s outbound connections are the list below.',
          ),
        },
        {
          p: t(
            '這句話只涵蓋 UniCou 自己的程式。啟用中的第三方服務如何使用收到的資料，依其各自條款，本文件不代為保證。',
            'That statement covers only UniCou\u2019s own code. How an enabled third-party service uses the data it receives is governed by its own terms, and this document makes no guarantee on its behalf.',
          ),
        },
        {
          p:
            analytics.length === 0
              ? t('本站目前未啟用網站分析工具。', 'This site currently has no web analytics tool enabled.')
              : t(
                  `本站目前啟用網站分析：${analytics.map((p) => p.name).join('、')}。審查時請一併檢視其條款。`,
                  `This site currently has web analytics enabled: ${analytics.map((p) => p.name).join(', ')}. Please review their terms as part of the review.`,
                ),
        },
        {
          p: t(
            '手機 App 掃描 QR code 使用 mobile_scanner 套件（Android 底層為 Google ML Kit 條碼辨識）。套件本身是否回傳診斷資訊給其供應者，本專案未驗證。',
            'The mobile app scans QR codes with the mobile_scanner package (Google ML Kit barcode recognition underneath on Android). Whether the package itself sends diagnostic information back to its provider has not been verified by this project.',
          ),
        },
        { h: t('學校或使用者自己啟用的連線', 'Connections the school or the user enables themselves') },
        {
          list: [
            t(
              '學校單一登入與選課資料同步：由管理者在後台設定，連到學校指定的系統（api/src/services/schools/）。',
              'School single sign-on and course-enrollment data sync: configured by an administrator in the console, connecting to the system the school specifies (api/src/services/schools/).',
            ),
            t(
              '行事曆訂閱：使用者自行開啟後，持有訂閱網址的行事曆服務可讀到其課表與（選用的）作業截止日（api/src/services/calendar/feed.ts）。',
              'Calendar subscription: once a user turns it on, any calendar service holding the subscription URL can read their class schedule and (optionally) assignment due dates (api/src/services/calendar/feed.ts).',
            ),
          ],
        },
      ],
    },
    {
      title: t('二、個資類別與保存期限', '2. Personal data categories and retention periods'),
      blocks: [
        {
          p: t(
            '清理工作每日執行一次（台北時間 03:00），每個步驟每次有處理筆數上限，資料量大時分多次完成（api/src/jobs/cleanup.ts）。下表期限直接取自本版程式的政策值。',
            'Cleanup runs once a day (03:00 Taipei time); each step processes a capped number of records per run, so large volumes finish over several runs (api/src/jobs/cleanup.ts). The periods in the table below come directly from the policy values in this version of the code.',
          ),
        },
        {
          table: {
            head: [
              t('類別', 'Category'),
              t('內容', 'Contents'),
              t('保存期限', 'Retention period'),
              t('依據（api/src/）', 'Basis (api/src/)'),
            ],
            rows: retentionRows(locale).map((r) => [r.category, r.items, r.retention, r.source]),
          },
        },
      ],
    },
    {
      title: t('三、子處理者清單', '3. Sub-processor list'),
      blocks: [
        {
          p: t(
            '「本站狀態」依產生本文件當下的伺服器設定判斷。手機 App 與網頁版的建置設定應與伺服器一致；若分開建置，請營運者確認。',
            '\u201cStatus on this site\u201d is judged from the server settings at the moment this document was generated. The mobile app and web build settings should match the server; if they are built separately, the operator should confirm.',
          ),
        },
        {
          table: {
            head: [
              t('服務', 'Service'),
              t('本站狀態', 'Status on this site'),
              t('用途', 'Purpose'),
              t('會收到的資料', 'Data it receives'),
              t('連線主機', 'Hosts contacted'),
              t('依據', 'Basis'),
            ],
            rows: list.map((p) => [
              p.name,
              p.enabled ? t('啟用', 'Enabled') : t('未啟用', 'Not enabled'),
              p.purpose,
              p.data,
              p.hosts.join(joiner),
              p.source,
            ]),
          },
        },
      ],
    },
    {
      title: t('四、資料返還與銷毀流程', '4. Data return and destruction process'),
      blocks: [
        { h: t('返還', 'Return') },
        {
          list: [
            t(
              '教師可在每門課程匯出：出缺席、成績總表、作答結果、考卷成績、平時成績（CSV 或 Excel）（api/src/services/exports/generators.ts）。',
              'Teachers can export from each course: attendance, the grade summary, answer results, exam paper scores, and regular grades (CSV or Excel) (api/src/services/exports/generators.ts).',
            ),
            t(
              '系統目前沒有「整校資料一次匯出」功能，也沒有把作業檔案整批打包下載的功能。整校返還需由營運者以 Neon 與 Cloudflare 的工具匯出資料庫與檔案儲存空間。',
              'The system currently has no \u201cexport the whole school at once\u201d feature, and no way to download assignment files as one package. A whole-school return requires the operator to export the database and file storage with Neon and Cloudflare tools.',
            ),
          ],
        },
        { h: t('銷毀：系統內建的部分', 'Destruction: what the system does itself') },
        {
          list: [
            t(
              '使用者本人可刪除帳號：身分資料清除，課程紀錄保留並顯示為「已刪除的使用者」。主要教師須先刪除或移交自己的課程。',
              'Users can delete their own account: identity data is cleared, and course records are kept and shown as \u201cDeleted user\u201d. A lead teacher must first delete or hand over their own courses.',
            ),
            t(
              '教師可刪除課程（下一次清理時永久刪除全部紀錄與檔案）或單一活動（清除範圍見第二節）。',
              'Teachers can delete a course (the next cleanup permanently deletes all of its records and files) or a single activity (Section 2 states what is cleared).',
            ),
          ],
        },
        { h: t('銷毀：需要人工執行的部分', 'Destruction: what must be done manually') },
        {
          p: t(
            '系統目前沒有「永久刪除某校全部資料」的工具，也不會自動產生銷毀證明。契約終止時需由營運者依下列步驟人工處理，並填寫紀錄表。上線前建議先以測試資料演練。',
            'The system currently has no tool to \u201cpermanently delete all data of a school\u201d and does not produce a destruction certificate automatically. When a contract ends, the operator must carry out the steps below manually and fill in the record form. Rehearsing with test data before launch is recommended.',
          ),
        },
        {
          list: [
            t(
              '依返還步驟交付資料，取得學校書面確認。',
              'Deliver the data following the return steps and obtain the school\u2019s written confirmation.',
            ),
            t('列出該校的使用者與課程識別碼。', 'List the user and course identifiers of that school.'),
            t(
              '自 Neon 資料庫刪除相關資料列，自 R2 刪除相關檔案。',
              'Delete the related rows from the Neon database and the related files from R2.',
            ),
            t(
              '記錄 Neon 還原視窗與任何備份的到期日：到期前資料仍可還原。',
              'Record the end of the Neon restore window and the expiry dates of any backups: the data can still be restored before they expire.',
            ),
            t(
              '若啟用 UniAuth 或其他子處理者，另依其流程要求刪除。',
              'If UniAuth or another sub-processor is enabled, request deletion through its process as well.',
            ),
          ],
        },
        {
          table: {
            head: [t('銷毀紀錄欄位', 'Destruction record field'), t('填寫', 'Entry')],
            rows: [
              t('學校', 'School'),
              t('範圍（使用者數、課程數）', 'Scope (number of users, number of courses)'),
              t('執行日期', 'Date carried out'),
              t('執行人', 'Carried out by'),
              t('複核人', 'Reviewed by'),
              t('備份最後到期日', 'Last backup expiry date'),
              t('學校確認人', 'Confirmed by the school'),
            ].map((f) => [f, '']),
          },
        },
      ],
    },
    {
      title: t(
        '五、資通系統防護基準對照（自評草稿，非合規聲明）',
        '5. Information system security baseline comparison (self-assessment draft, not a compliance statement)',
      ),
      blocks: [
        {
          p: t(
            '以下只列出程式與設定中查得到的措施與明顯缺口，方便校方對照。本系統沒有宣稱符合任何等級，也沒有取得相關認證；適用等級與是否符合由校方依主管機關現行規定判定。',
            'The following lists only the measures and obvious gaps that can be found in the code and configuration, for the school\u2019s comparison. This system claims conformity with no level and holds no related certification; the applicable level and whether it is met are for the school to judge under the competent authority\u2019s current rules.',
          ),
        },
        {
          table: {
            head: [t('構面', 'Area'), t('程式中查得到的措施', 'Measures found in the code'), t('缺口或待確認', 'Gaps or items to confirm')],
            rows: [
              [
                t('存取控制', 'Access control'),
                t(
                  '每個 API 路由檢查全域角色與課程角色，並以逐路由權限測試涵蓋；學校管理者限本校資料（api/test/authz/matrix.test.ts）。檔案僅能經 API 授權下載。',
                  'Every API route checks the global role and the course role, covered by per-route authorization tests; school administrators are limited to their own school\u2019s data (api/test/authz/matrix.test.ts). Files can be downloaded only through API authorization.',
                ),
                t(
                  '帳號權限的定期盤點流程由營運者與學校訂定。',
                  'The process for periodically reviewing account permissions is to be set by the operator and the school.',
                ),
              ],
              [
                t('事件日誌與可歸責性', 'Event logging and accountability'),
                t(
                  `管理與教學上的重要操作寫入稽核紀錄，保存 ${POLICY.AUDIT_RETENTION_DAYS} 天；每筆請求寫結構化日誌（不記內容、權杖、座標與 email）。`,
                  `Important administrative and teaching actions are written to the audit log and kept for ${POLICY.AUDIT_RETENTION_DAYS} days; every request writes a structured log (without bodies, tokens, coordinates, or email addresses).`,
                ),
                t(
                  '稽核紀錄存在同一個資料庫，沒有獨立的防竄改儲存。日誌保存期依 Cloudflare 方案。',
                  'The audit log is stored in the same database, with no separate tamper-evident storage. Log retention follows the Cloudflare plan.',
                ),
              ],
              [
                t('營運持續計畫', 'Business continuity plan'),
                t('Neon 提供時間點還原（docs/runbook-launch.md §4）。', 'Neon provides point-in-time restore (docs/runbook-launch.md §4).'),
                t(
                  '還原演練紀錄與 R2 檔案備份在上線手冊中仍列為待辦；本系統沒有承諾 RTO／RPO。',
                  'Restore drill records and R2 file backups are still listed as to-dos in the launch runbook; this system promises no RTO/RPO.',
                ),
              ],
              [
                t('識別與鑑別', 'Identification and authentication'),
                t(
                  `${passwords}；存取權杖網頁 ${minutes(t, POLICY.ACCESS_TTL)}、App ${minutes(t, POLICY.ACCESS_TTL_NATIVE)}效期（每次請求仍即時確認帳號與裝置是否已登出）；可要求管理者以兩步驟驗證登入後台（通行密鑰、Google、Apple 或學校帳號，不接受只用密碼；本站：${env.ADMIN_PASSKEY_REQUIRED === '1' ? '已強制' : '未強制'}）。`,
                  `${passwords}; access tokens last ${minutes(t, POLICY.ACCESS_TTL)} on the web and ${minutes(t, POLICY.ACCESS_TTL_NATIVE)} in the app (every request still checks in real time whether the account and device have signed out); administrators can be required to use two-step verification for the console (a passkey, Google, Apple or a school account; not a password alone; this site: ${env.ADMIN_PASSKEY_REQUIRED === '1' ? 'enforced' : 'not enforced'}).`,
                ),
                t(
                  '一般使用者沒有多因素驗證。啟用 UniAuth 時密碼政策以 UniAuth 為準。',
                  'Ordinary users have no multi-factor authentication. When UniAuth is enabled, the UniAuth password policy applies.',
                ),
              ],
              [
                t('系統與服務獲得', 'System and service acquisition'),
                t(
                  '型別檢查、靜態檢查與自動測試（package.json 的 check 指令）。',
                  'Type checking, static analysis, and automated tests (the check command in package.json).',
                ),
                t('沒有第三方弱點掃描或滲透測試報告。', 'There is no third-party vulnerability scan or penetration test report.'),
              ],
              [
                t('系統與通訊保護', 'System and communications protection'),
                t(
                  '傳輸使用 HTTPS 並送出 HSTS；頁面有 Content-Security-Policy；網頁版登入憑證放在 HttpOnly Cookie；學校串接的密鑰加密後儲存。',
                  'Transport uses HTTPS with HSTS; pages carry a Content-Security-Policy; web sign-in credentials sit in HttpOnly cookies; secrets for school integrations are stored encrypted.',
                ),
                t(
                  '靜態資料加密由 Neon（資料庫）與 Cloudflare（檔案、快取、即時課堂）提供，請依兩者的文件確認；本系統沒有另外加密姓名或學號欄位。',
                  'Encryption of data at rest is provided by Neon (database) and Cloudflare (files, caches, live classes); please confirm from their documentation. This system does not separately encrypt the name or student-number fields.',
                ),
              ],
              [
                t('系統與資訊完整性', 'System and information integrity'),
                t(
                  '輸入以結構化規則驗證；上傳檔檢查大小、類型與檔頭；每日執行資料一致性檢查。',
                  'Input is validated against structured rules; uploads are checked for size, type, and file header; a data consistency check runs daily.',
                ),
                t('沒有上傳檔病毒掃描。', 'Uploads are not virus-scanned.'),
              ],
            ],
          },
        },
      ],
    },
    {
      title: t(
        '六、個資委託處理條款範本（待法務審閱）',
        '6. Template clauses for entrusted personal data processing (pending legal review)',
      ),
      blocks: [
        {
          p: t(
            '【範本，未經律師審閱，不構成法律意見。】項目參考個人資料保護法施行細則關於委託監督的事項，條次與內容請法務依現行法規核對後再使用。括號處由雙方填寫。',
            '[Template, not reviewed by a lawyer, and not legal advice.] The items follow the entrusted-processing supervision matters in the Enforcement Rules of the Personal Data Protection Act; have legal counsel check the numbering and content against current law before use. The bracketed parts are for the two parties to fill in.',
          ),
        },
        {
          list: [
            t(
              '委託範圍：甲方（【學校名稱】）委託乙方（【營運者名稱】）處理之個人資料類別如本審查包第二節；特定目的為【教學與課程管理】；期間為【起訖日期】。',
              'Scope of entrustment: Party A ([School name]) entrusts Party B ([Operator name]) with processing the categories of personal data in Section 2 of this review pack; the specific purpose is [teaching and course management]; the period is [start and end dates].',
            ),
            t(
              '安全維護措施：乙方應採取【具體措施，可引用第五節並補足缺口】。',
              'Security maintenance measures: Party B shall take [specific measures, which may cite Section 5 and close its gaps].',
            ),
            t(
              '複委託：乙方得複委託之對象以本審查包第三節標示「啟用」者為限；新增前應於【天數】日前書面通知並取得甲方同意。',
              'Sub-entrustment: Party B may sub-entrust only to those marked \u201cEnabled\u201d in Section 3 of this review pack; before adding one, Party B shall notify Party A in writing [number of days] days in advance and obtain Party A\u2019s consent.',
            ),
            t(
              '事故通知：乙方知悉個資外洩或違反本約時，應於【時限】內通知甲方【聯絡窗口】，說明事實、影響與補救措施。',
              'Incident notice: when Party B learns of a personal data leak or a breach of this agreement, it shall notify Party A\u2019s [contact point] within [time limit], explaining the facts, the impact, and the remedial measures.',
            ),
            t(
              '保留指示：甲方得就資料之處理與利用下達書面指示；乙方認指示違法時應立即告知。',
              'Reserved instructions: Party A may give written instructions on the processing and use of the data; if Party B considers an instruction unlawful, it shall say so immediately.',
            ),
            t(
              '返還與刪除：契約終止或解除時，乙方應於【天數】日內依第四節返還資料、刪除持有之資料，並交付銷毀紀錄；備份到期日為【日期】。',
              'Return and deletion: when the contract ends or is terminated, Party B shall, within [number of days] days, return the data and delete the data it holds in accordance with Section 4, and deliver the destruction record; the backup expiry date is [date].',
            ),
            t(
              '監督：甲方得於【頻率】要求乙方說明執行情形或進行查核。',
              'Supervision: Party A may, [frequency], require Party B to explain its performance or submit to an audit.',
            ),
          ],
        },
      ],
    },
    {
      title: t('七、30 分鐘 POC 驗收清單', '7. Thirty-minute POC acceptance checklist'),
      blocks: [
        {
          p: t(
            '需要：一個教師帳號、一個學生測試帳號（請用測試用的信箱，不要用真實學生資料）、兩個瀏覽器視窗。每項打勾即完成。',
            'Needed: one teacher account, one student test account (use a test mailbox, not real student data), and two browser windows. Check each item off as it is completed.',
          ),
        },
        {
          table: {
            head: [t('時間', 'Time'), t('步驟', 'Step'), t('預期結果', 'Expected result'), t('通過', 'Pass')],
            rows: [
              [
                t('0–3 分', '0–3 min'),
                t(
                  '教師登入，到「帳號」→「教師常見問題」按「建立範例課程」（第一次開課時「課程」頁的引導裡也有）。',
                  'The teacher signs in and, under \u201cAccount\u201d \u2192 \u201cTeacher FAQ\u201d, clicks \u201cCreate sample course\u201d (it is also in the guide on the \u201cCourses\u201d page when creating a first course).',
                ),
                t(
                  '出現範例課程，內有一筆範例點名、題目與一份考卷，沒有任何學生。',
                  'A sample course appears, containing one sample attendance session, questions, and one exam paper, with no students.',
                ),
                '□',
              ],
              [
                t('3–6 分', '3–6 min'),
                t('打開範例課程，瀏覽題目與考卷。', 'Open the sample course and browse the questions and the exam paper.'),
                t('題目與配分可見；考卷尚未開放。', 'The questions and their points are visible; the exam paper is not yet open.'),
                '□',
              ],
              [
                t('6–10 分', '6–10 min'),
                t(
                  '教師另建一門「POC 測試」課程；學生帳號輸入加課碼加入。',
                  'The teacher creates another course, \u201cPOC test\u201d; the student account joins by entering the course join code.',
                ),
                t('教師端名單出現該學生。', 'The student appears on the teacher\u2019s roster.'),
                '□',
              ],
              [
                t('10–16 分', '10–16 min'),
                t('教師開啟快速點名；學生簽到。', 'The teacher opens quick attendance; the student checks in.'),
                t('教師端即時顯示簽到結果。', 'The teacher\u2019s side shows the check-in result in real time.'),
                '□',
              ],
              [
                t('16–21 分', '16–21 min'),
                t(
                  '教師出一題選擇題並開放；學生作答；教師結束作答。',
                  'The teacher posts one multiple-choice question and opens it; the student answers; the teacher closes answering.',
                ),
                t('教師端看到作答統計。', 'The teacher\u2019s side shows the answer statistics.'),
                '□',
              ],
              [
                t('21–25 分', '21–25 min'),
                t('教師匯出該課程的出缺席。', 'The teacher exports the attendance of that course.'),
                t('下載到 CSV／Excel，中文正常顯示。', 'A CSV/Excel file downloads and Chinese text displays correctly.'),
                '□',
              ],
              [
                t('25–27 分', '25–27 min'),
                t(
                  '用瀏覽器開發者工具的「網路」分頁重新整理頁面，比對連線的網域與第三節清單。',
                  'Reload the page with the \u201cNetwork\u201d tab of the browser developer tools open, and compare the contacted domains with the list in Section 3.',
                ),
                t('沒有清單以外的第三方網域。', 'No third-party domain outside the list appears.'),
                '□',
              ],
              [
                t('27–30 分', '27–30 min'),
                t(
                  '刪除 POC 課程與範例課程；平台管理者到後台「稽核」查看紀錄。',
                  'Delete the POC course and the sample course; the platform administrator views the records under \u201cAudit\u201d in the console.',
                ),
                t(
                  '課程從清單消失；稽核看得到建立與刪除動作。',
                  'The courses disappear from the list; the audit log shows the creation and deletion actions.',
                ),
                '□',
              ],
            ],
          },
        },
      ],
    },
  ];
}

const esc = (s: string): string => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

function renderBlock(b: Block): string {
  if ('h' in b) return `<h3>${esc(b.h)}</h3>`;
  if ('p' in b) return `<p>${esc(b.p)}</p>`;
  if ('pre' in b) return `<pre>${esc(b.pre)}</pre>`;
  if ('list' in b) return `<ul>${b.list.map((i) => `<li>${esc(i)}</li>`).join('')}</ul>`;
  const head = b.table.head.map((c) => `<th>${esc(c)}</th>`).join('');
  const rows = b.table.rows.map((r) => `<tr>${r.map((c) => `<td>${esc(c)}</td>`).join('')}</tr>`).join('');
  return `<table><thead><tr>${head}</tr></thead><tbody>${rows}</tbody></table>`;
}

const STYLE = `body{font:14px/1.6 system-ui,-apple-system,"Noto Sans TC",sans-serif;max-width:960px;margin:24px auto;padding:0 16px;color:#222}
h1{font-size:22px}h2{font-size:18px;border-bottom:2px solid #264a7a;padding-bottom:4px;margin-top:32px}h3{font-size:15px}
table{border-collapse:collapse;width:100%;font-size:13px}th,td{border:1px solid #bbb;padding:6px;vertical-align:top;text-align:left;overflow-wrap:anywhere}
pre{background:#f5f5f5;padding:12px;white-space:pre-wrap}`;

export function renderReviewPack(env: Env, generatedAt: number, locale: UiLocale = 'zh-TW'): string {
  const t = text(locale);
  const date = new Date(generatedAt + 8 * HOUR).toISOString().slice(0, 16).replace('T', ' ');
  const body = sections(env, locale)
    .map((s) => `<h2>${esc(s.title)}</h2>${s.blocks.map(renderBlock).join('')}`)
    .join('');
  const contact = env.SUPPORT_EMAIL?.trim() || t('【待填】', '[To be completed]');
  const title = t('UniCou 資料審查包', 'UniCou Data Review Pack');
  return `<!doctype html><html lang="${t('zh-Hant', 'en')}"><head><meta charset="utf-8"><title>${title}</title><style>${STYLE}</style></head><body>
<h1>${title}</h1>
<p>${t(`產生時間：${date}（台北時間）｜版本：`, `Generated: ${date} (Taipei time) | Version: `)}${esc(env.UNICOU_VERSION_METADATA.id || '—')}${t('｜聯絡窗口：', ' | Contact: ')}${esc(contact)}</p>
<p>${t(
    '本文件由系統依程式內的政策值與本站目前設定產生，供學校審查參考。它不是認證、稽核報告或法律意見。「依據」欄的路徑指 UniCou 原始碼。',
    'This document is generated by the system from the policy values in the code and this site\u2019s current settings, for a school\u2019s review. It is not a certification, an audit report, or legal advice. Paths in the \u201cBasis\u201d column refer to the UniCou source code.',
  )}</p>
${body}
</body></html>
`;
}

/** Rows of the audit log in a pack that asks for it (newest first); older ones stay in the console. */
export const AUDIT_EXPORT_MAX = 10_000;

/** The audit log without IP addresses and user agents: a reviewer needs who did what and when. */
async function auditCsv(env: Env, locale: UiLocale): Promise<string> {
  const t = text(locale);
  const rows = await createDb(env.UNICOU_DB).select().from(auditEvents).orderBy(desc(auditEvents.createdAt)).limit(AUDIT_EXPORT_MAX);
  return toCsv([
    [
      t('時間（UTC）', 'Time (UTC)'),
      t('動作', 'Action'),
      t('操作者 ID', 'Actor ID'),
      t('課程 ID', 'Course ID'),
      t('對象類型', 'Target type'),
      t('對象 ID', 'Target ID'),
      t('內容', 'Details'),
    ],
    ...rows.map((r) => [new Date(r.createdAt).toISOString(), r.action, r.actorId, r.courseId, r.targetType, r.targetId, r.detailsJson]),
  ]);
}

/** The zip the console downloads. `includeAudit` is for platform admins only (the route checks). */
export async function reviewPackZip(
  env: Env,
  opts: { includeAudit: boolean; locale?: UiLocale },
  generatedAt = Date.now(),
): Promise<Uint8Array> {
  const locale = opts.locale ?? 'zh-TW';
  const files: Record<string, Uint8Array> = { 'unicou-review-pack.html': strToU8(renderReviewPack(env, generatedAt, locale)) };
  if (opts.includeAudit) files['audit-log.csv'] = strToU8(await auditCsv(env, locale));
  return zipSync(files, { level: 0 });
}
