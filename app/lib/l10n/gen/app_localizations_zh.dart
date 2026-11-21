// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => 'UniCou';

  @override
  String get retry => '重試';

  @override
  String get loading => '載入中…';

  @override
  String get empty => '目前沒有資料';

  @override
  String get errorGeneric => '發生錯誤，請稍後再試';

  @override
  String requestIdLabel(String requestId) {
    return '錯誤代碼：$requestId';
  }

  @override
  String get copied => '已複製';

  @override
  String get err_admin_errSelfModify => '無法修改自己的帳號權限';

  @override
  String get err_attendance_errAnotherOpen => '已有進行中的點名，請先結束再開新的';

  @override
  String get err_attendance_errClosed => '點名已結束';

  @override
  String get err_attendance_errCodeInvalid => '點名碼錯誤或已過期';

  @override
  String get err_attendance_errCodeNotEnabled => '這張點名單沒有啟用點名碼';

  @override
  String get err_attendance_errLocationRequired => '需要定位才能簽到，請允許定位權限';

  @override
  String get err_attendance_errNotEditable => '點名已開始，無法修改設定';

  @override
  String get err_attendance_errNotOpenable => '這張點名單無法開放';

  @override
  String get err_attendance_errNotStarted => '點名尚未開始';

  @override
  String get err_attendance_errRadiusRange => '範圍半徑需介於 50 到 500 公尺';

  @override
  String get err_attendance_errSettling => '點名正在結算，請稍候再試';

  @override
  String get err_auth_errAccountDisabled => '帳號已停用，請聯絡管理員';

  @override
  String get err_auth_errClientMismatch => '登入方式不符，請重新整理頁面後再試';

  @override
  String get err_auth_errDuplicateRefreshCookie => '登入狀態異常，請重新登入';

  @override
  String get err_auth_errInvalidCredentials => '帳號或密碼錯誤';

  @override
  String get err_auth_errInvalidToken => '連結無效或已過期';

  @override
  String get err_auth_errRecentSignInRequired => '為了安全，請重新登入後再操作';

  @override
  String get err_auth_errSessionExpired => '登入已逾時，請重新登入';

  @override
  String get err_auth_errSessionRevoked => '已在其他裝置登出或工作階段失效，請重新登入';

  @override
  String get err_auth_errTokenExpired => '登入已逾時，請重新登入';

  @override
  String get err_auth_errTurnstileFailed => '機器人驗證失敗，請再試一次';

  @override
  String get err_client_errNetwork => '目前離線或網路不穩，請檢查網路後再試';

  @override
  String get err_client_errUnknown => '發生未知錯誤，請稍後再試';

  @override
  String get err_common_errConflict => '資料已被其他人修改，請重新載入';

  @override
  String get err_common_errForbidden => '沒有權限執行這個操作';

  @override
  String get err_common_errForbiddenOrigin => '請求來源不被允許';

  @override
  String get err_common_errIdempotencyMismatch => '重送的內容與原本不同';

  @override
  String get err_common_errIdempotencyRequired => '請求缺少必要的識別碼';

  @override
  String get err_common_errInternal => '系統發生錯誤，請稍後再試';

  @override
  String get err_common_errNotFound => '找不到資料';

  @override
  String get err_common_errPayloadTooLarge => '資料太大，無法上傳';

  @override
  String get err_common_errThrottled => '操作太頻繁，請稍後再試';

  @override
  String get err_common_errUnauthorized => '請先登入';

  @override
  String get err_common_errUnavailable => '服務暫時無法使用，請稍後再試';

  @override
  String get err_common_errUnsupportedMediaType => '不支援的資料格式';

  @override
  String get err_common_errValidation => '輸入內容有誤，請檢查欄位';

  @override
  String get err_courses_errJoinCodeInvalid => '加課碼錯誤或已停用';

  @override
  String get err_courses_errNotStudentAccount => '只有學生帳號可以加入課程';

  @override
  String get err_courses_errRosterFull => '課程人數已達上限';

  @override
  String get err_export_errExpired => '匯出檔已過期，請重新匯出';

  @override
  String get err_export_errNotReady => '匯出檔尚未完成';

  @override
  String get err_hw_errFileInvalid => '檔案無效，請重新上傳';

  @override
  String get err_hw_errNotPublished => '作業尚未發布';

  @override
  String get err_hw_errPastDue => '已超過繳交期限';

  @override
  String get err_live_errAlreadyAnswered => '已作答，這題不開放修改';

  @override
  String get err_live_errBadMessage => '即時連線訊息格式錯誤';

  @override
  String get err_live_errClosed => '題目已結束作答';

  @override
  String get err_live_errExtendBeyondCap => '延長後會超過最長開放時間';

  @override
  String get err_live_errInvalidAnswer => '答案格式不正確';

  @override
  String get err_live_errNotEditable => '題目已播放，無法修改內容';

  @override
  String get err_live_errNotOpenable => '題目尚未完成，無法播放';

  @override
  String get err_live_errNotRevealed => '教師尚未公布結果';

  @override
  String get err_live_errSettling => '題目正在結算，請稍候再試';

  @override
  String get err_live_errStillOpen => '題目仍在進行中，請先停止';

  @override
  String get err_live_errTicketInvalid => '即時連線驗證失敗，正在重新連線';

  @override
  String get err_live_errTimeUp => '未於時限內送出';

  @override
  String get err_roster_errCannotRemoveStaff => '無法移除教師或助教';

  @override
  String get err_roster_errImportConflict => '匯入期間名單有變動，請重新預覽';

  @override
  String get err_roster_errImportInProgress => '另一份名單正在匯入，請稍候';

  @override
  String get err_roster_errImportNotPending => '這份匯入預覽已使用或已過期';

  @override
  String get err_roster_errNotStudentAccount => '這個帳號不是學生帳號';

  @override
  String get err_upload_errAlreadyUploaded => '檔案已上傳';

  @override
  String get err_upload_errContentMismatch => '檔案內容與格式不符';

  @override
  String get err_upload_errLengthRequired => '無法判斷檔案大小，請重新選擇檔案';

  @override
  String get err_upload_errNotAvailable => '檔案不存在或無權存取';

  @override
  String get err_upload_errTokenInvalid => '上傳連結已失效，請重新上傳';

  @override
  String get err_upload_errTypeNotAllowed => '不支援這種檔案格式';
}

/// The translations for Chinese, as used in Taiwan (`zh_TW`).
class AppLocalizationsZhTw extends AppLocalizationsZh {
  AppLocalizationsZhTw() : super('zh_TW');
}
