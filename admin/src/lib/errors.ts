/** Backend error code → 中文訊息 (codes: ../UniCou/error-codes.json). Unknown codes fall back to the code itself. */
const MESSAGES: Record<string, string> = {
  'admin.errForbiddenTarget': '校方帳號不能修改管理員帳號，也不能授予管理員身分。',
  'admin.errSelfModify': '不能修改自己的帳號。',
  'auth.errInvalidCredentials': 'Email 或密碼錯誤。',
  'auth.errAccountDisabled': '此帳號已停用或停權。',
  'auth.errTurnstileFailed': '人機驗證失敗，請重試。',
  'auth.errRecentSignInRequired': '為了安全，請重新登入後再執行此操作。',
  'auth.errSessionRevoked': '登入已失效，請重新登入。',
  'auth.errSessionExpired': '登入已過期，請重新登入。',
  'auth.errClientMismatch': '此網站來源未被 API 允許（請檢查 APP_ORIGINS）。',
  'common.errUnauthorized': '請先登入。',
  'common.errForbidden': '你沒有權限執行此操作。',
  'common.errForbiddenOrigin': '請求來源不被允許。',
  'common.errNotFound': '找不到資料。',
  'common.errConflict': '資料已被其他人更新，已重新載入最新內容。',
  'common.errValidation': '輸入內容不正確。',
  'common.errThrottled': '操作太頻繁，請稍後再試。',
  'common.errUnavailable': '服務暫時無法使用，請稍後再試。',
  'common.errInternal': '伺服器發生錯誤。',
  'courses.errArchived': '課程已封存。',
  'periods.validation.timeFormat': '時間格式須為 HH:MM。',
  'periods.validation.labelRequired': '節次名稱不可空白。',
  'periods.validation.labelTooLong': '節次名稱太長（最多 8 字）。',
  'periods.validation.labelDuplicate': '節次名稱不可重複。',
  'periods.validation.endBeforeStart': '結束時間必須晚於開始時間。',
  'periods.validation.overlap': '節次時間不可重疊。',
  'periods.validation.tooMany': '節次太多（最多 20 節）。',
  'periods.validation.required': '至少需要一個節次。',
  'periods.errCourseConflict': '有課程的上課時段超出新的節次表範圍。',
};

export function messageFor(code: string): string {
  return MESSAGES[code] ?? `發生錯誤（${code}）`;
}
