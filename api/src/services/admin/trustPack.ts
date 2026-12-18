/**
 * School review pack 資料信任包 (SDD §22.44): one self-contained HTML document a school's reviewers can read and print.
 * Rules for editing it: every statement names where it comes from (the 依據 column or a note), numbers are read from
 * POLICY (never typed in), whether an optional third party is on is read from this deployment's settings (names only,
 * never values), and nothing claims a certification or a legal conclusion. A new outbound call or a new cleanup step
 * belongs here too (test/services/trustPack.test.ts checks the outbound hosts).
 */
import { desc } from 'drizzle-orm';
import { strToU8, zipSync } from 'fflate';
import { auditEvents, createDb } from '../../db';
import type { Env } from '../../env';
import { toCsv } from '../../lib/csv';
import { POLICY } from '../../lib/policy';
import { DAY, HOUR, MINUTE } from '../../lib/time';
import { appleAudiences } from '../accounts/apple';
import { parseServiceAccount } from '../notify/fcm';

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

export function processors(env: Env): Processor[] {
  const uniauth = env.AUTH_BACKEND === 'uniauth';
  const push = parseServiceAccount(env.FCM_SERVICE_ACCOUNT) !== null;
  return [
    {
      name: 'Cloudflare（Workers、D1、KV、R2、Durable Objects、Queues、Analytics Engine、Workers Logs）',
      hosts: ['api.cloudflare.com'],
      enabled: true,
      purpose: '主機、資料庫、檔案儲存、背景工作、限流、日誌與用量統計',
      data: '系統內全部資料。日誌每筆請求記路由、狀態、耗時與已登入者的使用者 ID；活躍人數統計記使用者 ID、學校 ID、角色。設定檔未指定資料儲存地區。',
      source: 'api/wrangler.jsonc、api/src/middleware/observe.ts、api/src/services/admin/activity.ts',
    },
    {
      name: 'Cloudflare Turnstile（人機驗證）',
      hosts: ['challenges.cloudflare.com'],
      enabled: set(env.TURNSTILE_SITE_KEY) && !env.TURNSTILE_SITE_KEY.includes('TODO_'),
      purpose: '登入與免登入作答時擋機器人',
      data: '驗證權杖與使用者的 IP；瀏覽器／App 內嵌頁另外直接載入 Cloudflare 的驗證腳本。',
      source: 'api/src/lib/turnstile.ts、app/lib/shared/turnstile/',
    },
    {
      name: 'Google Identity Services 腳本',
      hosts: ['accounts.google.com'],
      enabled: true,
      purpose: '網頁版 Google 登入按鈕使用的腳本',
      data: '網頁版 App 載入時瀏覽器就會向 Google 下載此腳本（即使本站沒有開啟 Google 登入），Google 因此會收到使用者的 IP 與瀏覽器資訊。',
      source: 'app/tool/gen_headers.dart（CSP 一律允許並註明原因）',
    },
    {
      name: 'Google 登入',
      hosts: ['www.googleapis.com'],
      enabled: set(env.GOOGLE_CLIENT_ID),
      purpose: '以 Google 帳號登入',
      data: '使用者在 Google 端完成登入，UniCou 收到 ID Token（含 email、姓名）。伺服器向 Google 下載公鑰時不傳送使用者資料。',
      source: 'api/src/services/accounts/google.ts',
    },
    {
      name: 'Sign in with Apple',
      hosts: ['appleid.apple.com', 'appleid.cdn-apple.com'],
      enabled: appleAudiences(env).length > 0,
      purpose: '以 Apple 帳號登入',
      data: '使用者在 Apple 端完成登入，UniCou 收到 ID Token。伺服器向 Apple 下載公鑰時不傳送使用者資料。',
      source: 'api/src/services/accounts/apple.ts、app/lib/shared/apple/',
    },
    {
      name: 'Google Firebase Cloud Messaging（iOS 另經 Apple 推播服務）',
      hosts: ['fcm.googleapis.com', 'oauth2.googleapis.com'],
      enabled: push,
      purpose: '手機 App 推播',
      data: '裝置推播權杖、通知標題（課程名稱）與內文（公告或題目標題；教師寫給單一學生的關懷訊息全文；給教師的預警人數；教師申請結果）、相關資料的 ID。不含作答內容與分數欄位。',
      source: 'api/src/services/notify/push.ts、fcm.ts、services/alerts/alerts.ts（sendCare）',
    },
    {
      name: 'Google Analytics 4',
      hosts: ['www.googletagmanager.com', '*.google-analytics.com'],
      enabled: set(env.GA_MEASUREMENT_ID),
      purpose: '網頁版使用量分析',
      data: '頁面路徑（網址中的 UUID 與加課碼以代號取代，公開個人頁的使用者名稱也以代號取代）、登入／加課／簽到／作答等事件名稱、是否登入與角色。不傳使用者 ID。另有 Google 腳本自行蒐集的瀏覽器資訊與 Cookie。',
      source: 'app/web/analytics.js、app/lib/core/analytics/analytics.dart',
    },
    {
      name: 'Microsoft Clarity（畫面錄製分析）',
      hosts: ['www.clarity.ms', '*.clarity.ms', 'c.bing.com'],
      enabled: set(env.CLARITY_PROJECT_ID),
      purpose: '網頁版操作錄製與熱點分析',
      data: 'App 要求 Clarity 在所有有內容的頁面暫停畫面錄製（只有空白的啟動畫面例外）。腳本仍會載入，送出事件名稱、是否登入與角色，另有 Clarity 自行蒐集的瀏覽器資訊與 Cookie。暫停的實際效果由 Microsoft 的腳本決定，本專案未能驗證。',
      source: 'app/web/analytics.js、app/lib/core/analytics/analytics.dart（isSensitivePath）',
    },
    {
      name: 'Sentry（錯誤回報）',
      hosts: ['SENTRY_DSN 指定的主機'],
      enabled: set(env.SENTRY_DSN),
      purpose: '伺服器錯誤追蹤',
      data: '例外訊息、路由、版本、使用者 ID。請求內容、Cookie、標頭與查詢字串在送出前移除；其餘由 Sentry SDK 附帶的資訊（例如請求網址路徑）仍會送出。',
      source: 'api/src/lib/sentry.ts',
    },
    {
      name: 'UniAuth（CycleUni 共用帳號平台）與其寄信服務 Mailjet',
      hosts: ['UniAuth Service Binding', 'api.mailjet.com（由 UniAuth 呼叫）'],
      enabled: uniauth,
      purpose: '帳號、登入、註冊、密碼重設與帳號信件',
      data: '登入時的 email、密碼或 Google／Apple 憑證、IP；邀請名單時的 email 與姓名。帳號信件由 UniAuth 透過 Mailjet 寄出。UniCou 本身不寄信。',
      source: 'api/src/lib/uniauth.ts、api/src/services/accounts/uniauth.ts；Mailjet 見 UniAuth 專案的 wrangler.jsonc 與 src/mail/queue.ts',
    },
  ];
}

export interface Retention {
  category: string;
  items: string;
  retention: string;
  source: string;
}

const days = (ms: number): string => `${Math.round(ms / DAY)} 天`;
const hours = (ms: number): string => `${Math.round(ms / HOUR)} 小時`;
const minutes = (ms: number): string => `${Math.round(ms / MINUTE)} 分鐘`;

export function retentionRows(): Retention[] {
  return [
    {
      category: '帳號資料',
      items: 'email、姓名、學號、使用者名稱、密碼雜湊、學校、語言',
      retention:
        '保留到本人刪除帳號。刪除時清除 email、姓名、預設學號、密碼、使用者名稱與登入方式（含 passkey）；各課程名冊中的學號欄位與課程紀錄保留（顯示為「已刪除的使用者」）。',
      source: 'services/accounts/deletion.ts',
    },
    {
      category: '尚未啟用的邀請帳號',
      items: '名單匯入或邀請助教時預建的帳號',
      retention: `${days(POLICY.INVITE_TTL)}未啟用即刪除；課程仍在上課時自動展延。`,
      source: 'services/accounts/invitations.ts；POLICY.INVITE_TTL',
    },
    {
      category: '教學紀錄',
      items: '課程、名冊、分組、點名結果、題目與作答、成績、作業與檔案、公告、討論',
      retention:
        '沒有自動到期。教師刪除課程或活動是「軟刪除」：畫面上看不到，但註冊帳號的作答、成績、點名、作業與已上傳的檔案仍留在資料庫與儲存空間。',
      source: 'jobs/deletedData.ts、services/courses/lifecycle.ts、services/files/uploads.ts（cleanupFiles）',
    },
    {
      category: '刪除課程或活動時會清除的部分',
      items: '考試監控事件與紀錄、SEB 頁面紀錄、免登入訪客與其作答；刪除課程時另含學習預警與師生私訊',
      retention: '下一次每日清理時移除（資料量大時分批）。',
      source: 'jobs/deletedData.ts、jobs/cleanup.ts',
    },
    {
      category: 'GPS 點名座標',
      items: '學生簽到座標、精確度、距離、教師設定的中心點（含週期點名排程固定的中心點）',
      retention: `每次點名結束（含取消、結算失敗）滿 ${POLICY.ATT_GPS_RETENTION_DAYS} 天後清除該次的座標與中心點；週期點名排程被刪除或結束日滿同樣天數後清除其中心點（每日清理一次，資料量大時分批）；出席結果與場外標記保留。`,
      source: 'services/attendance/attendance.ts（purgeAttendanceCoords）、jobs/index.ts（0 19 * * *）；POLICY.ATT_GPS_RETENTION_DAYS',
    },
    {
      category: '考試監控事件',
      items: '離開畫面時間、裝置與瀏覽器種類、裝置代號；貼上／複製／剪下、離開全螢幕、視窗失焦的時間與次數（不含瀏覽器字串與剪貼內容）',
      retention: '保留到該考卷或課程被刪除。',
      source: 'db/schema.ts（exam_monitor_events、exam_monitor_signals）、db/seb.ts（seb_events）、jobs/deletedData.ts',
    },
    {
      category: '稽核紀錄',
      items: '操作者 ID、動作、對象、時間、IP、瀏覽器字串',
      retention: `${POLICY.AUDIT_RETENTION_DAYS} 天`,
      source: 'services/admin/audit.ts、jobs/cleanup.ts；POLICY.AUDIT_RETENTION_DAYS',
    },
    {
      category: '登入工作階段',
      items: 'refresh token 紀錄',
      retention: `最長 ${days(POLICY.REFRESH_TTL)}，過期後清除。`,
      source: 'jobs/cleanup.ts；POLICY.REFRESH_TTL',
    },
    {
      category: '推播裝置權杖',
      items: '手機推播權杖、平台、App 版本',
      retention: `每人最多 ${POLICY.PUSH_TOKENS_PER_USER_MAX} 筆；推播服務回報失效或本人刪除帳號時移除。`,
      source: 'services/notify/deviceTokens.ts、services/accounts/deletion.ts',
    },
    {
      category: '名單匯入預覽',
      items: '上傳名單中的學號、姓名、email',
      retention: `預覽有效 ${minutes(POLICY.ROSTER_IMPORT_PREVIEW_TTL)}，過期 ${days(POLICY.ROSTER_IMPORT_RETENTION)}後刪除。`,
      source: 'jobs/cleanup.ts；POLICY.ROSTER_IMPORT_PREVIEW_TTL、ROSTER_IMPORT_RETENTION',
    },
    {
      category: '匯出檔案',
      items: '教師匯出的 CSV／Excel',
      retention: `${POLICY.EXPORT_RETENTION_DAYS} 天後刪除檔案；失敗或過期的匯出紀錄再保留 ${days(POLICY.EXPORT_JOB_RETENTION)}。`,
      source: 'services/exports/exports.ts、jobs/cleanup.ts',
    },
    {
      category: '未完成或被取代的上傳檔',
      items: '上傳中斷的檔案、重新上傳後的舊檔',
      retention: `未完成者 ${hours(POLICY.PENDING_UPLOAD_TTL)}後刪除；被取代者下一次每日清理刪除。`,
      source: 'services/files/uploads.ts（cleanupFiles）',
    },
    {
      category: '免登入訪客',
      items: '公開作答的訪客與其暱稱',
      retention: `從未作答者 ${days(POLICY.GUEST_RETENTION)}後刪除；有作答者保留到活動或課程被刪除。`,
      source: 'jobs/cleanup.ts、jobs/deletedData.ts；POLICY.GUEST_RETENTION',
    },
    {
      category: '教師身分申請',
      items: '單位、職稱、備註、審核結果',
      retention: `結案後 ${days(POLICY.TEACHER_APPLICATION_RETENTION)}刪除。`,
      source: 'jobs/cleanup.ts；POLICY.TEACHER_APPLICATION_RETENTION',
    },
    {
      category: '短期技術紀錄',
      items: '帳號合併遭拒紀錄、佇列去重鍵、匯入與複製課程的冪等鍵',
      retention: `合併遭拒 ${days(POLICY.MERGE_REFUSAL_RETENTION)}；佇列去重 ${days(POLICY.QUEUE_DEDUPE_TTL)}；冪等鍵 ${hours(POLICY.IDEMPOTENCY_TTL)}。`,
      source: 'jobs/cleanup.ts',
    },
    {
      category: '平台日誌、用量統計與資料庫時間點還原',
      items: 'Workers Logs、Analytics Engine、D1 Time Travel',
      retention:
        '保存期由 Cloudflare 依帳號方案決定，本系統沒有設定。已刪除的資料在 D1 Time Travel 的期間內仍可被還原。請營運者提供實際方案的期限：【待填】。',
      source: 'api/wrangler.jsonc（observability）、docs/runbook-launch.md §4',
    },
  ];
}

type Block = { h: string } | { p: string } | { list: string[] } | { table: { head: string[]; rows: string[][] } } | { pre: string };

const FLOW = `使用者（瀏覽器／手機 App）
   │  HTTPS
   ▼
UniCou（Cloudflare Workers）── D1 資料庫、KV 快取、R2 檔案、Durable Objects 即時課堂、Queues 背景工作
   │
   ├─（依設定）人機驗證、Google／Apple 登入、推播、錯誤回報、UniAuth 帳號平台   ← 見「子處理者清單」
   └─（學校自行設定時）學校的單一登入（OpenID Connect）與選課資料 API

網頁版瀏覽器另外直接連線：Google 登入腳本、人機驗證腳本、（依設定）Apple 登入、網站分析`;

function sections(env: Env): { title: string; blocks: Block[] }[] {
  const list = processors(env);
  const analytics = list.filter((p) => p.enabled && (p.name.startsWith('Google Analytics') || p.name.startsWith('Microsoft Clarity')));
  return [
    {
      title: '一、資料流向',
      blocks: [
        { pre: FLOW },
        { h: '關於第三方 AI 模型' },
        {
          p: 'UniCou 的伺服器、網頁與 App 程式沒有呼叫任何生成式 AI 或大型語言模型服務，相依套件中也沒有這類 SDK，Worker 設定沒有 AI 綁定。依據：api/package.json、app/pubspec.yaml、admin/package.json、api/wrangler.jsonc；伺服器的對外連線即下列清單。',
        },
        {
          p: '這句話只涵蓋 UniCou 自己的程式。啟用中的第三方服務如何使用收到的資料，依其各自條款，本文件不代為保證。',
        },
        {
          p:
            analytics.length === 0
              ? '本站目前未啟用網站分析工具。'
              : `本站目前啟用網站分析：${analytics.map((p) => p.name).join('、')}。審查時請一併檢視其條款。`,
        },
        {
          p: '手機 App 掃描 QR code 使用 mobile_scanner 套件（Android 底層為 Google ML Kit 條碼辨識）。套件本身是否回傳診斷資訊給其供應者，本專案未驗證。',
        },
        { h: '學校或使用者自己啟用的連線' },
        {
          list: [
            '學校單一登入與選課資料同步：由管理者在後台設定，連到學校指定的系統（api/src/services/schools/）。',
            '行事曆訂閱：使用者自行開啟後，持有訂閱網址的行事曆服務可讀到其課表與（選用的）作業截止日（api/src/services/calendar/feed.ts）。',
          ],
        },
      ],
    },
    {
      title: '二、個資類別與保存期限',
      blocks: [
        {
          p: '清理工作每日執行一次（台北時間 03:00），每個步驟每次有處理筆數上限，資料量大時分多次完成（api/src/jobs/cleanup.ts）。下表期限直接取自本版程式的政策值。',
        },
        {
          table: {
            head: ['類別', '內容', '保存期限', '依據（api/src/）'],
            rows: retentionRows().map((r) => [r.category, r.items, r.retention, r.source]),
          },
        },
      ],
    },
    {
      title: '三、子處理者清單',
      blocks: [
        {
          p: '「本站狀態」依產生本文件當下的伺服器設定判斷。手機 App 與網頁版的建置設定應與伺服器一致；若分開建置，請營運者確認。',
        },
        {
          table: {
            head: ['服務', '本站狀態', '用途', '會收到的資料', '連線主機', '依據'],
            rows: list.map((p) => [p.name, p.enabled ? '啟用' : '未啟用', p.purpose, p.data, p.hosts.join('、'), p.source]),
          },
        },
      ],
    },
    {
      title: '四、資料返還與銷毀流程',
      blocks: [
        { h: '返還' },
        {
          list: [
            '教師可在每門課程匯出：出缺席、成績總表、作答結果、考卷成績、平時成績（CSV 或 Excel）（api/src/services/exports/generators.ts）。',
            '系統目前沒有「整校資料一次匯出」功能，也沒有把作業檔案整批打包下載的功能。整校返還需由營運者以 Cloudflare 工具匯出資料庫與檔案儲存空間。',
          ],
        },
        { h: '銷毀：系統內建的部分' },
        {
          list: [
            '使用者本人可刪除帳號：身分資料清除，課程紀錄保留並顯示為「已刪除的使用者」。主要教師須先刪除或移交自己的課程。',
            '教師可刪除課程或活動：是軟刪除，清除範圍見第二節。',
          ],
        },
        { h: '銷毀：需要人工執行的部分' },
        {
          p: '系統目前沒有「永久刪除某校全部資料」的工具，也不會自動產生銷毀證明。契約終止時需由營運者依下列步驟人工處理，並填寫紀錄表。上線前建議先以測試資料演練。',
        },
        {
          list: [
            '依返還步驟交付資料，取得學校書面確認。',
            '列出該校的使用者與課程識別碼。',
            '自 D1 資料庫刪除相關資料列，自 R2 刪除相關檔案（含已軟刪除課程的檔案）。',
            '記錄 D1 Time Travel 與任何備份的到期日：到期前資料仍可還原。',
            '若啟用 UniAuth 或其他子處理者，另依其流程要求刪除。',
          ],
        },
        {
          table: {
            head: ['銷毀紀錄欄位', '填寫'],
            rows: ['學校', '範圍（使用者數、課程數）', '執行日期', '執行人', '複核人', '備份最後到期日', '學校確認人'].map((f) => [f, '']),
          },
        },
      ],
    },
    {
      title: '五、資通系統防護基準對照（自評草稿，非合規聲明）',
      blocks: [
        {
          p: '以下只列出程式與設定中查得到的措施與明顯缺口，方便校方對照。本系統沒有宣稱符合任何等級，也沒有取得相關認證；適用等級與是否符合由校方依主管機關現行規定判定。',
        },
        {
          table: {
            head: ['構面', '程式中查得到的措施', '缺口或待確認'],
            rows: [
              [
                '存取控制',
                '每個 API 路由檢查全域角色與課程角色，並以逐路由權限測試涵蓋；學校管理者限本校資料（api/test/authz/matrix.test.ts）。檔案僅能經 API 授權下載。',
                '帳號權限的定期盤點流程由營運者與學校訂定。',
              ],
              [
                '事件日誌與可歸責性',
                `管理與教學上的重要操作寫入稽核紀錄，保存 ${POLICY.AUDIT_RETENTION_DAYS} 天；每筆請求寫結構化日誌（不記內容、權杖、座標與 email）。`,
                '稽核紀錄存在同一個資料庫，沒有獨立的防竄改儲存。日誌保存期依 Cloudflare 方案。',
              ],
              [
                '營運持續計畫',
                'D1 提供時間點還原（docs/runbook-launch.md §4）。',
                '還原演練紀錄與 R2 檔案備份在上線手冊中仍列為待辦；本系統沒有承諾 RTO／RPO。',
              ],
              [
                '識別與鑑別',
                `密碼以 PBKDF2-SHA256（${POLICY.PBKDF2_ITERATIONS} 次）加鹽雜湊；同一帳號 ${minutes(POLICY.LOGIN_FAIL_LIMIT.windowMs)}內登入失敗 ${POLICY.LOGIN_FAIL_LIMIT.limit} 次即暫停；存取權杖網頁 ${minutes(POLICY.ACCESS_TTL)}、App ${minutes(POLICY.ACCESS_TTL_NATIVE)}效期（每次請求仍即時確認帳號與裝置是否已登出）；管理者可要求 Passkey 第二道驗證（本站：${env.ADMIN_PASSKEY_REQUIRED === '1' ? '已強制' : '未強制'}）。`,
                '一般使用者沒有多因素驗證。啟用 UniAuth 時密碼政策以 UniAuth 為準。',
              ],
              ['系統與服務獲得', '型別檢查、靜態檢查與自動測試（package.json 的 check 指令）。', '沒有第三方弱點掃描或滲透測試報告。'],
              [
                '系統與通訊保護',
                '傳輸使用 HTTPS 並送出 HSTS；頁面有 Content-Security-Policy；網頁版登入憑證放在 HttpOnly Cookie；學校串接的密鑰加密後儲存。',
                '靜態資料加密由 Cloudflare 提供，請依其文件確認。',
              ],
              ['系統與資訊完整性', '輸入以結構化規則驗證；上傳檔檢查大小、類型與檔頭；每日執行資料一致性檢查。', '沒有上傳檔病毒掃描。'],
            ],
          },
        },
      ],
    },
    {
      title: '六、個資委託處理條款範本（待法務審閱）',
      blocks: [
        {
          p: '【範本，未經律師審閱，不構成法律意見。】項目參考個人資料保護法施行細則關於委託監督的事項，條次與內容請法務依現行法規核對後再使用。括號處由雙方填寫。',
        },
        {
          list: [
            '委託範圍：甲方（【學校名稱】）委託乙方（【營運者名稱】）處理之個人資料類別如本審查包第二節；特定目的為【教學與課程管理】；期間為【起訖日期】。',
            '安全維護措施：乙方應採取【具體措施，可引用第五節並補足缺口】。',
            '複委託：乙方得複委託之對象以本審查包第三節標示「啟用」者為限；新增前應於【天數】日前書面通知並取得甲方同意。',
            '事故通知：乙方知悉個資外洩或違反本約時，應於【時限】內通知甲方【聯絡窗口】，說明事實、影響與補救措施。',
            '保留指示：甲方得就資料之處理與利用下達書面指示；乙方認指示違法時應立即告知。',
            '返還與刪除：契約終止或解除時，乙方應於【天數】日內依第四節返還資料、刪除持有之資料，並交付銷毀紀錄；備份到期日為【日期】。',
            '監督：甲方得於【頻率】要求乙方說明執行情形或進行查核。',
          ],
        },
      ],
    },
    {
      title: '七、30 分鐘 POC 驗收清單',
      blocks: [
        {
          p: '需要：一個教師帳號、一個學生測試帳號（請用測試用的信箱，不要用真實學生資料）、兩個瀏覽器視窗。每項打勾即完成。',
        },
        {
          table: {
            head: ['時間', '步驟', '預期結果', '通過'],
            rows: [
              [
                '0–3 分',
                '教師登入，到「帳號」→「教師常見問題」按「建立範例課程」（第一次開課時「課程」頁的引導裡也有）。',
                '出現範例課程，內有一筆範例點名、題目與一份考卷，沒有任何學生。',
                '□',
              ],
              ['3–6 分', '打開範例課程，瀏覽題目與考卷。', '題目與配分可見；考卷尚未開放。', '□'],
              ['6–10 分', '教師另建一門「POC 測試」課程；學生帳號輸入加課碼加入。', '教師端名單出現該學生。', '□'],
              ['10–16 分', '教師開啟快速點名；學生簽到。', '教師端即時顯示簽到結果。', '□'],
              ['16–21 分', '教師出一題選擇題並開放；學生作答；教師結束作答。', '教師端看到作答統計。', '□'],
              ['21–25 分', '教師匯出該課程的出缺席。', '下載到 CSV／Excel，中文正常顯示。', '□'],
              ['25–27 分', '用瀏覽器開發者工具的「網路」分頁重新整理頁面，比對連線的網域與第三節清單。', '沒有清單以外的第三方網域。', '□'],
              [
                '27–30 分',
                '刪除 POC 課程與範例課程；平台管理者到後台「稽核」查看紀錄。',
                '課程從清單消失；稽核看得到建立與刪除動作。',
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

export function renderReviewPack(env: Env, generatedAt: number): string {
  const date = new Date(generatedAt + 8 * HOUR).toISOString().slice(0, 16).replace('T', ' ');
  const body = sections(env)
    .map((s) => `<h2>${esc(s.title)}</h2>${s.blocks.map(renderBlock).join('')}`)
    .join('');
  const contact = env.SUPPORT_EMAIL?.trim() || '【待填】';
  return `<!doctype html><html lang="zh-Hant"><head><meta charset="utf-8"><title>UniCou 資料審查包</title><style>${STYLE}</style></head><body>
<h1>UniCou 資料審查包</h1>
<p>產生時間：${date}（台北時間）｜版本：${esc(env.UNICOU_VERSION_METADATA.id || '—')}｜聯絡窗口：${esc(contact)}</p>
<p>本文件由系統依程式內的政策值與本站目前設定產生，供學校審查參考。它不是認證、稽核報告或法律意見。「依據」欄的路徑指 UniCou 原始碼。</p>
${body}
</body></html>
`;
}

/** Rows of the audit log in a pack that asks for it (newest first); older ones stay in the console. */
export const AUDIT_EXPORT_MAX = 10_000;

/** The audit log without IP addresses and user agents: a reviewer needs who did what and when. */
async function auditCsv(env: Env): Promise<string> {
  const rows = await createDb(env.UNICOU_DB).select().from(auditEvents).orderBy(desc(auditEvents.createdAt)).limit(AUDIT_EXPORT_MAX);
  return toCsv([
    ['時間（UTC）', '動作', '操作者 ID', '課程 ID', '對象類型', '對象 ID', '內容'],
    ...rows.map((r) => [new Date(r.createdAt).toISOString(), r.action, r.actorId, r.courseId, r.targetType, r.targetId, r.detailsJson]),
  ]);
}

/** The zip the console downloads. `includeAudit` is for platform admins only (the route checks). */
export async function reviewPackZip(env: Env, opts: { includeAudit: boolean }, generatedAt = Date.now()): Promise<Uint8Array> {
  const files: Record<string, Uint8Array> = { 'unicou-review-pack.html': strToU8(renderReviewPack(env, generatedAt)) };
  if (opts.includeAudit) files['audit-log.csv'] = strToU8(await auditCsv(env));
  return zipSync(files);
}
