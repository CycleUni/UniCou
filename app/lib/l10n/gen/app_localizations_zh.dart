// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get mediaImageLabel => '圖片';

  @override
  String get mediaZoom => '放大圖片';

  @override
  String get mediaZoomIn => '放大';

  @override
  String get mediaZoomOut => '縮小';

  @override
  String get groupAnswering => '作答';

  @override
  String get groupAnalysis => '分析';

  @override
  String get groupManage => '管理';

  @override
  String get groupDisplay => '顯示';

  @override
  String get groupTools => '工具';

  @override
  String get groupExam => '考試';

  @override
  String get groupFile => '檔案';

  @override
  String get exportMenu => '匯出';

  @override
  String get mediaReload => '重新載入圖片';

  @override
  String get retry => '重試';

  @override
  String get loading => '載入中…';

  @override
  String get empty => '目前沒有資料';

  @override
  String get errorGeneric => '發生錯誤，請稍後再試';

  @override
  String get copied => '已複製';

  @override
  String get err_admin_errImportRunExists => '此學校已有一筆尚未完成的匯入，請先套用或取消';

  @override
  String get err_admin_errImportState => '這筆匯入目前的狀態無法執行此操作';

  @override
  String get err_admin_errImportHeld => '這筆匯入因安全檢查暫停，請確認原因後再套用';

  @override
  String get err_admin_errImportIncomplete => '檔案尚未完整上傳，請重新匯入';

  @override
  String get err_admin_errImportPlatformOnly => '這筆匯入需由平台管理員套用';

  @override
  String get err_admin_errTermExists => '已有相同代碼的學期。';

  @override
  String get err_admin_errTermOverlap => '日期與另一個學期重疊。';

  @override
  String get err_admin_errForbiddenTarget => '校方帳號無法修改管理員帳號，亦無法授予管理員身分';

  @override
  String get err_admin_errNoSchool => '你的帳號尚未指派學校，沒有可管理的內容';

  @override
  String get err_admin_errRolesInUniauth => '校方身分改在 CycleUni 後台指派';

  @override
  String get err_admin_errSchoolRequired => '請指定要操作的學校';

  @override
  String get err_admin_errApplicationClosed => '這筆教師申請已處理或已撤回';

  @override
  String get err_admin_errSchoolInUse => '此學校仍有成員，無法刪除';

  @override
  String get err_admin_errSchoolNameTaken => '已有同名學校，請使用其他名稱';

  @override
  String get err_admin_errSelfModify => '無法修改自己的帳號權限';

  @override
  String get err_attendance_errAnotherOpen => '已有進行中的點名。請先結束該點名，再開始新的點名。';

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
  String get err_auth_errExamSessionScope => '此登入僅供本次考試作答使用';

  @override
  String get err_auth_errExamSessionEnded => '考試已結束，考試專用的登入已失效';

  @override
  String get err_auth_errDuplicateRefreshCookie => '登入狀態異常，請重新登入';

  @override
  String get err_auth_errInvalidCredentials => '帳號或密碼錯誤';

  @override
  String get err_auth_errRecentSignInRequired => '為了安全，請重新登入以確認身分後再試';

  @override
  String get err_auth_errPasskeyChallenge => '通行密鑰驗證已逾時，請再試一次';

  @override
  String get err_auth_errPasskeyInvalid => '通行密鑰驗證失敗，請再試一次';

  @override
  String get err_auth_errPasskeyLast => '管理員至少要保留一種密碼以外的登入方式。請先連結 Google 或 Apple，再移除最後一把通行密鑰。';

  @override
  String get err_auth_errPasskeyLimit => '已達通行密鑰數量上限。請先刪除未使用的通行密鑰。';

  @override
  String get err_auth_errSecondFactorRequired => '此帳號需要兩步驟驗證。請改用 Google、Apple 或學校帳號登入；如需使用通行密鑰，請在網頁版選擇「使用 CycleUni 帳號登入」。';

  @override
  String get err_auth_errSecondFactorEnrolRequired => '此帳號需要兩步驟驗證。請新增通行密鑰，或改用 Google、Apple 或學校帳號登入。';

  @override
  String get err_auth_errSessionExpired => '登入已逾時，請重新登入';

  @override
  String get err_auth_errSessionRevoked => '已在其他裝置登出或工作階段失效，請重新登入';

  @override
  String get err_auth_errTokenExpired => '登入已逾時，請重新登入';

  @override
  String get err_client_errNetwork => '目前處於離線狀態，或網路連線不穩定。請檢查網路連線後再試。';

  @override
  String get err_client_errUnknown => '發生未知錯誤，請稍後再試';

  @override
  String get err_client_errDemoReadOnly => '示範模式無法執行此操作，也不會儲存資料。登入 UniCou 後即可使用。';

  @override
  String get err_client_errDemoNoData => '示範模式未提供此資料。登入 UniCou 後即可使用。';

  @override
  String get err_common_errConflict => '資料已被其他人修改，請重新載入';

  @override
  String get err_common_errForbidden => '沒有權限執行此操作';

  @override
  String get err_common_errForbiddenOrigin => '請求來源不被允許';

  @override
  String get err_common_errIdempotencyMismatch => '重送的內容與原本不同';

  @override
  String get err_common_errIdempotencyRequired => '請求缺少必要的識別碼';

  @override
  String get err_common_errInternal => '系統發生錯誤，請稍後再試';

  @override
  String get err_common_errLimitReached => '數量已達上限，無法再新增';

  @override
  String get err_common_errNotFound => '找不到此資料。請重新整理頁面後再試。';

  @override
  String get err_common_errPayloadTooLarge => '資料過大，無法上傳';

  @override
  String get err_common_errThrottled => '操作過於頻繁，請稍後再試';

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
  String get err_courses_errClaimInvitation => '此學號在名單中已有一份尚未認領的邀請。請先確認學號；若學號正確，請改用學校信箱登入。';

  @override
  String get err_roster_errInviteNotPending => '此成員沒有待認領的邀請，不需要續期';

  @override
  String get err_courses_errNotStudentAccount => '這個帳號無法以學生身分加入課程';

  @override
  String get err_courses_errRosterFull => '課程人數已達上限';

  @override
  String get err_courses_errStaffLimit => '這門課的教師與助教人數已達上限（含尚未接受的邀請）';

  @override
  String get err_courses_errTermCourseLimit => '這段期間可建立的課程數已達上限';

  @override
  String get err_export_errExpired => '匯出檔已過期，請重新匯出';

  @override
  String get err_export_errNotReady => '匯出檔尚未產生完成，請稍候再試';

  @override
  String get err_hw_errFileInvalid => '檔案無效，請重新上傳';

  @override
  String get err_hw_errNotPublished => '作業尚未發布';

  @override
  String get err_hw_errPastDue => '已超過繳交期限';

  @override
  String get err_hw_errNoMaxScore => '此作業未設定滿分，無法評分';

  @override
  String get err_hw_errNotSubmitted => '學生尚未繳交，無法批改';

  @override
  String get err_hw_errRevealClosed => '回應期限已過，分數已自動顯示，重新整理即可看到';

  @override
  String get err_hw_errRevealLocked => '此作業已開啟回饋先行，無法重新繳交';

  @override
  String get err_hw_errRevealNoResponse => '學生尚未回應，沒有可確認的內容';

  @override
  String get err_hw_errRevealNoRevision => '此作業不接受修訂版繳交';

  @override
  String get err_hw_errRevealNotGraded => '教師尚未完成批改';

  @override
  String get err_hw_errRevealOff => '這份作業沒有開啟回饋先行';

  @override
  String get err_hw_errRevealReleased => '成績已公布，不需要回饋先行';

  @override
  String get err_hw_errRevealRemindedRecently => '已傳送提醒，6 小時內僅能提醒一次';

  @override
  String get err_hw_errRevealResponded => '已完成回應。每份作業僅能回應一次。';

  @override
  String get err_hw_errRevealStillOpen => '作業仍在收件中，截止或關閉後才能開啟回饋先行';

  @override
  String get err_hw_errRevealUngraded => '仍有已繳交的作業沒有分數或文字評語，全部批改完成後才能開啟回饋先行';

  @override
  String get err_live_errAlreadyAnswered => '已作答，此題不開放修改答案';

  @override
  String get err_live_errBadMessage => '即時連線訊息格式錯誤';

  @override
  String get err_live_errClosed => '題目已結束作答';

  @override
  String get err_live_errExtendBeyondCap => '延長後會超過最長開放時間';

  @override
  String get err_live_errInvalidAnswer => '答案格式不正確';

  @override
  String get err_live_errNotEditable => '此題目已開放作答，無法修改內容';

  @override
  String get err_live_errNotOpenable => '題目尚未完成，無法開放作答。請完成題目內容後再試。';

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
  String get err_roster_errCannotRemoveStaff => '無法在此移除教師或助教。請至「教師與助教」進行管理。';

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

  @override
  String get v_activities_validation_durationTooLong => '作答時間過長';

  @override
  String get v_activities_validation_folderNotFound => '找不到這個章節';

  @override
  String get v_activities_validation_itemType => '題型不正確';

  @override
  String get v_activities_validation_needTwoOptions => '至少需要兩個選項';

  @override
  String get v_activities_validation_optionLabelRequired => '請輸入選項內容';

  @override
  String get v_activities_validation_optionLabelTooLong => '選項內容過長';

  @override
  String get v_activities_validation_promptRequired => '請輸入題目';

  @override
  String get v_activities_validation_promptTooLong => '題目過長';

  @override
  String get v_activities_validation_questionNeedsOneItem => '至少需要一個小題';

  @override
  String get v_activities_validation_singleOneCorrect => '單選題僅能有一個正確答案';

  @override
  String get v_activities_validation_textHasNoOptions => '問答題不可包含選項';

  @override
  String get v_activities_validation_tooManyOptions => '選項數量超過上限';

  @override
  String get v_attendance_validation_centerRequired => '需要設定定位中心點';

  @override
  String get v_attendance_validation_codeFormat => '點名碼格式不正確';

  @override
  String get v_attendance_validation_leaveTypeOnlyForLeave => '僅請假狀態可設定假別';

  @override
  String get v_attendance_validation_windowRange => '時間區間不正確';

  @override
  String get v_auth_validation_displayNameRequired => '請輸入姓名';

  @override
  String get v_auth_validation_displayNameTooLong => '姓名最多 50 個字';

  @override
  String get v_auth_validation_invalidClient => '用戶端類型不正確';

  @override
  String get v_auth_validation_invalidToken => '連結無效或已過期';

  @override
  String get v_common_validation_emailTooLong => 'Email 過長';

  @override
  String get v_common_validation_idempotencyKeyFormat => '請求識別碼格式不正確';

  @override
  String get v_common_validation_invalidCursor => '分頁參數不正確';

  @override
  String get v_common_validation_invalidEmail => 'Email 格式不正確';

  @override
  String get v_common_validation_invalidId => '識別碼格式不正確';

  @override
  String get v_common_validation_invalidJson => '資料格式不正確';

  @override
  String get v_common_validation_invalidLimit => '數量參數不正確';

  @override
  String get v_common_validation_nothingToUpdate => '沒有任何變更';

  @override
  String get v_common_validation_unexpectedBody => '這個請求不接受內容';

  @override
  String get v_common_validation_invalid_type => '格式不正確';

  @override
  String get v_common_validation_too_small => '內容過短或數值過小';

  @override
  String get v_common_validation_too_big => '內容過長或數值過大';

  @override
  String get v_common_validation_invalid_format => '格式不正確';

  @override
  String get v_common_validation_invalid_value => '數值不在允許範圍';

  @override
  String get v_common_validation_not_multiple_of => '數值不正確';

  @override
  String get v_common_validation_unrecognized_keys => '包含不支援的欄位';

  @override
  String get v_common_validation_invalid_union => '格式不正確';

  @override
  String get v_common_validation_invalid_key => '格式不正確';

  @override
  String get v_common_validation_invalid_element => '格式不正確';

  @override
  String get v_common_validation_custom => '內容不正確';

  @override
  String get v_courses_validation_descriptionTooLong => '課程說明最多 2000 字';

  @override
  String get v_courses_validation_joinCodeFormat => '加課碼為 6 碼英數字';

  @override
  String get v_courses_validation_studentNoRequired => '請輸入學號';

  @override
  String get v_courses_validation_titleRequired => '請輸入課程名稱';

  @override
  String get v_courses_validation_titleTooLong => '課程名稱最多 100 字';

  @override
  String get v_exports_validation_activityRequired => '請選擇題目';

  @override
  String get v_folders_validation_nameRequired => '請輸入章節名稱';

  @override
  String get v_folders_validation_nameTooLong => '章節名稱最多 50 字';

  @override
  String get v_courses_validation_semesterInvalid => '學期格式不正確';

  @override
  String get v_courses_validation_semesterNotSelectable => '僅能選擇本學期或下學期';

  @override
  String get v_courses_validation_regionInvalid => '學期制不正確';

  @override
  String get v_courses_validation_dateModeInvalid => '請重新選擇課程期間';

  @override
  String get v_courses_validation_dateModeManaged => '學校管理的課程僅能依學期設定';

  @override
  String get v_courses_validation_dateNotForMode => '此課程期間類型不需要此欄位';

  @override
  String get v_courses_validation_dateInvalid => '日期不正確';

  @override
  String get v_courses_validation_dateRequired => '請選擇日期';

  @override
  String get v_courses_validation_dateOrder => '結束日期不可早於開始日期';

  @override
  String get v_courses_validation_dateEnded => '結束日期不可早於今天';

  @override
  String get v_courses_validation_dateTooFar => '日期須在今天前後 3 年以內';

  @override
  String get v_courses_validation_dateTooLong => '課程期間最長 3 年';

  @override
  String get v_hw_validation_titleRequired => '請輸入作業名稱';

  @override
  String get v_hw_validation_tooManyAttachments => '附件數量超過上限';

  @override
  String get v_hw_validation_maxScoreRange => '滿分需大於 0、最多 1000，最多兩位小數';

  @override
  String get v_hw_validation_revealUntil => '回應期限須晚於目前時間，且在 60 天以內';

  @override
  String get v_hw_validation_revealPoint => '請從評語中選擇一項重點';

  @override
  String get v_hw_validation_revealNote => '說明須為 20 到 200 字；上傳修訂版時可免填';

  @override
  String get v_hw_validation_scoreRange => '分數需介於 0 與滿分之間';

  @override
  String get v_hw_validation_maxBelowScores => '已有分數高於此滿分，請先調低該分數';

  @override
  String get v_live_validation_invalidAnswer => '答案格式不正確';

  @override
  String get v_live_validation_upgradeRequired => '請更新 App 後再試';

  @override
  String get v_roster_validation_csvEmpty => '檔案沒有資料列';

  @override
  String get v_roster_validation_csvMissingEmailColumn => '缺少 Email 欄位';

  @override
  String get v_roster_validation_csvTooManyRows => '資料列超過上限';

  @override
  String get v_roster_validation_duplicateEmail => 'Email 重複';

  @override
  String get v_roster_validation_duplicateStudentNo => '學號重複';

  @override
  String get v_roster_validation_invalidEmail => 'Email 格式不正確';

  @override
  String get v_roster_validation_isStaff => '此帳號是課程教師或助教';

  @override
  String get v_roster_validation_nameTooLong => '姓名過長';

  @override
  String get v_roster_validation_notStudentAccount => '此帳號不是學生帳號';

  @override
  String get v_roster_validation_studentNoInvalid => '學號格式不正確';

  @override
  String get v_roster_validation_studentNoTaken => '學號已被使用';

  @override
  String get v_upload_validation_contentType => '檔案類型不支援';

  @override
  String get v_upload_validation_lengthMismatch => '檔案大小不符，請重新上傳';

  @override
  String get validationGeneric => '欄位內容不正確';

  @override
  String retryInSeconds(int n) {
    return '請在 $n 秒後再試';
  }

  @override
  String get loginTitle => '登入';

  @override
  String get loginAction => '登入';

  @override
  String get signInCancelled => '已取消登入，請重新選擇登入方式';

  @override
  String get signInInBrowser => '請在開啟的瀏覽器頁面完成登入，完成後將自動返回。';

  @override
  String get deleteAccountTitle => '刪除帳號';

  @override
  String get deleteAccountHint => '永久刪除帳號與個人資料';

  @override
  String get deleteAccountMessage => '刪除後無法復原：你的 Email、姓名、登入方式、好友與自訂課表都會清除，所有裝置會登出。課程中的作答與出缺席紀錄會保留給教師，但顯示為「已刪除的使用者」。';

  @override
  String get deleteAccountWord => '刪除';

  @override
  String deleteAccountTypeToConfirm(String word) {
    return '請輸入「$word」確認';
  }

  @override
  String get err_auth_errDeleteOwnsCourses => '你仍是課程的主授教師，請先刪除課程或改由其他教師主授';

  @override
  String get err_auth_errAppleNotConfigured => 'Apple 登入尚未開放';

  @override
  String get err_auth_errAppleTokenInvalid => 'Apple 登入驗證失敗，請再試一次';

  @override
  String get err_auth_errAppleAccountMismatch => '這個 Email 的帳號已連結另一個 Apple 帳號';

  @override
  String get err_auth_errIdentityTaken => '此登入方式已綁定另一個帳號。請改用該帳號登入，或進行帳號合併。';

  @override
  String get err_auth_errLastSignInMethod => '帳號至少需要保留一種登入方式';

  @override
  String get err_auth_errMergeRoleConflict => '兩個帳號在同一課程中分別為教師或助教與學生，無法合併';

  @override
  String get err_auth_errMergeBusy => '另一個帳號的課程正在點名或作答，或還有未結束的考試時段，請結束後再合併';

  @override
  String get err_auth_errMergeSuspended => '另一個帳號已被停權或停用，無法合併；請先由管理員處理';

  @override
  String get err_auth_errMergeTokenInvalid => '合併確認已過期，請重新連結一次';

  @override
  String get ssoFormTitle => '帳號密碼登入';

  @override
  String get sessionEnded => '已在其他裝置登出或工作階段失效，請重新登入';

  @override
  String get signedOutNotice => '已登出';

  @override
  String get signOutOwedNotice => '已在此登出，但尚未通知伺服器。恢復連線後會自動完成登出。';

  @override
  String get fieldEmail => 'Email';

  @override
  String get fieldPassword => '密碼';

  @override
  String get fieldDisplayName => '姓名';

  @override
  String get fieldDate => '日期';

  @override
  String get fieldTime => '時間';

  @override
  String get accountTitle => '帳號';

  @override
  String get accountGroupAccount => '我的';

  @override
  String get accountGroupClasses => '上課';

  @override
  String get accountGroupPrefs => '偏好';

  @override
  String get securityTitle => '登入與安全';

  @override
  String get roleStudent => '學生';

  @override
  String get roleTa => '助教';

  @override
  String get roleTeacher => '教師';

  @override
  String get roleAdmin => '管理員';

  @override
  String get emailNotVerified => 'Email 尚未驗證';

  @override
  String get signInAgain => '重新登入';

  @override
  String get logout => '登出';

  @override
  String get demoStartOver => '清除示範資料並重新開始';

  @override
  String get examTryAsStudent => '以學生身分試考';

  @override
  String get logoutAll => '登出所有裝置';

  @override
  String get cancel => '取消';

  @override
  String get confirm => '確定';

  @override
  String labelColon(String label, String value) {
    return '$label：$value';
  }

  @override
  String labelWithNote(String label, String note) {
    return '$label（$note）';
  }

  @override
  String get save => '儲存';

  @override
  String get delete => '刪除';

  @override
  String get rename => '重新命名';

  @override
  String get reload => '重新載入';

  @override
  String get copy => '複製';

  @override
  String get moveUp => '上移';

  @override
  String get moveDown => '下移';

  @override
  String get coursesTitle => '我的課程';

  @override
  String get courseCreate => '建立課程';

  @override
  String get courseCreateFirst => '建立第一門課';

  @override
  String get courseEdit => '編輯課程';

  @override
  String get courseInfo => '課程資訊';

  @override
  String get courseFieldTitle => '課程名稱';

  @override
  String get courseFieldSemester => '學期';

  @override
  String courseTermCurrent(String term) {
    return '$term（本學期）';
  }

  @override
  String courseTermNext(String term) {
    return '$term（下學期）';
  }

  @override
  String get courseTermNextHint => '學期開始前，可在課表切換到下學期查看';

  @override
  String get courseTermNone => '未分學期';

  @override
  String get courseDateMode => '課程期間';

  @override
  String get courseDateModeTerm => '學期';

  @override
  String get courseDateModeRange => '自訂日期';

  @override
  String get courseDateModeOpen => '無限期';

  @override
  String get courseStartDate => '開始日期';

  @override
  String get courseStartDateOptional => '開始日期（選填）';

  @override
  String get courseEndDate => '結束日期';

  @override
  String get courseEndDateHint => '含結束當天';

  @override
  String get courseOpenHintYear => '一年沒有活動會自動封存';

  @override
  String courseOpenHint(int days) {
    return '$days 天沒有活動會自動封存';
  }

  @override
  String courseDatesFrom(String date) {
    return '$date 起，無限期';
  }

  @override
  String get courseRegionDateHint => '日期以這個地區的時間計算';

  @override
  String get courseFieldRegion => '學期制';

  @override
  String courseRegionOption(String name, String code) {
    return '$name（$code）';
  }

  @override
  String get courseRegionTw => '台灣';

  @override
  String get courseRegionHk => '香港';

  @override
  String get courseRegionCn => '中國大陸';

  @override
  String get courseRegionJp => '日本';

  @override
  String get courseRegionKr => '韓國';

  @override
  String get courseRegionUs => '美國';

  @override
  String get courseRegionAu => '澳洲';

  @override
  String get courseRegionUk => '英國';

  @override
  String get courseFieldDescription => '課程說明';

  @override
  String get courseRoleOwner => '教師';

  @override
  String get courseRoleTa => '助教';

  @override
  String get courseRoleStudent => '學生';

  @override
  String get coursesEmptyTeacher => '尚無課程，請建立第一門課程';

  @override
  String get coursesEmptyStudent => '尚未加入課程，請輸入教師提供的加課碼';

  @override
  String get coursesEmptyOther => '尚未加入任何課程';

  @override
  String get courseJoin => '加入課程';

  @override
  String get courseJoinIntro => '請輸入教師提供的 6 碼加課碼。';

  @override
  String get courseJoinCode => '加課碼';

  @override
  String get courseJoinAction => '加入';

  @override
  String get joinCodeDisabled => '加課碼已停用，學生無法自行加入';

  @override
  String get joinCodeHint => '學生在「加入課程」輸入此碼即可加入。重設後舊碼立即失效。';

  @override
  String get joinCodeReset => '重設加課碼';

  @override
  String get joinCodeResetConfirm => '重設後，原加課碼將立即失效。確定要重設嗎？';

  @override
  String get joinCodeEnable => '啟用加課碼';

  @override
  String get joinCodeDisable => '停用加課碼';

  @override
  String get joinCodeDisableConfirm => '停用後，學生將無法使用目前的加課碼加入課程。已加入課程的學生不受影響。確定要停用嗎？';

  @override
  String get joinCodeEnableConfirm => '重新啟用後，系統將產生新的加課碼。停用前的加課碼將無法使用，學生須使用新碼加入課程。確定要重新啟用嗎？';

  @override
  String get courseSetupTitle => '設定新課程';

  @override
  String get courseSetupSkip => '稍後設定';

  @override
  String get courseSetupIntro => '課程已建立。完成以下兩個步驟後，學生即可加入並在課表中看到本課程；之後皆可在「設定」修改。';

  @override
  String get courseSetupStepTimes => '選擇上課時間';

  @override
  String get courseSetupPeriodsOptional => '學校節次時間不同時，可自訂本課程的節次表（選填）';

  @override
  String get courseSetupStepJoin => '開放學生加入';

  @override
  String get courseSetupStepJoinHint => '將加課碼提供給學生，或以全螢幕顯示';

  @override
  String get courseSetupDone => '完成，進入課程';

  @override
  String get joinCodePresent => '全螢幕顯示';

  @override
  String get joinCodeFullScreenHint => '開啟 UniCou →「加入課程」，輸入加課碼';

  @override
  String get inviteStudents => '邀請學生';

  @override
  String get inviteByRoster => '手動新增或匯入名單';

  @override
  String get inviteByRosterHint => '用 Email 或學號新增，或上傳 CSV';

  @override
  String emptyCourseBanner(String code) {
    return '本課程尚無學生。請學生在「加入課程」輸入加課碼 $code。';
  }

  @override
  String get emptyCourseBannerDisabled => '本課程尚無學生，且加課碼未啟用。請點選「邀請學生」以新增學生。';

  @override
  String get foldersTitle => '章節';

  @override
  String get foldersEmpty => '尚無章節。章節可用於將題目分組。';

  @override
  String get folderAdd => '新增章節';

  @override
  String get folderName => '章節名稱';

  @override
  String get folderDelete => '刪除章節';

  @override
  String folderDeleteConfirm(String name) {
    return '章節內的題目不會被刪除。確定要刪除「$name」嗎？';
  }

  @override
  String get tabLive => '即時';

  @override
  String get tabActivities => '題目';

  @override
  String get tabActivitiesStaff => '題庫';

  @override
  String get tabAttendance => '點名';

  @override
  String get tabStats => '統計';

  @override
  String get tabSettings => '設定';

  @override
  String get tabHubStudent => '紀錄';

  @override
  String get groupTeach => '上課';

  @override
  String get groupWork => '評量';

  @override
  String get groupNews => '公告';

  @override
  String get groupStudents => '學生與成績';

  @override
  String get tabLiveStaff => '課堂互動';

  @override
  String get hubActivityResults => '作答結果';

  @override
  String get hubMyAttendance => '我的出席紀錄';

  @override
  String get hubRoster => '學生名單';

  @override
  String get hubStats => '作答統計';

  @override
  String get hubSettings => '設定';

  @override
  String get hubRosterHint => '新增、匯入學生及管理助教';

  @override
  String get hubGroupsHint => '用於分組作答與同儕互評';

  @override
  String get hubAttendanceHint => '各學生出席、遲到與缺席次數';

  @override
  String get hubGradesHint => '權重設定與總分';

  @override
  String get hubStatsHint => '答題率、答對率與課後報告';

  @override
  String get hubAlertsHint => '達預警條件的學生';

  @override
  String get hubExports => '匯出';

  @override
  String get hubExportsHint => '下載 CSV 或 Excel';

  @override
  String get backToCourses => '回到我的課程';

  @override
  String get staffOnly => '僅教師與助教可使用此頁面';

  @override
  String get optional => '選填';

  @override
  String get fieldStudentNo => '學號';

  @override
  String get rosterStudents => '學生';

  @override
  String get rosterStaff => '教師與助教';

  @override
  String get rosterSearchHint => '搜尋姓名、學號或 Email';

  @override
  String get rosterNoMatch => '找不到符合的成員';

  @override
  String get rosterEmpty => '名單中尚無學生，可匯入名單或單筆加入學生';

  @override
  String get rosterImport => '匯入名單';

  @override
  String get memberAdd => '新增學生';

  @override
  String get memberAddAction => '新增';

  @override
  String get memberAdded => '已加入課程';

  @override
  String get memberAddedNewAccount => '已建立邀請，系統不會寄信，請自行通知。對方以相同 Email 的 Google 或 Apple 帳號登入後即可加入，邀請 90 天內有效，可在名單續期。';

  @override
  String get memberAlreadyIn => '這位學生已在課程中';

  @override
  String get memberRemove => '退選';

  @override
  String memberRemoveConfirm(String name) {
    return '退選後，作答與出缺席紀錄仍會保留。確定要將「$name」退選嗎？';
  }

  @override
  String get memberNotActivated => '邀請中';

  @override
  String get importIntro => '請選擇 Excel、CSV 或學校系統匯出的名單。一般表格須包含「學號」（或 student_no）或「Email」欄位，也可僅含學號一欄。';

  @override
  String get importTemplatesTitle => '範本';

  @override
  String get importTemplatesNote => '名單含 Email 時，才會新增或邀請學生。僅含學號時不會加入任何人，僅與以加課碼加入的學生比對；名單也可保留，供之後加入的學生比對。';

  @override
  String get importTemplateFullTitle => '完整名單（學號、姓名、Email、組別）';

  @override
  String get importTemplateNumbersTitle => '只有學號';

  @override
  String get importTemplateXlsx => '下載 Excel';

  @override
  String get importTemplateCsv => '下載 CSV';

  @override
  String get importPick => '選擇名單檔案';

  @override
  String get importParsing => '解析中…';

  @override
  String importTotal(int n) {
    return '共 $n 列';
  }

  @override
  String importNew(int n) {
    return '新帳號 $n';
  }

  @override
  String importExisting(int n) {
    return '既有帳號 $n';
  }

  @override
  String importAlready(int n) {
    return '已在課程 $n';
  }

  @override
  String importErrors(int n) {
    return '錯誤 $n';
  }

  @override
  String get importErrorsSkipped => '錯誤列不會匯入；可修正檔案後重新選擇。';

  @override
  String get importStatusNew => '尚無帳號，將建立邀請';

  @override
  String get importStatusExisting => '既有帳號，將加入課程';

  @override
  String get importStatusAlready => '已在課程中，略過';

  @override
  String get importChooseAnother => '重新選擇檔案';

  @override
  String get importNotYetBanner => '尚未匯入：目前僅為預覽。點選「確認匯入」後，名單中的學生才會加入課程。';

  @override
  String importConfirm(int n) {
    return '確認匯入 $n 位';
  }

  @override
  String importDone(int n, int created) {
    return '已加入 $n 位學生，其中新建 $created 個帳號';
  }

  @override
  String importPendingInvitations(int n) {
    return '其中 $n 位尚無帳號，已建立邀請，系統不會寄信，請自行通知。對方以相同 Email 的 Google 或 Apple 帳號登入後即可加入，邀請 90 天內有效，可在名單續期。';
  }

  @override
  String get importBackToRoster => '回到名單';

  @override
  String get languageTitle => '語言';

  @override
  String get languageSystem => '跟隨系統';

  @override
  String get languageZhTw => '繁體中文';

  @override
  String get languageEn => 'English';

  @override
  String get attOnTime => '準時';

  @override
  String get attLate => '遲到';

  @override
  String get attLeave => '請假';

  @override
  String get attAbsent => '未到';

  @override
  String get attModeQuick => '快速點名';

  @override
  String get attModeGps => 'GPS 點名';

  @override
  String get attModeManual => '人工點名';

  @override
  String get attModeQuickHint => '學生須於時限內點選「簽到」。';

  @override
  String get attModeGpsHint => '以你目前的位置為中心，超出範圍的簽到會標示為疑似場外，由你確認。';

  @override
  String get attModeManualHint => '學生無法自行簽到，須於名單中逐一標記出席狀態。';

  @override
  String get attPhaseOpen => '進行中';

  @override
  String get attPhaseSettling => '結算中…';

  @override
  String get attPhaseScheduled => '排程中';

  @override
  String get attPhaseCancelled => '已取消';

  @override
  String get attPhaseClosed => '已結束';

  @override
  String get gpsOutOfRange => '疑似場外';

  @override
  String get gpsLowAccuracy => '定位精確度不足';

  @override
  String get gpsConfirmed => '位置已確認';

  @override
  String get gpsConfirmAction => '確認位置';

  @override
  String get attLeaveType => '假別';

  @override
  String get attStart => '開始點名';

  @override
  String get attOnTimeMin => '準時時間';

  @override
  String get attLateMin => '遲到時間';

  @override
  String get minutesUnit => '分鐘';

  @override
  String get attRecordLate => '記錄遲到（關閉時一律視為準時）';

  @override
  String get attCodeRequired => '需要點名碼';

  @override
  String get attCodeRequiredHint => '學生須輸入投影上每 10 秒更新的 6 位數點名碼';

  @override
  String get attScanButton => '掃描投影 QR code';

  @override
  String get attScanOtherSheet => '此 QR code 不屬於本次點名，請掃描投影畫面目前顯示的 QR code';

  @override
  String get attScanNotCheckIn => '此 QR code 不是 UniCou 的點名 QR code';

  @override
  String get scanTitle => '掃描 QR code';

  @override
  String get scanHint => '對準點名、加入課程、好友或分享題目集的 QR code，會自動開啟對應的頁面。';

  @override
  String get scanOpening => '正在開啟相機。系統詢問時請允許使用相機。';

  @override
  String get scanUnknown => '無法使用此 QR code。僅支援 UniCou 的點名、加入課程、好友與分享題目集 QR code。';

  @override
  String get scanDenied => '未取得相機權限。請在系統或瀏覽器設定中允許使用相機後再試一次。';

  @override
  String get scanBusy => '相機正由其他 App 或分頁使用。請關閉後再試一次。';

  @override
  String get scanUnavailable => '無法使用相機。';

  @override
  String get attCameraLabel => '相機畫面';

  @override
  String get attCameraHint => '將相機對準投影上的 QR code，也可直接在下方輸入點名碼';

  @override
  String get attCameraOpening => '正在開啟相機。系統詢問時請允許使用相機，也可以直接在下方輸入點名碼。';

  @override
  String get attCameraClose => '關閉相機';

  @override
  String get attCameraDenied => '未取得相機權限。請輸入點名碼，或在系統或瀏覽器設定中允許使用相機後再掃描。';

  @override
  String get attCameraBusy => '相機正由其他 App 或分頁使用。請輸入點名碼，或關閉後再掃描。';

  @override
  String get attCameraUnavailable => '無法使用相機，請輸入點名碼。';

  @override
  String get attProjectorClosed => '點名已結束';

  @override
  String attRadius(int n) {
    return '範圍半徑 $n 公尺';
  }

  @override
  String get attCreateManual => '建立點名單';

  @override
  String get attOpenNow => '開始';

  @override
  String get locServiceDisabled => '裝置的定位服務已關閉，請開啟後再試。';

  @override
  String get locDenied => '使用 GPS 點名需要定位權限。請允許權限後再試。';

  @override
  String get locDeniedForever => '定位權限已被拒絕，請到設定中允許 UniCou 使用位置。';

  @override
  String get locUnavailable => '暫時無法取得位置。請移至訊號較佳的位置後再試。';

  @override
  String get locOpenSettings => '開啟設定';

  @override
  String get locOpenBrowserSettings => '請在瀏覽器網址列的網站設定中允許位置存取。';

  @override
  String get attSummary => '出缺席統計';

  @override
  String get attNoSheets => '尚無出缺席紀錄';

  @override
  String attRecordCount(int n) {
    return '$n 筆';
  }

  @override
  String get attClose => '結束點名';

  @override
  String get attCloseConfirm => '結束後，學生將無法再簽到。確定要結束點名嗎？';

  @override
  String get attClosesIn => '剩餘';

  @override
  String attOnTimeUntil(String time) {
    return '準時截止 $time';
  }

  @override
  String get attShowCode => '投影點名碼';

  @override
  String get liveDegraded => '即時連線中斷';

  @override
  String get attNoneOpen => '目前沒有進行中的點名';

  @override
  String get attCode => '點名碼';

  @override
  String get attGpsNotice => '簽到時會讀取一次你的位置。';

  @override
  String get offlineNotice => '目前處於離線狀態。簽到紀錄將先儲存於此裝置，連線恢復後自動送出，並以伺服器接收時間判定。';

  @override
  String get attLocating => '取得位置中…';

  @override
  String get attCheckIn => '簽到';

  @override
  String get attLiveTag => '點名中';

  @override
  String get attTimeLeft => '距離點名結束';

  @override
  String get attOnTimeLeft => '準時簽到剩餘時間';

  @override
  String get attLateTimeLeft => '遲到簽到剩餘時間';

  @override
  String attCodeEnterHint(int n) {
    return '輸入教師投影的 $n 位數字';
  }

  @override
  String get attStampChar => '到';

  @override
  String attCheckedInAt(String time) {
    return '簽到時間 $time';
  }

  @override
  String get attSubmittedTeacherWillCheck => '已送出，教師將確認你的位置';

  @override
  String get attDelete => '刪除點名單';

  @override
  String get attDeleteConfirm => '刪除後，此點名單與紀錄將不再列入統計。確定要刪除嗎？';

  @override
  String get attRecords => '出缺席紀錄';

  @override
  String get exportCsv => '匯出 CSV';

  @override
  String get exportSaved => '已匯出';

  @override
  String get statsTabSummary => '成績總表';

  @override
  String get statsTabStudents => '學生作答';

  @override
  String get statsTabFolders => '章節作答';

  @override
  String get statsSeat => '座號';

  @override
  String get statsStudent => '學生';

  @override
  String get statsItems => '題數';

  @override
  String get statsAnswered => '作答數';

  @override
  String get statsAnswerRate => '作答率';

  @override
  String get statsCorrect => '答對數';

  @override
  String get statsCorrectRate => '答對率';

  @override
  String get statsAttendanceRate => '出席率';

  @override
  String get statsFolder => '章節';

  @override
  String get statsActivities => '題目數';

  @override
  String get statsUnfiled => '未分類';

  @override
  String get statsAllFolders => '全部章節';

  @override
  String get statsClosedOnly => '只計入已結束的題目與點名；進行中的題目與點名結束後計入';

  @override
  String statsRoster(int n) {
    return '全班 $n 人';
  }

  @override
  String get statsEmpty => '尚無已結束的題目或點名';

  @override
  String get statsFolderEmpty => '這個章節尚無已結束的題目';

  @override
  String get statsComputing => '課程資料量較大，統計計算中';

  @override
  String statsComputingRetry(int n) {
    return '$n 秒後自動重新整理';
  }

  @override
  String get statsRefreshNow => '立即重新整理';

  @override
  String get exportTitle => '匯出與下載紀錄';

  @override
  String get exportKind => '匯出類型';

  @override
  String get exportFormat => '檔案格式';

  @override
  String get exportKindGradeSummary => '成績總表';

  @override
  String get exportKindAttendance => '出缺席';

  @override
  String get exportKindActivityResult => '作答結果';

  @override
  String get exportFormatCsv => 'CSV';

  @override
  String get exportFormatXlsx => 'Excel（xlsx）';

  @override
  String get exportCreate => '建立匯出';

  @override
  String get exportCreating => '建立中';

  @override
  String get exportCreated => '已建立匯出。完成後將自動下載。';

  @override
  String get exportHistory => '下載紀錄';

  @override
  String exportRetention(int days) {
    return '匯出檔保留 $days 天，過期請重新匯出';
  }

  @override
  String get exportEmpty => '尚無匯出紀錄';

  @override
  String get exportStatusQueued => '排隊中';

  @override
  String get exportStatusRunning => '產生中';

  @override
  String get exportStatusDone => '已完成';

  @override
  String get exportStatusFailed => '失敗';

  @override
  String get exportStatusExpired => '已過期';

  @override
  String exportRows(int n) {
    return '$n 列';
  }

  @override
  String exportExpiresAt(String time) {
    return '保留至 $time';
  }

  @override
  String exportFailedReason(String reason) {
    return '失敗原因：$reason';
  }

  @override
  String get exportDownload => '下載';

  @override
  String get exportDownloaded => '已下載';

  @override
  String get exportReadyDownloaded => '匯出已完成，檔案已下載。';

  @override
  String get exportDownloadFailed => '匯出已完成，但檔案下載失敗。請重試。';

  @override
  String toastErrorCode(String code) {
    return '錯誤碼：$code';
  }

  @override
  String get attSummaryEmpty => '尚無已結束的點名';

  @override
  String attClosedSessions(int n) {
    return '共 $n 次點名（只計已結束的點名單）';
  }

  @override
  String attCodeRefreshIn(int n) {
    return '$n 秒後更新';
  }

  @override
  String get actTypeSingle => '單選題';

  @override
  String get actTypeMulti => '多選題';

  @override
  String get actTypeText => '問答題';

  @override
  String get actStatusDraft => '草稿';

  @override
  String get actStatusReady => '可開放作答';

  @override
  String get actStatusOpen => '作答中';

  @override
  String get actStatusSettling => '結算中…';

  @override
  String get actStatusSettleFailed => '結算失敗';

  @override
  String get actStatusClosed => '已結束';

  @override
  String get actNoLimit => '不限時';

  @override
  String get actUnitSeconds => '秒';

  @override
  String get actUnitMinutes => '分鐘';

  @override
  String get actUnitHours => '小時';

  @override
  String get actDurationInvalid => '請輸入 1 以上的整數';

  @override
  String get actDurationTooLong => '最長 3 小時';

  @override
  String get actDurationMore => '增加';

  @override
  String get actDurationLess => '減少';

  @override
  String get actNew => '新增題目';

  @override
  String get actEdit => '編輯題目';

  @override
  String get actAllFolders => '全部章節';

  @override
  String get actEmpty => '尚無題目';

  @override
  String get actStudentEmpty => '目前沒有可查看的題目';

  @override
  String get actPickOne => '選擇左側題目，或新增一題';

  @override
  String get actAnonymousShort => '匿名';

  @override
  String actResponseCount(int n) {
    return '$n 人作答';
  }

  @override
  String get actPrompt => '題目';

  @override
  String get mathPreview => '公式預覽';

  @override
  String mathSyntaxHint(String examples) {
    return '支援公式與化學式：$examples';
  }

  @override
  String actOption(String letter) {
    return '選項 $letter';
  }

  @override
  String get actAddOption => '新增選項';

  @override
  String get actMarkCorrect => '設為正確答案';

  @override
  String get actOptionsSingleHint => '點選圓圈標記正確答案（可不設正確答案）';

  @override
  String get actOptionsMultiHint => '勾選所有正確答案（可不設正確答案）';

  @override
  String get actAnonymous => '匿名作答';

  @override
  String get actAnonymousHint => '教師與助教無法查看作答者；開放作答後無法改為記名';

  @override
  String get actAllowRevise => '開放修改答案';

  @override
  String get actDuration => '作答時間';

  @override
  String get examShortDurationTitle => '作答時間過短';

  @override
  String get examShortDurationMessage => '作答時間為 5 分鐘以內，時間結束時將自動結束作答。確定要儲存嗎？';

  @override
  String get actTitle => '標題';

  @override
  String get actTitleHint => '留空則以題目開頭作為標題';

  @override
  String get actTitleHintExam => '考卷必須設定標題。學生在開考前即可看到標題，請勿包含題目內容。';

  @override
  String get sebNeedTitle => '請先設定考卷標題。目前的標題取自題目內容，學生可在清單中看到。';

  @override
  String get actFolder => '章節';

  @override
  String get actFolderAuto => '依開放作答日期自動歸類';

  @override
  String get actSaveDraft => '儲存草稿';

  @override
  String get actLockedNotice => '此題目曾開放作答，僅能修改標題與章節。如需修改內容，請先複製題目。';

  @override
  String get actLockedNoticeTags => '此題目曾開放作答，題目內容已鎖定，仍可修改標題、章節與迷思概念標籤。如需修改內容，請先複製題目。';

  @override
  String get actConflictTitle => '題目已被修改';

  @override
  String get actConflictMessage => '此題目已在其他地方修改。重新載入將捨棄你的修改；覆蓋則以你的版本取代最新內容。';

  @override
  String get actConflictOverwrite => '以目前版本覆蓋';

  @override
  String get actPlay => '開放作答';

  @override
  String get actReplay => '再次開放';

  @override
  String get actStatusScheduled => '已排程';

  @override
  String get actSchedule => '排程開放作答';

  @override
  String get actScheduleEdit => '修改排程';

  @override
  String get actScheduleCancel => '取消排程';

  @override
  String get actScheduleTitle => '排程開放作答';

  @override
  String get actScheduleDuration => '開放時間（到時自動結束）';

  @override
  String actScheduledAt(String at) {
    return '將於 $at 自動開放作答';
  }

  @override
  String get actOpenConsole => '作答畫面';

  @override
  String get actDuplicate => '複製';

  @override
  String get actMore => '更多';

  @override
  String get helpLess => '收合';

  @override
  String get actDelete => '刪除題目';

  @override
  String get actDeleteConfirm => '刪除後，此題與作答紀錄將不再列入統計。確定要刪除嗎？';

  @override
  String get liveReadyToPlay => '已備妥的題目';

  @override
  String get liveDraftToPlay => '草稿題目';

  @override
  String get liveSaveAndPlay => '儲存並開放作答';

  @override
  String get liveNoReady => '尚無已備妥的題目，請先新增';

  @override
  String get liveNoReadyArchived => '尚無已備妥的題目';

  @override
  String get classQaHint => '學生匿名提問與按讚，可投影';

  @override
  String get classQaOpen => '開啟';

  @override
  String get classFeedbackHint => '持續收集理解程度與教學速度';

  @override
  String get classFeedbackOpen => '開啟';

  @override
  String get classPulseHint => '單次調查，限時 30 秒';

  @override
  String get classPulseStart => '開始';

  @override
  String get classRemoteHint => '以手機控制教室電腦的投影畫面';

  @override
  String get classRemoteOpen => '開啟';

  @override
  String get classSlidesHint => '投影 PDF 講義，可於任一頁出題';

  @override
  String get classSlidesOpen => '選擇講義';

  @override
  String classCheckedIn(int n, int total) {
    return '$n／$total';
  }

  @override
  String classCheckedInSemantics(int n, int total) {
    return '已簽到 $n 人，共 $total 人';
  }

  @override
  String get classSeeResults => '查看結果';

  @override
  String get classOtherTools => '其他課堂工具';

  @override
  String get classToolsHear => '學生意見';

  @override
  String get classToolsScreen => '投影';

  @override
  String get toolOn => '開啟中';

  @override
  String feedbackLostCount(int n) {
    return '不理解 $n 人';
  }

  @override
  String feedbackTrendOf(String choice) {
    return '$choice的比例變化';
  }

  @override
  String feedbackTrendChange(int from, int to) {
    return '$from% → $to%';
  }

  @override
  String get feedbackTrendNow => '現在';

  @override
  String get qaTurnOn => '開啟提問牆';

  @override
  String get attRecordsLink => '點名紀錄';

  @override
  String get attViewCurrent => '進行中';

  @override
  String get attViewHistory => '過去紀錄';

  @override
  String get classReadyAll => '查看全部';

  @override
  String get liveStop => '停止作答';

  @override
  String liveExtend(int n) {
    return '延長 $n 秒';
  }

  @override
  String get liveReveal => '公布正確答案';

  @override
  String get liveQuickKeyTitle => '設定正確答案';

  @override
  String get liveQuickKeyHintMulti => '可複選';

  @override
  String get liveQuickKeySkip => '稍後設定';

  @override
  String get liveQuickStart => '開始作答';

  @override
  String get liveRevealConfirm => '公布';

  @override
  String get liveChangeKey => '修改正確答案';

  @override
  String get liveShowNames => '投影顯示姓名';

  @override
  String get liveShowNamesConfirmTitle => '確定要在投影畫面顯示姓名嗎？';

  @override
  String get liveShowNamesConfirmMessage => '投影畫面將顯示作答學生的姓名，全班均可查看。確定要開啟嗎？';

  @override
  String get liveProjector => '投影模式';

  @override
  String liveAnsweredCount(int n) {
    return '已作答 $n 人';
  }

  @override
  String liveAnsweredOf(int n, int total) {
    return '已作答 $n / $total';
  }

  @override
  String liveTextAnswers(int n) {
    return '共 $n 則回答';
  }

  @override
  String liveCorrectRate(int n, int pct) {
    return '答對 $n 人（$pct%）';
  }

  @override
  String liveResponses(int n) {
    return '作答名單（$n）';
  }

  @override
  String get liveNoResponses => '尚無人作答';

  @override
  String get liveAnonymousRespondent => '匿名';

  @override
  String liveVotes(int n, int pct) {
    return '$n 票 · $pct%';
  }

  @override
  String get liveCorrectAnswer => '正確答案';

  @override
  String get liveYourChoice => '你的選擇';

  @override
  String get liveCheckInPrompt => '點名進行中，尚未簽到';

  @override
  String get liveGoCheckIn => '前往簽到';

  @override
  String get liveNoneOpen => '目前沒有作答中的題目';

  @override
  String get liveEnded => '作答已結束';

  @override
  String get liveEndedUnanswered => '作答已結束，未送出答案';

  @override
  String get liveAnonymousNotice => '匿名作答：教師無法查看你的姓名';

  @override
  String get liveTextHint => '輸入回答';

  @override
  String get liveCorrect => '答對';

  @override
  String get liveWrong => '答錯';

  @override
  String get liveAnswered => '已作答';

  @override
  String liveAnsweredAt(String time) {
    return '已作答 $time';
  }

  @override
  String get liveOfflineNotice => '目前處於離線狀態。答案將先儲存於此裝置，連線恢復後自動送出。';

  @override
  String get liveSubmit => '送出';

  @override
  String get liveSubmitRevision => '送出修改';

  @override
  String get liveRevise => '修改答案';

  @override
  String get liveDone => '完成';

  @override
  String get tabAssignments => '作業';

  @override
  String get uploadPickFile => '選擇檔案';

  @override
  String get uploadPickPhoto => '從相簿選擇';

  @override
  String get uploadTakePhoto => '拍照';

  @override
  String get uploadPreparing => '準備上傳…';

  @override
  String uploadProgress(int pct) {
    return '上傳中 $pct%';
  }

  @override
  String get uploadDone => '上傳完成';

  @override
  String get uploadCancelled => '已取消上傳';

  @override
  String get uploadCancel => '取消上傳';

  @override
  String get uploadRemove => '移除';

  @override
  String get uploadEmpty => '檔案沒有內容';

  @override
  String uploadTooLarge(String max) {
    return '檔案過大，單檔上限 $max';
  }

  @override
  String uploadMaxSize(String max) {
    return '單檔上限 $max';
  }

  @override
  String get uploadDownload => '下載';

  @override
  String get uploadPasteImage => '貼上剪貼簿的圖片';

  @override
  String get uploadPasteNone => '剪貼簿中沒有圖片';

  @override
  String get showInFinder => '在 Finder 中顯示';

  @override
  String get showInExplorer => '在檔案總管中顯示';

  @override
  String get dropHint => '也可將檔案拖曳至此視窗';

  @override
  String dropWrongType(String types) {
    return '此處僅支援以下檔案：$types';
  }

  @override
  String uploadSaved(String name) {
    return '已下載 $name';
  }

  @override
  String get hwNew => '新增作業';

  @override
  String get hwEdit => '編輯作業';

  @override
  String get hwEmpty => '尚無作業。請點選「新增作業」以建立作業。';

  @override
  String get hwStudentEmpty => '目前沒有作業';

  @override
  String get hwMissing => '找不到這份作業，可能已被刪除';

  @override
  String get hwTitle => '作業名稱';

  @override
  String get hwBody => '說明';

  @override
  String get hwHasDue => '設定截止時間';

  @override
  String get hwDue => '截止時間';

  @override
  String hwFilesExpireOn(String date) {
    return '繳交的檔案保存至 $date，到期後會刪除檔案（成績與評語保留）';
  }

  @override
  String get hwFilesExpired => '繳交的檔案已超過保存期限而刪除（成績與評語保留）';

  @override
  String get hwMoreOptions => '更多選項';

  @override
  String actImagesExpireOn(String date) {
    return '學生拍照作答的圖片保存至 $date，到期後會刪除圖片（文字與成績保留）';
  }

  @override
  String get actImagesExpired => '學生拍照作答的圖片已超過保存期限而刪除（文字與成績保留）';

  @override
  String get actKeepImages => '圖片延長保存一年';

  @override
  String get mediaExpired => '圖片已超過保存期限而刪除';

  @override
  String get err_live_errImagesExpired => '拍照作答的圖片已超過保存期限而刪除，無法再延長';

  @override
  String get err_live_errImagesKeepMax => '拍照作答的圖片已延長到最長保存期限（結束後兩年），無法再延長';

  @override
  String get hwKeepFiles => '延長保存一年';

  @override
  String get err_hw_errFilesExpired => '繳交的檔案已超過保存期限而刪除，無法再延長';

  @override
  String get err_hw_errKeepMax => '繳交的檔案已延長到最長保存期限（截止後兩年），無法再延長';

  @override
  String hwDueAt(String time) {
    return '截止 $time';
  }

  @override
  String get hwNoDue => '無期限';

  @override
  String get hwDueInPast => '截止時間已過，學生將無法繳交';

  @override
  String get hwAttachments => '附件';

  @override
  String get hwAddAttachment => '加入附件';

  @override
  String hwAttachmentsHint(int n) {
    return '最多 $n 個，任何格式';
  }

  @override
  String get hwSaveDraft => '儲存草稿';

  @override
  String get hwPublish => '發布';

  @override
  String get hwClose => '關閉繳交';

  @override
  String get hwCloseConfirm => '關閉後，學生將無法繳交。確定要關閉嗎？';

  @override
  String get hwDeleteConfirm => '刪除後，學生將無法查看此作業。確定要刪除嗎？';

  @override
  String get hwStatusDraft => '草稿';

  @override
  String get hwStatusPublished => '繳交中';

  @override
  String get hwStatusClosed => '已截止';

  @override
  String get hwSubmissions => '繳交狀況';

  @override
  String hwSubmittedCount(int n, int total) {
    return '已繳 $n / $total 人';
  }

  @override
  String get hwNoStudents => '課程尚無學生';

  @override
  String get hwNotSubmitted => '未繳交';

  @override
  String get hwSubmitted => '已繳交';

  @override
  String get hwMissed => '逾期未繳';

  @override
  String hwSubmittedAt(String time, int version) {
    return '$time 繳交（第 $version 版）';
  }

  @override
  String hwVersion(int version) {
    return '第 $version 版';
  }

  @override
  String get hwMySubmission => '我的繳交';

  @override
  String get hwReuploadHint => '重新繳交後，將以本次的全部檔案與連結取代前一次繳交的內容。';

  @override
  String get hwPastDue => '已超過繳交期限，無法再上傳';

  @override
  String get hwSubmitDone => '已繳交作業';

  @override
  String hwFilesNotAdded(int count) {
    return '尚有 $count 個檔案未加入，請確認後再新增';
  }

  @override
  String get hwAdd => '新增';

  @override
  String get zoneTaipei => '台北';

  @override
  String get zoneHongKong => '香港';

  @override
  String get zoneShanghai => '上海';

  @override
  String get zoneTokyo => '東京';

  @override
  String get zoneSeoul => '首爾';

  @override
  String get zoneNewYork => '紐約';

  @override
  String get zoneSydney => '雪梨';

  @override
  String get zoneLondon => '倫敦';

  @override
  String zoneWithCourse(String time, String course) {
    return '$time · 課程時間 $course';
  }

  @override
  String zoneTimeIn(String time, String city) {
    return '$time（$city）';
  }

  @override
  String zoneCourseTime(Object time) {
    return '課程時間 $time';
  }

  @override
  String zoneNote(Object city) {
    return '以你的時間顯示，課程時間以$city為準';
  }

  @override
  String get hwAddFile => '檔案';

  @override
  String get hwAddLinkItem => '連結';

  @override
  String get hwAddLink => '新增連結';

  @override
  String get hwLinkLabel => '連結網址';

  @override
  String get hwLinkHelp => '例如雲端硬碟文件、影片或網站。請先確認教師有權限開啟。';

  @override
  String get hwLinkAdd => '加入';

  @override
  String get hwLinkOpen => '開啟連結';

  @override
  String get hwLinkOpenFailed => '無法開啟連結';

  @override
  String hwLinkCount(int count) {
    return '$count 個連結';
  }

  @override
  String get hwOpenSubmission => '開啟繳交內容';

  @override
  String get v_hw_validation_link => '請輸入以 https:// 開頭的完整網址';

  @override
  String get v_hw_validation_submissionCount => '請附上 1 到 10 個檔案或連結';

  @override
  String get hwSubmit => '繳交作業';

  @override
  String get hwResubmit => '重新繳交';

  @override
  String get hwRemoveFile => '移除';

  @override
  String get hwStagedTag => '尚未繳交';

  @override
  String get hwStagedHint => '以上內容尚未繳交。點選下方按鈕後才完成繳交。';

  @override
  String hwFilesLimit(int max) {
    return '檔案與連結合計最多 $max 個。全部加入後，點選「繳交」一次送出。';
  }

  @override
  String hwFileCount(int count) {
    return '$count 個檔案';
  }

  @override
  String get hwScored => '批改';

  @override
  String get hwScoredHint => '設定滿分後可逐份評分；未設定時，平時成績僅計算是否繳交';

  @override
  String get hwMaxScore => '滿分';

  @override
  String hwScoreOf(String score, String max) {
    return '$score / $max 分';
  }

  @override
  String hwFullMarksOf(String max) {
    return '滿分 $max 分';
  }

  @override
  String get hwNotGraded => '未批改';

  @override
  String hwGradedCount(int n, int total) {
    return '已批改 $n / $total 份';
  }

  @override
  String get hwGrade => '批改';

  @override
  String hwGradeTitle(String name) {
    return '批改：$name';
  }

  @override
  String get hwScore => '分數';

  @override
  String get hwFeedback => '評語';

  @override
  String get hwFeedbackHint => '給學生的評語（選填）';

  @override
  String get hwGiveFullMarks => '設定為滿分';

  @override
  String get hwGradeSaved => '已儲存批改結果';

  @override
  String get hwRelease => '公布成績';

  @override
  String get hwUnrelease => '取消公布';

  @override
  String get hwReleaseConfirm => '公布後，學生可查看自己的分數與評語，成績將計入平時成績。確定要公布嗎？';

  @override
  String hwReleaseUngraded(int n) {
    return '仍有 $n 份已繳交但未批改，公布後在平時成績以 0 分計算。';
  }

  @override
  String get hwUnreleaseConfirm => '取消公布後，學生將無法查看分數與評語，此作業也暫不計入平時成績。確定要取消公布嗎？';

  @override
  String get hwReleaseGradeHidden => '學生目前無法查看平時成績總分。如需開放，請至「學生與成績」的「平時成績」，開啟「學生可查看」。';

  @override
  String get hwReleased => '成績已公布';

  @override
  String get hwNotReleased => '成績尚未公布，學生無法查看';

  @override
  String get hwResubmitted => '學生於批改後重新繳交，待重新批改';

  @override
  String get hwGradeHandedInAgain => '學生已重新繳交，本次批改未儲存。請確認檔案後重新儲存。';

  @override
  String get hwUnscoreTitle => '關閉批改？';

  @override
  String get hwUnscoreMessage => '這份作業已有分數。關閉批改後，分數會被隱藏、不再計入平時成績；之後重新開啟批改，原本的分數會恢復。';

  @override
  String get hwUnscoreConfirm => '關閉批改';

  @override
  String get hwMyGrade => '成績';

  @override
  String get hwGradePending => '教師公布成績後，此處將顯示分數與評語。';

  @override
  String get hwGradeForPrevious => '此成績對應前一版繳交，教師尚未依新版本重新批改';

  @override
  String get hwFfTitle => '回饋先行';

  @override
  String get hwFfOnLabel => '回饋先行進行中';

  @override
  String get hwFfIntro => '開啟後，學生須先閱讀評語，選擇一項後續修改重點（或上傳修訂版），才能查看分數。期限屆滿後，所有學生的分數將自動顯示；教師亦可隨時直接公布成績。平時成績仍於公布後才計入。';

  @override
  String get hwFfOff => '這份作業尚未開啟回饋先行';

  @override
  String hwFfUngraded(int n) {
    return '仍有 $n 份已繳交的作業沒有分數或文字評語，全部批改完成後才能開啟';
  }

  @override
  String get hwFfEnable => '開啟回饋先行';

  @override
  String get hwFfEdit => '調整期限';

  @override
  String get hwFfDays => '回應期限';

  @override
  String hwFfDaysN(int n) {
    return '$n 天';
  }

  @override
  String get hwFfAllowRevision => '允許上傳一次修訂版';

  @override
  String get hwFfAllowRevisionHint => '原繳交內容會保留，修訂版另行儲存';

  @override
  String hwFfUntil(String date) {
    return '回應期限：$date';
  }

  @override
  String get hwFfRevisionOn => '接受修訂版';

  @override
  String get hwFfRevisionOff => '不接受修訂版';

  @override
  String hwFfCounts(int students, int notOpened, int opened, int responded, int toReview) {
    return '共 $students 人：未查看 $notOpened、已查看未回應 $opened、已回應 $responded（待確認 $toReview）';
  }

  @override
  String get hwFfRemind => '提醒未回應的學生';

  @override
  String hwFfReminded(int n) {
    return '已提醒 $n 位學生';
  }

  @override
  String get hwFfRemindNone => '所有人皆已回應，無須提醒';

  @override
  String get hwFfTurnOff => '關閉回饋先行';

  @override
  String get hwFfTurnOffConfirm => '關閉後將恢復一般的成績公布方式：尚未回應的學生無法查看分數，已回應的學生仍可查看，回應也會保留。確定要關閉嗎？';

  @override
  String get hwFfStateNotOpened => '尚未查看評語';

  @override
  String get hwFfStateOpened => '已查看評語，尚未回應';

  @override
  String get hwFfStateResponded => '已回應';

  @override
  String hwFfPoint(String text) {
    return '修改重點：$text';
  }

  @override
  String get hwFfRevision => '修訂版';

  @override
  String get hwFfAccept => '採納';

  @override
  String get hwFfReject => '不採納';

  @override
  String get hwFfAccepted => '已採納';

  @override
  String get hwFfRejected => '未採納';

  @override
  String hwFfLocked(String date) {
    return '教師已開啟回饋先行：請先閱讀評語並說明後續修改方式，即可查看分數。$date 之後，分數將自動顯示。';
  }

  @override
  String get hwFfOpen => '查看評語';

  @override
  String get hwFfPick => '請選擇一項後續修改重點。';

  @override
  String get hwFfNote => '修改方式說明（20 至 200 字）';

  @override
  String get hwFfNoteOptional => '修改方式說明（20 至 200 字；上傳修訂版時可免填）';

  @override
  String get hwFfRevise => '上傳修訂版';

  @override
  String get hwFfReviseHint => '僅能上傳一次，原繳交內容會保留';

  @override
  String get hwFfSubmit => '送出回應';

  @override
  String hwFfOnce(String date) {
    return '僅能回應一次，期限為 $date';
  }

  @override
  String hwFeedbackLine(String text) {
    return '評語：$text';
  }

  @override
  String gradeHwColumn(String title, String marks) {
    return '$title（$marks）';
  }

  @override
  String gradeHwUnreleased(String marks) {
    return '$marks，未公布';
  }

  @override
  String get err_tas_errIsOwner => '主授教師無法同時擔任助教';

  @override
  String get err_tas_errNotEligible => '此帳號無法擔任助教（限助教或教師帳號）';

  @override
  String get err_courses_errHistoryDisabled => '教師已關閉本課程的歷史紀錄';

  @override
  String get err_group_errNameTaken => '已有同名的組別';

  @override
  String get err_group_errTooMany => '組別數量已達上限';

  @override
  String get v_attendance_validation_dateFormat => '日期格式不正確';

  @override
  String get v_attendance_validation_dateRange => '結束日期不可早於開始日期';

  @override
  String get v_attendance_validation_scheduleEmpty => '這段期間沒有任何符合的點名時間';

  @override
  String get v_attendance_validation_scheduleTooMany => '排程的點名次數過多，請縮短期間';

  @override
  String get v_attendance_validation_timeFormat => '時間格式不正確（HH:mm）';

  @override
  String get v_attendance_validation_timezone => '時區不正確';

  @override
  String get v_attendance_validation_weekdays => '請至少選擇一個星期';

  @override
  String get v_auth_validation_invalidLocale => '不支援的語言';

  @override
  String get v_common_validation_duplicateIds => '清單中有重複的項目';

  @override
  String get v_courses_validation_copyActivityNotFound => '有題目已不存在，請重新選擇';

  @override
  String get v_courses_validation_copyDuplicateIds => '重複選擇了相同的題目';

  @override
  String get v_courses_validation_copyNothingSelected => '請至少選擇一題';

  @override
  String get v_courses_validation_copyTooMany => '一次複製的題目過多';

  @override
  String get v_group_validation_countRange => '組數超出允許範圍';

  @override
  String get v_group_validation_countTooLarge => '組數不可多於學生人數';

  @override
  String get v_group_validation_nameRequired => '請輸入組名';

  @override
  String get v_group_validation_nameTooLong => '組名最多 30 個字';

  @override
  String get v_group_validation_notStudent => '僅能將學生分組';

  @override
  String get v_group_validation_tooMany => '組別數量超過上限';

  @override
  String get v_group_validation_tooManyMembers => '人數超過上限';

  @override
  String get v_roster_validation_groupNameTooLong => '組名最多 30 個字';

  @override
  String get v_roster_validation_notMember => '此使用者不是本課程的學生';

  @override
  String get v_roster_validation_pasteEmpty => '請貼上名單內容';

  @override
  String get v_roster_validation_reorderMismatch => '名單已變動，請重新整理後再排序';

  @override
  String get v_schools_validation_nameRequired => '請輸入學校名稱';

  @override
  String get v_schools_validation_nameTooLong => '學校名稱最多 60 個字';

  @override
  String get v_schools_validation_unknown => '找不到這間學校';

  @override
  String get v_schools_validation_termDates => '請輸入正確的起訖日，結束日不可早於開始日。';

  @override
  String get v_schools_validation_termName => '請輸入 40 字以內的學期名稱。';

  @override
  String get err_live_errKindMismatch => '這個操作不適用於此題型';

  @override
  String get err_live_errNotClosed => '請先結束作答再重設';

  @override
  String get err_live_errNotSchedulable => '題目目前的狀態無法排程或取消排程';

  @override
  String get err_public_errCodeInvalid => '代碼無效或題目未開放公開作答';

  @override
  String get err_public_errGuestInvalid => '訪客身分已失效，請重新輸入代碼';

  @override
  String get err_public_errNotAllowed => '這個題目無法開放公開作答';

  @override
  String get v_activities_validation_duplicateLabel => '正確答案重複';

  @override
  String get v_activities_validation_itemsRequired => '題組至少要有一題';

  @override
  String get v_activities_validation_kind => '題目類型不正確';

  @override
  String get v_activities_validation_quickLabel => '快問快答的選項不正確';

  @override
  String get v_activities_validation_tooManyItems => '題組的題數超過上限';

  @override
  String get v_live_validation_answersRequired => '請至少作答一題';

  @override
  String get v_live_validation_duplicateItem => '同一題作答了兩次';

  @override
  String get err_announce_errFileInvalid => '附件無效或不屬於這門課，請重新上傳';

  @override
  String get err_draw_errAnonymous => '匿名題目無法抽選已作答的學生';

  @override
  String get err_draw_errEmptyPool => '沒有可抽籤的學生';

  @override
  String get v_announce_validation_bodyTooLong => '公告內容最多 10000 個字';

  @override
  String get v_announce_validation_titleRequired => '請輸入公告標題';

  @override
  String get v_announce_validation_titleTooLong => '公告標題最多 100 個字';

  @override
  String get v_announce_validation_tooManyAttachments => '附件最多 5 個';

  @override
  String get v_draw_validation_activityNotAllowed => '只有「已作答者」範圍需要指定題目';

  @override
  String get v_draw_validation_activityRequired => '請選擇抽籤範圍所屬的題目';

  @override
  String get v_draw_validation_countRange => '抽取人數需為 1 到 10 人';

  @override
  String get v_draw_validation_scope => '抽籤範圍不正確';

  @override
  String get v_push_validation_appVersionInvalid => 'App 版本格式不正確';

  @override
  String get v_push_validation_platformInvalid => '裝置平台不正確';

  @override
  String get v_push_validation_tokenInvalid => '推播憑證無效';

  @override
  String get profileTitle => '個人資料';

  @override
  String get fieldDefaultStudentNo => '預設學號';

  @override
  String get defaultStudentNoHint => '加入課程時預先帶入；可留空';

  @override
  String get profileSave => '儲存個人資料';

  @override
  String get profileSaved => '已儲存個人資料';

  @override
  String get notifyTitle => '推播通知';

  @override
  String get notifyAnnouncement => '課程公告';

  @override
  String get notifyActivityOpen => '題目開放作答';

  @override
  String get tasManage => '管理教師與助教';

  @override
  String get staffTitle => '教師與助教';

  @override
  String get staffIntro => '教師可以管理課程的所有內容；只有主授教師能刪除課程或移除其他教師。助教可以協助點名、出題與管理名單。';

  @override
  String get staffAdd => '新增教師或助教';

  @override
  String get staffRemove => '移除';

  @override
  String get staffLevelPrimary => '主授教師';

  @override
  String get staffLevelTeacher => '教師';

  @override
  String get staffLevelTa => '助教';

  @override
  String get staffTeacherHint => '輸入既有教師帳號的 Email。已是本課程助教的人會升為教師。';

  @override
  String get staffTaHint => '沒有帳號的 Email 會建立助教邀請，對方以相同 Email 的 Google 或 Apple 帳號登入後即可加入。';

  @override
  String get teacherAdded => '已加入教師';

  @override
  String get teacherAlreadyMember => '此使用者已是本課程的教師';

  @override
  String get teacherRemove => '移除教師';

  @override
  String teacherRemoveConfirm(String name) {
    return '移除後，該教師將無法管理本課程。確定要移除教師「$name」嗎？';
  }

  @override
  String get teacherRemoved => '已移除教師';

  @override
  String get teacherLeave => '離開課程';

  @override
  String get teacherLeaveConfirm => '離開後，你將無法管理本課程。如需恢復，須由主授教師重新加入。確定要離開嗎？';

  @override
  String get err_teachers_errNoAccount => '找不到這個 Email 的帳號，請對方先登入並改為教師帳號';

  @override
  String get err_teachers_errNotTeacher => '這個帳號不是教師帳號';

  @override
  String get err_teachers_errPrimary => '主授教師無法被移除';

  @override
  String get err_courses_errPrimaryOnly => '僅主授教師可執行此操作';

  @override
  String get taInvited => '已加入助教';

  @override
  String get taInvitedNewAccount => '已建立助教邀請，系統不會寄信，請自行通知。對方以相同 Email 的 Google 或 Apple 帳號登入後即可加入，邀請 90 天內有效，可在名單續期。';

  @override
  String get taAlreadyMember => '此使用者已是本課程的助教';

  @override
  String get taRemove => '移除助教';

  @override
  String taRemoveConfirm(String name) {
    return '移除後，該助教將無法管理本課程。確定要移除助教「$name」嗎？';
  }

  @override
  String get taRemoved => '已移除助教';

  @override
  String get attSchedules => '排程點名';

  @override
  String get attSchedulesEmpty => '尚無排程點名';

  @override
  String get attSchedulesHint => '依每週固定時間建立點名單。';

  @override
  String get attScheduleUpcoming => '尚未開放的點名單';

  @override
  String get attUpcomingMore => '顯示更多';

  @override
  String get attScheduleAutoOpen => '依排程自動開放';

  @override
  String get attScheduleNew => '新增排程';

  @override
  String get attScheduleCreate => '建立排程';

  @override
  String get attScheduleStartDate => '開始日期';

  @override
  String get attScheduleEndDate => '結束日期';

  @override
  String get attScheduleWeekdays => '每週';

  @override
  String get attScheduleTime => '開放時間';

  @override
  String attScheduleTimezoneNote(Object city) {
    return '日期與時間以課程所在地（$city）為準；已過去的時間不會建立點名單。';
  }

  @override
  String get attScheduleGpsHint => '將以你目前的位置作為每次點名的中心點，請於上課地點建立。';

  @override
  String attSchedulePreview(int n) {
    return '將建立 $n 張點名單';
  }

  @override
  String attScheduleTooMany(int max) {
    return '一次最多 $max 張，請縮短日期範圍或減少星期';
  }

  @override
  String get attScheduleNoDays => '日期範圍內無符合所選星期的日期。請調整日期範圍或星期。';

  @override
  String attScheduleRangeTooLong(int days) {
    return '請將日期範圍縮短至 $days 天以內';
  }

  @override
  String attScheduleCreated(int n) {
    return '已建立 $n 張排程點名單';
  }

  @override
  String attScheduleWindow(int onTime, int late) {
    return '準時 $onTime 分鐘、遲到 $late 分鐘';
  }

  @override
  String attScheduleCounts(int scheduled, int started, int cancelled) {
    return '待開放 $scheduled · 已開放 $started · 已取消 $cancelled';
  }

  @override
  String attScheduleNext(String time) {
    return '下次開放 $time';
  }

  @override
  String get attScheduleDelete => '刪除排程';

  @override
  String get attScheduleDeleteConfirm => '尚未開放的點名單將一併取消；已開放或已結束者不受影響。確定要刪除此排程嗎？';

  @override
  String attScheduleDeleted(int n) {
    return '已刪除排程，取消 $n 張未開放的點名單';
  }

  @override
  String attScheduledFor(String time) {
    return '預定 $time 開放';
  }

  @override
  String get attWeekday0 => '日';

  @override
  String get attWeekday1 => '一';

  @override
  String get attWeekday2 => '二';

  @override
  String get attWeekday3 => '三';

  @override
  String get attWeekday4 => '四';

  @override
  String get attWeekday5 => '五';

  @override
  String get attWeekday6 => '六';

  @override
  String get gpsMap => 'GPS 地圖核對';

  @override
  String gpsMapSummary(int radius, int n) {
    return '半徑 $radius 公尺 · $n 筆定位';
  }

  @override
  String get gpsMapHint => '地圖上方為北方，圓心為開放點名時教師的位置。點選圓點或下方清單以查看學生。';

  @override
  String get gpsMapNoPins => '尚無附定位的出缺席紀錄';

  @override
  String get gpsMapPurged => '定位資料已超過保留期限，已清除';

  @override
  String get gpsMapNoCenter => '這張點名單沒有中心點，無法顯示地圖';

  @override
  String get gpsMapInside => '範圍內';

  @override
  String gpsMapDistance(int n) {
    return '距中心 $n 公尺';
  }

  @override
  String gpsMapAccuracy(int n) {
    return '精度 ±$n 公尺';
  }

  @override
  String get gpsMapMarkAbsent => '改為未到';

  @override
  String get myAttendance => '我的出缺席';

  @override
  String get myAttendanceEmpty => '尚無已結束的點名';

  @override
  String myAttendanceRate(String rate) {
    return '出席率 $rate';
  }

  @override
  String get myNotOnRoster => '當時不在名單上';

  @override
  String get myHistoryDisabled => '教師已關閉這門課的個人紀錄查詢';

  @override
  String get myStats => '我的統計';

  @override
  String get myStatsEmpty => '尚無已結束的點名或題目';

  @override
  String myStatsAnsweredOf(int answered, int total) {
    return '已作答 $answered / $total 題';
  }

  @override
  String myStatsCorrectOf(int n) {
    return '答對 $n 題（有正確答案的題目）';
  }

  @override
  String myStatsAttendedOf(int n, int attended) {
    return '$n 次點名中出席 $attended 次';
  }

  @override
  String get myStatsByFolder => '各章節';

  @override
  String get courseStudentAccess => '學生權限';

  @override
  String get courseVisibleToStudents => '課程對學生顯示';

  @override
  String get courseVisibleToStudentsHint => '關閉後，學生的課程列表將不顯示本課程，也無法進入';

  @override
  String get courseHistoryEnabled => '學生可查看歷史紀錄';

  @override
  String get courseHistoryEnabledHint => '讓學生回顧自己過去的作答與出缺席';

  @override
  String get courseDelete => '刪除課程';

  @override
  String get courseDeleteHint => '刪除後，學生與助教將無法進入課程，進行中的點名與題目也會結束。';

  @override
  String get courseDeleteOwnerOnly => '僅主授教師可刪除課程';

  @override
  String courseDeleteConfirmTitle(String title) {
    return '確定要刪除「$title」嗎？';
  }

  @override
  String get courseDeleteTypeName => '請輸入課程名稱以確認';

  @override
  String get courseDeleted => '已刪除課程';

  @override
  String get copyActivities => '從其他課程複製題目';

  @override
  String get copyActivitiesHint => '複製的題目會成為草稿，作答紀錄不會一起複製';

  @override
  String get copySourceCourse => '來源課程';

  @override
  String get copyNoActivities => '這門課沒有題目';

  @override
  String get copyTargetFolder => '放入章節';

  @override
  String get copyNoFolder => '不分章節';

  @override
  String copySelected(int n, int max) {
    return '已選 $n 題（最多 $max 題）';
  }

  @override
  String copyAction(int n) {
    return '複製 $n 題';
  }

  @override
  String copyDone(int n) {
    return '已複製 $n 題';
  }

  @override
  String get rosterReorder => '調整座號';

  @override
  String get rosterReorderDone => '完成';

  @override
  String get rosterReorderHint => '拖曳或使用箭頭調整順序，座號會自動重新編排';

  @override
  String get seatMoveUp => '上移';

  @override
  String get seatMoveDown => '下移';

  @override
  String get rosterGroups => '分組';

  @override
  String get importModeFile => '檔案';

  @override
  String get importModePaste => '貼上名單';

  @override
  String get importPasteIntro => '從試算表複製「學號或 Email、姓名、組別（選填）」欄位後貼上，每列一位學生。';

  @override
  String get importPasteLabel => '名單內容';

  @override
  String get importPastePreview => '預覽';

  @override
  String get importGroupNote => '可新增 group（或組別）欄，匯入時一併分組。';

  @override
  String get importGroupsTitle => '組別';

  @override
  String importGroupChip(String name, int n) {
    return '$name（$n 人）';
  }

  @override
  String get importGroupNew => '新組別';

  @override
  String importGrouped(int n) {
    return '已將 $n 位學生分組';
  }

  @override
  String get groupsTitle => '分組';

  @override
  String get groupsEmpty => '尚無分組';

  @override
  String get groupAdd => '新增組別';

  @override
  String get groupName => '組別名稱';

  @override
  String get groupNameHint => '留空將自動命名';

  @override
  String get groupDelete => '刪除組別';

  @override
  String groupDeleteConfirm(String name) {
    return '刪除後，組員將改為未分組。確定要刪除「$name」嗎？';
  }

  @override
  String get groupEditMembers => '編輯組員';

  @override
  String groupMemberCount(int n) {
    return '$n 人';
  }

  @override
  String get groupUngrouped => '未分組';

  @override
  String groupInOther(String name) {
    return '目前在「$name」';
  }

  @override
  String get groupNoMembers => '尚無組員';

  @override
  String get groupAuto => '自動分組';

  @override
  String get groupAutoCount => '組數';

  @override
  String groupAutoHint(int n) {
    return '隨機平均分配 $n 位學生，會取代現有的所有分組。';
  }

  @override
  String groupAutoCountInvalid(int max) {
    return '請輸入 1～$max';
  }

  @override
  String get groupAutoAction => '開始分組';

  @override
  String get groupDisband => '解散全部';

  @override
  String get groupDisbandConfirm => '解散後，學生將改為未分組。確定要解散所有組別嗎？';

  @override
  String get myGroup => '我的組別';

  @override
  String get myGroupNone => '尚未加入任何組別';

  @override
  String get courseNoMeetings => '尚未設定上課時間';

  @override
  String get courseHiddenFromStudents => '對學生隱藏';

  @override
  String get tabAnnouncements => '公告';

  @override
  String get annTitle => '公告';

  @override
  String get annNew => '新增公告';

  @override
  String get annEdit => '編輯公告';

  @override
  String get annDelete => '刪除公告';

  @override
  String get annDeleteConfirm => '刪除後，學生將無法查看此公告，附件亦將一併移除。確定要刪除此公告嗎？';

  @override
  String get annDeleted => '已刪除公告';

  @override
  String annEditedAt(Object time) {
    return '已編輯 $time';
  }

  @override
  String get annAttachments => '附件';

  @override
  String annAttachmentCount(int n) {
    return '$n 個附件';
  }

  @override
  String get annUnread => '未讀';

  @override
  String annMarkAllRead(Object n) {
    return '全部標為已讀（$n）';
  }

  @override
  String get annEmpty => '尚無公告';

  @override
  String liveNewAnnouncements(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '有 $count 則新公告，點此顯示');
    return '$_temp0';
  }

  @override
  String liveNewTopics(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '有 $count 個新討論，點此顯示');
    return '$_temp0';
  }

  @override
  String get liveNewReply => '有新的留言';

  @override
  String get liveNewMessage => '有新的私訊';

  @override
  String liveNewAssignments(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '有 $count 份新作業，點此顯示');
    return '$_temp0';
  }

  @override
  String get rosterLiveStale => '名單有更新，點此重新載入';

  @override
  String rosterLiveAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count 位新成員');
    return '$_temp0';
  }

  @override
  String rosterLiveRemoved(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count 位成員已離開');
    return '$_temp0';
  }

  @override
  String get hwFilesStale => '已重新繳交，重新載入以取得檔案';

  @override
  String get hwEditedElsewhere => '編輯期間，此作業已由其他人修改。儲存時將先提示衝突，再次儲存才會覆蓋對方的修改。';

  @override
  String get hwSaveOverwrites => '尚未儲存。再次儲存將覆蓋對方的修改。';

  @override
  String get annPickOne => '請選擇一則公告以查看內容';

  @override
  String get hwPickOne => '請選擇一份作業以查看內容';

  @override
  String get attPickOne => '請選擇一場點名以查看紀錄';

  @override
  String get annFieldTitle => '標題';

  @override
  String get annFieldBody => '內容';

  @override
  String get annAddAttachment => '加入附件';

  @override
  String annAttachmentsHint(Object n) {
    return '最多 $n 個，PDF 或圖片';
  }

  @override
  String get annPost => '發布';

  @override
  String get annPosted => '已發布公告';

  @override
  String get annSaved => '已儲存公告';

  @override
  String get annConflictTitle => '公告已被修改';

  @override
  String get annConflictMessage => '此公告已在其他地方修改。重新載入將捨棄你的修改；覆蓋則以你的版本取代最新內容。';

  @override
  String get annConflictOverwrite => '以目前版本覆蓋';

  @override
  String get pushOpen => '查看';

  @override
  String get actTypeImage => '圖片題';

  @override
  String get actKindQuestion => '單題';

  @override
  String get actKindSet => '題組';

  @override
  String actSetCount(int n) {
    return '題組 · $n 題';
  }

  @override
  String actItemNo(int n) {
    return '第 $n 題';
  }

  @override
  String get actAddItem => '新增小題';

  @override
  String get actRemoveItem => '刪除小題';

  @override
  String get sectionStart => '自此題開始新的部分';

  @override
  String get sectionTitleLabel => '部分標題';

  @override
  String get sectionTitleHint => '例如「第一部分　基礎網路」。以下的題目皆屬於此部分，直到下一個標題。';

  @override
  String get sectionRemove => '移除這個部分標題';

  @override
  String get sectionTitleRequired => '請輸入部分標題，不需要時請移除';

  @override
  String get sectionTitleSame => '標題與前一部分相同，兩個部分將會合併。請使用不同的標題。';

  @override
  String sectionContinued(String title) {
    return '$title（續）';
  }

  @override
  String get actQuickShort => '快問快答';

  @override
  String get actGroupShort => '分組';

  @override
  String get actGroupMode => '分組作答';

  @override
  String get actGroupModeHint => '每組一份答案，以開始作答當下的分組為準；組員皆可查看組內答案';

  @override
  String get actRequireImage => '需上傳圖片';

  @override
  String get actRequireImageHint => '學生以照片或圖片作答，可附文字說明';

  @override
  String get actImageAnswerHint => '學生上傳一張圖片作答，可附文字說明';

  @override
  String get actAddImage => '加入圖片';

  @override
  String get actPromptImage => '題目圖片';

  @override
  String get actOptionImage => '選項圖片';

  @override
  String get actRemoveImage => '移除圖片';

  @override
  String get liveQuickTitle => '快問快答';

  @override
  String get liveQuickHint => '選擇題型後立即開始作答，題目請口頭說明';

  @override
  String liveQuickChoice(String type) {
    return '$type（A–D）';
  }

  @override
  String liveAnsweredGroups(int n) {
    return '已作答 $n 組';
  }

  @override
  String liveAnsweredGroupsOf(int n, int total) {
    return '已作答 $n / $total 組';
  }

  @override
  String get liveNoGroupName => '未分組';

  @override
  String get liveImageRequired => '圖片作答';

  @override
  String get liveUploadImage => '上傳圖片作答';

  @override
  String get liveImageNote => '文字說明（選填）';

  @override
  String get liveSubmitSet => '送出全部答案';

  @override
  String liveMyGroup(String name) {
    return '你的組別：$name';
  }

  @override
  String get liveGroupHint => '組內任一人送出即代表全組作答';

  @override
  String get liveAnsweredByGroup => '已有組員代表全組送出答案';

  @override
  String get liveReview => '檢討';

  @override
  String get liveExport => '匯出結果';

  @override
  String get liveExportDownload => '下載';

  @override
  String get liveReset => '清除紀錄';

  @override
  String get liveResetConfirm => '清除後，此題可再次啟用作答；先前紀錄仍可於檢討頁面查看。確定要清除紀錄嗎？';

  @override
  String get liveResetDone => '已清除紀錄，此題可再次啟用';

  @override
  String liveRunNo(int n) {
    return '第 $n 輪';
  }

  @override
  String get liveCloseDialog => '關閉';

  @override
  String get reviewScoreDistribution => '答對題數分布';

  @override
  String reviewCorrectItems(int n, int total) {
    return '答對 $n / $total';
  }

  @override
  String reviewAnsweredItems(int n, int total) {
    return '作答 $n / $total 題';
  }

  @override
  String reviewPeople(int n) {
    return '$n 人';
  }

  @override
  String reviewGroups(int n) {
    return '$n 組';
  }

  @override
  String get reviewNotAnswered => '未作答';

  @override
  String get reviewByStudent => '學生作答情形';

  @override
  String get reviewByGroup => '各組作答情形';

  @override
  String get reviewAnonymous => '匿名題目不列出作答者';

  @override
  String get drawTitle => '抽籤';

  @override
  String get drawScope => '抽籤範圍';

  @override
  String get drawScopeAll => '全班';

  @override
  String get drawScopeGroup => '組別';

  @override
  String get drawScopeAnswered => '已作答者';

  @override
  String get drawScopeOption => '選擇特定選項的學生';

  @override
  String get drawOptionLabel => '選項';

  @override
  String drawOtherOfItem(String item) {
    return '$item：其他';
  }

  @override
  String drawCountPeople(int n) {
    return '抽 $n 人';
  }

  @override
  String drawCountGroups(int n) {
    return '抽 $n 組';
  }

  @override
  String get drawGo => '開始抽籤';

  @override
  String get drawResultTitle => '抽籤結果';

  @override
  String get drawYou => '你已被抽中';

  @override
  String drawSeat(int n) {
    return '座號 $n';
  }

  @override
  String drawPool(int n) {
    return '從 $n 個候選中抽出';
  }

  @override
  String get err_live_errNoGroup => '未加入此題的任何組別，無法作答。請聯絡教師確認分組。';

  @override
  String get v_activities_validation_answerMode => '作答方式不正確';

  @override
  String get v_activities_validation_mediaNotUsable => '圖片無法使用，請重新上傳';

  @override
  String get v_activities_validation_noGroups => '課程尚未分組，無法分組作答';

  @override
  String get v_activities_validation_requireImage => '「需上傳圖片」設定不正確';

  @override
  String get v_activities_validation_requireImageType => '僅問答題可要求上傳圖片';

  @override
  String get v_live_validation_answerShape => '答案格式不正確';

  @override
  String get v_live_validation_imageNotUsable => '圖片無法使用，請重新上傳';

  @override
  String get v_live_validation_imageRequired => '這題需要上傳圖片';

  @override
  String get actKindPeer => '同儕互評';

  @override
  String get actKindQuestionHint => '一次開放一題，適合課堂即時作答。';

  @override
  String get actKindSetHint => '多題組成一組，一併作答與繳交。';

  @override
  String get actKindExamHint => '計分考試，可設定配分與作答時間。';

  @override
  String get actKindPeerHint => '學生依評分項目互相評分。';

  @override
  String get actKindLockedHint => '建立後無法變更類型。請確認類型後再儲存。';

  @override
  String get peerMode => '互評方式';

  @override
  String get peerModeInter => '組間互評';

  @override
  String get peerModeIntra => '組內互評';

  @override
  String get peerModeInterHint => '各組為正在報告的組別評分，教師可隨時切換報告組別。';

  @override
  String get peerModeIntraHint => '組員互相評分（不含自己）。';

  @override
  String get peerNeedsGroups => '開始前課程須已分組。';

  @override
  String get peerCriteria => '評分項目';

  @override
  String peerCriterionNo(int n) {
    return '項目 $n';
  }

  @override
  String get peerCriterionName => '項目名稱';

  @override
  String get peerRatingEnabled => '評分';

  @override
  String get peerCommentEnabled => '評語';

  @override
  String get peerMaxScore => '滿分';

  @override
  String get peerDescriptions => '分數說明（選填）';

  @override
  String get peerDescriptionsHint => '每行一個，第 1 行說明 1 分，依序往上';

  @override
  String get peerAddCriterion => '新增項目';

  @override
  String get peerRemoveCriterion => '刪除項目';

  @override
  String get peerAnonymousHint => '結果不顯示評分者';

  @override
  String peerReviewerCount(int n) {
    return '已有 $n 人評分';
  }

  @override
  String get peerPresenting => '報告組別';

  @override
  String get peerOpenGroupsIntra => '開放互評的組別';

  @override
  String get peerTargetsHint => '點選組別開放或關閉評分';

  @override
  String get peerNoTargets => '尚未開放任何組別';

  @override
  String get peerMultiTargets => '同時多組';

  @override
  String get peerOpenAll => '全部開放';

  @override
  String get peerCloseAll => '全部關閉';

  @override
  String get peerHideReviewers => '隱藏評分者';

  @override
  String get peerResults => '互評結果';

  @override
  String get peerNoResults => '尚無評分';

  @override
  String peerTotalOf(String total, int max) {
    return '$total / $max';
  }

  @override
  String get peerUnrated => '未獲評分';

  @override
  String peerReviewers(int n) {
    return '$n 人評分';
  }

  @override
  String peerCriterionAvg(String name, String avg, int max, int n) {
    return '$name：平均 $avg / $max（$n 人）';
  }

  @override
  String get peerComments => '評語';

  @override
  String get peerNoComments => '沒有評語';

  @override
  String get peerUnknownMember => '組員';

  @override
  String peerPresentingNow(String names) {
    return '報告中：$names';
  }

  @override
  String get peerRateGroups => '選擇要評分的組別';

  @override
  String get peerRateTeammates => '為組員評分';

  @override
  String peerOwnGroupLabel(String name) {
    return '$name（本組）';
  }

  @override
  String peerRating(String name) {
    return '評分：$name';
  }

  @override
  String get peerNotScored => '請拖曳評分';

  @override
  String peerScoreOf(int score, int max) {
    return '$score / $max 分';
  }

  @override
  String get peerCommentHint => '評語（選填）';

  @override
  String get peerSubmit => '送出評分';

  @override
  String get peerScoreAll => '請為所有評分項目評分';

  @override
  String peerRated(String name) {
    return '已為 $name 評分';
  }

  @override
  String get peerWaitTargets => '等待教師開放報告組別';

  @override
  String get peerOwnGroupPresenting => '你的組別正在報告，無法為本組評分';

  @override
  String get peerNoTeammates => '你的組別沒有其他組員可評分';

  @override
  String get peerAnonymousNotice => '匿名評分';

  @override
  String get peerResultsTeacherOnly => '互評結果僅教師可查看';

  @override
  String get err_peer_errNotPeer => '這不是同儕互評';

  @override
  String get err_peer_errNotTarget => '目前無法為此對象評分';

  @override
  String get err_peer_errOwnGroup => '無法為自己的組別評分';

  @override
  String get err_peer_errSelfReview => '無法為自己評分';

  @override
  String get v_peer_validation_commentDisabled => '這個項目不開放評語';

  @override
  String get v_peer_validation_commentEnabled => '評語開關設定不正確';

  @override
  String get v_peer_validation_commentTooLong => '評語最多 1000 字';

  @override
  String get v_peer_validation_criteriaIncomplete => '每個評分項目都要填寫';

  @override
  String get v_peer_validation_criteriaRequired => '至少需要一個評分項目';

  @override
  String get v_peer_validation_criterionEmpty => '評分與評語至少要開啟一項';

  @override
  String get v_peer_validation_criterionNameRequired => '請輸入項目名稱';

  @override
  String get v_peer_validation_criterionNameTooLong => '項目名稱最多 50 字';

  @override
  String get v_peer_validation_descriptionTooLong => '每個分數說明最多 200 字';

  @override
  String get v_peer_validation_descriptionsTooMany => '分數說明不可多於滿分';

  @override
  String get v_peer_validation_duplicateCriterion => '同一項目僅能評分一次';

  @override
  String get v_peer_validation_duplicateGroup => '組別重複';

  @override
  String get v_peer_validation_groupIds => '組別格式不正確';

  @override
  String get v_peer_validation_hideReviewers => '參數不正確';

  @override
  String get v_peer_validation_individualOnly => '同儕互評以個人為單位評分';

  @override
  String get v_peer_validation_maxScoreRange => '滿分須為 1～30';

  @override
  String get v_peer_validation_mode => '請選擇互評方式';

  @override
  String get v_peer_validation_noGroups => '課程尚未分組，無法開始互評';

  @override
  String get v_peer_validation_noItems => '同儕互評不含題目';

  @override
  String get v_peer_validation_notPeer => '僅同儕互評可設定評分項目';

  @override
  String get v_peer_validation_oneTarget => '請選擇一個評分對象';

  @override
  String get v_peer_validation_ratingDisabled => '這個項目不開放評分';

  @override
  String get v_peer_validation_ratingEnabled => '評分開關設定不正確';

  @override
  String get v_peer_validation_scoreRange => '分數超出範圍';

  @override
  String get v_peer_validation_scoreRequired => '請給分';

  @override
  String get v_peer_validation_scoresRequired => '請填寫評分';

  @override
  String get v_peer_validation_settingsRequired => '請設定評分項目';

  @override
  String get v_peer_validation_tooManyCriteria => '評分項目最多 20 個';

  @override
  String get v_peer_validation_tooManyTargets => '開放的組別過多';

  @override
  String get v_peer_validation_unknownCriterion => '評分項目不存在';

  @override
  String get v_peer_validation_unknownGroup => '組別不存在';

  @override
  String get examKind => '考卷';

  @override
  String examKindCount(int n) {
    return '考卷 · $n 題';
  }

  @override
  String get examPoints => '配分';

  @override
  String get examPointsUnit => '分';

  @override
  String examPointsValue(String points) {
    return '$points 分';
  }

  @override
  String examTotalPoints(String points) {
    return '滿分 $points';
  }

  @override
  String get examShuffleItems => '題目順序隨機';

  @override
  String get examShuffleOptions => '選項順序隨機';

  @override
  String get examMultiScoring => '多選題計分';

  @override
  String get examMultiAllOrNothing => '全對才給分';

  @override
  String get examMultiPerOption => '各選項獨立計分';

  @override
  String get examMultiAllOrNothingHint => '選項全部正確才得到該題配分。';

  @override
  String get examMultiPerOptionHint => '每個選項判斷對錯，依答對的比例給分，不倒扣。';

  @override
  String get examNamedNotice => '計分考卷一律記名、個人作答。';

  @override
  String get examExplanation => '詳解';

  @override
  String get examExplanationAdd => '上傳詳解（圖片或 PDF）';

  @override
  String get examExplanationRemove => '移除詳解';

  @override
  String get examExplanationPdf => '下載詳解（PDF）';

  @override
  String get examSubmit => '交卷';

  @override
  String examSubmitAnswered(int answered, int total) {
    return '已作答 $answered / $total 題';
  }

  @override
  String examSubmitMissing(int n) {
    return '尚有 $n 題未作答';
  }

  @override
  String get examSubmitFinal => '交卷後無法再修改答案。';

  @override
  String get examDraftRestored => '已恢復上次未交卷的作答';

  @override
  String liveDraftSavedAt(String time) {
    return '草稿已儲存 $time · 尚未送出';
  }

  @override
  String get liveDraftSaveFailed => '此裝置無法備份答案。請保持此頁面開啟，並儘速送出。';

  @override
  String get examAwaitReveal => '已交卷，教師公布後可查看得分與詳解';

  @override
  String get examNotHandedIn => '考試已結束，未交卷';

  @override
  String get examMyScore => '我的得分';

  @override
  String examScoreOf(String score, String points) {
    return '$score / $points 分';
  }

  @override
  String examScoreBreakdown(String auto, String manual) {
    return '自動 $auto · 人工 $manual';
  }

  @override
  String get examStatusNotStarted => '未作答';

  @override
  String get examStatusInProgress => '作答中';

  @override
  String get examStatusSubmitted => '已交卷';

  @override
  String get examTimeLeft => '剩餘時間';

  @override
  String hotspotAnswerAt(String x, String y) {
    return '目前的答案在圖片水平 $x、垂直 $y 處。';
  }

  @override
  String get hotspotNoAnswer => '尚無答案';

  @override
  String hotspotCursorAt(String x, String y) {
    return '游標在水平 $x、垂直 $y。';
  }

  @override
  String get hotspotKeyboardHint => '使用方向鍵移動游標（按住 Shift 可加大移動距離），按 Enter 或空白鍵標記答案；也可直接點選圖片。';

  @override
  String examTimeLeftSemantics(int minutes, int seconds) {
    return '剩餘 $minutes 分 $seconds 秒';
  }

  @override
  String get examTimeLeftFiveMin => '剩餘 5 分鐘';

  @override
  String get examTimeLeftOneMin => '剩餘 1 分鐘';

  @override
  String get examTimeLow => '作答時間即將結束';

  @override
  String examDraftSavedAt(String time) {
    return '草稿已儲存 $time · 尚未交卷';
  }

  @override
  String get examDraftSaveFailed => '此裝置無法備份答案。請保持此頁面開啟，並儘速交卷。';

  @override
  String examAnswerProgress(int answered, int total) {
    return '作答進度 $answered / $total 題';
  }

  @override
  String get liveAnsweredNote => '答案已送出';

  @override
  String get answerNotAnswered => '（未作答）';

  @override
  String get examStatusGraded => '已批改';

  @override
  String examSubmittedCount(int n) {
    return '已交卷 $n 人';
  }

  @override
  String examSubmittedOf(int n, int total) {
    return '已交卷 $n / $total 人';
  }

  @override
  String get examStatsTitle => '考試統計';

  @override
  String get examExportScores => '匯出成績';

  @override
  String examGradedPapers(int n) {
    return '已批改 $n 份';
  }

  @override
  String examInProgressPapers(int n) {
    return '作答中 $n 人';
  }

  @override
  String examNotSubmittedPapers(int n) {
    return '未交卷 $n 人';
  }

  @override
  String get examAverage => '平均';

  @override
  String get examMedian => '中位數';

  @override
  String get examMax => '最高';

  @override
  String get examMin => '最低';

  @override
  String get examStdev => '標準差';

  @override
  String get examDistribution => '成績分布';

  @override
  String get examByItem => '各題答題狀況';

  @override
  String get examByStudent => '個別學生得分';

  @override
  String examItemCorrect(int n, String rate) {
    return '答對 $n 人（$rate）';
  }

  @override
  String examItemGraded(int graded, int total) {
    return '已批改 $graded / $total';
  }

  @override
  String examItemAverage(String score, String rate) {
    return '平均 $score（$rate）';
  }

  @override
  String get examSeat => '座號';

  @override
  String get examStudent => '學生';

  @override
  String get examStatus => '狀態';

  @override
  String get examAutoScore => '自動';

  @override
  String get examManualScore => '人工';

  @override
  String get examTotalScore => '總分';

  @override
  String examTotalScoreValue(String score) {
    return '總分 $score';
  }

  @override
  String get gradingTitle => '批改';

  @override
  String get gradingByItem => '依題目批改';

  @override
  String get gradingByStudent => '依學生批改';

  @override
  String get gradingPickItem => '題目';

  @override
  String get gradingPickStudent => '學生';

  @override
  String get gradingPrev => '上一位';

  @override
  String get gradingNext => '下一位';

  @override
  String gradingProgress(int graded, int total) {
    return '已批改 $graded / $total';
  }

  @override
  String get gradingFullMarks => '設定為滿分';

  @override
  String gradingAuto(String score) {
    return '自動計分 $score';
  }

  @override
  String gradingSaveN(int n) {
    return '儲存 $n 筆';
  }

  @override
  String gradingSaved(int n) {
    return '已儲存 $n 筆分數';
  }

  @override
  String gradingConflict(int n) {
    return '$n 筆分數已被其他人修改，已重新載入，請確認後再儲存';
  }

  @override
  String gradingSynced(int n) {
    return '已同步其他教師的批改（$n 筆）';
  }

  @override
  String gradingTheirs(String score) {
    return '此題分數已由其他人改為 $score，你的修改尚未儲存';
  }

  @override
  String get gradingTheirsCleared => '未評分';

  @override
  String get gradingTheirsUse => '改用對方的分數';

  @override
  String gradingTheirsAnnounce(int n) {
    return '$n 題的分數已被其他教師修改，你的修改保留中';
  }

  @override
  String get gradingNothing => '這份考卷沒有需要人工批改的問答題';

  @override
  String get gradingNoAnswers => '沒有作答';

  @override
  String get gradingNoAnswer => '未選';

  @override
  String get gradingNotSettled => '考卷結束並結算完成後才能批改';

  @override
  String get gradingUnsavedTitle => '有未儲存的分數';

  @override
  String get gradingUnsavedMessage => '若現在離開，未儲存的分數將會遺失。確定要離開嗎？';

  @override
  String get gradingDiscard => '放棄變更';

  @override
  String get err_exam_errAutoScored => '選擇題由系統自動計分，無法手動批改';

  @override
  String get err_exam_errNotExam => '這不是計分考卷';

  @override
  String get err_exam_errStaleRun => '這份作答屬於已清除的舊紀錄，無法批改';

  @override
  String get v_exam_validation_duplicateResponse => '同一份作答重複出現';

  @override
  String get v_exam_validation_gradesRequired => '請至少批改一份作答';

  @override
  String get v_exam_validation_individualOnly => '計分考卷僅能個人作答';

  @override
  String get v_exam_validation_itemNotInExam => '題目不屬於這份考卷';

  @override
  String get v_exam_validation_keyRequired => '選擇題需設定正確答案才能自動計分';

  @override
  String get v_exam_validation_multiScoring => '多選計分規則不正確';

  @override
  String get v_exam_validation_monitor => '作答監控設定不正確';

  @override
  String get v_exam_validation_notAnonymous => '計分考卷無法匿名作答';

  @override
  String get v_exam_validation_noOther => '考卷不可開放「其他」選項';

  @override
  String get v_exam_validation_pointsRequired => '請設定配分';

  @override
  String get v_exam_validation_responseNotInItem => '作答不屬於這一題';

  @override
  String get v_exam_validation_scoreAbovePoints => '分數不可超過配分';

  @override
  String get v_exam_validation_scoreNumber => '請輸入數字';

  @override
  String get v_exam_validation_scorePrecision => '最多兩位小數';

  @override
  String get v_exam_validation_scoreRange => '分數須介於 0 到 1000';

  @override
  String get v_exam_validation_tooManyGrades => '一次最多批改 500 份';

  @override
  String get navHome => '首頁';

  @override
  String get navCourses => '課程';

  @override
  String get navTimetable => '課表';

  @override
  String get homeTitle => '首頁';

  @override
  String get homeLiveTitle => '現在進行中';

  @override
  String get homeTodayTitle => '今日課程';

  @override
  String get homeTodayEmpty => '今天沒有課程';

  @override
  String get homeTodoTitle => '待辦';

  @override
  String get homeAnnTitle => '最新公告';

  @override
  String homeUnreadCount(int n) {
    return '$n 則未讀';
  }

  @override
  String get homeKindAttendance => '點名';

  @override
  String get homeKindQuestion => '題目';

  @override
  String get homeKindQuick => '快問快答';

  @override
  String get homeKindSet => '題組';

  @override
  String get homeKindExam => '考卷';

  @override
  String get homeKindPeer => '互評';

  @override
  String get homeCheckedIn => '已簽到';

  @override
  String get homeAnswered => '已作答';

  @override
  String get homeInProgress => '進行中';

  @override
  String get homeNext => '下一堂';

  @override
  String homeDueToday(String time) {
    return '今天 $time';
  }

  @override
  String homeDueTomorrow(String time) {
    return '明天 $time';
  }

  @override
  String homeDueWeekday(String day, String time) {
    return '$day $time';
  }

  @override
  String homeDueDate(String date, String time) {
    return '$date $time';
  }

  @override
  String homeDue(String when) {
    return '截止 $when';
  }

  @override
  String get homeNoDue => '無截止期限';

  @override
  String get homeDuePassed => '已截止';

  @override
  String homeSubmittedOf(int submitted, int roster) {
    return '已繳交 $submitted / $roster';
  }

  @override
  String get homeToSubmit => '待繳交';

  @override
  String get homeToReview => '待查看繳交';

  @override
  String get homeRefreshFailed => '更新失敗，目前顯示先前資料。請稍後再試。';

  @override
  String weekdayFull(String day) {
    return '週$day';
  }

  @override
  String get timetableTitle => '課表';

  @override
  String get friendsTitle => '好友';

  @override
  String get friendsMe => '我';

  @override
  String get friendsIntro => '分享個人連結或出示好友條碼，對方送出請求並經你接受後即成為好友。好友可依彼此的隱私設定查看課表。';

  @override
  String get friendsAdd => '新增好友';

  @override
  String get friendsIncoming => '收到的請求';

  @override
  String get friendsOutgoing => '已送出的請求';

  @override
  String get friendsWaiting => '等待對方接受';

  @override
  String get friendsAccept => '接受';

  @override
  String get friendsDecline => '拒絕';

  @override
  String get friendsList => '我的好友';

  @override
  String get friendsNone => '尚無好友';

  @override
  String get friendsViewProfile => '查看個人頁面';

  @override
  String get friendsRemove => '移除好友';

  @override
  String friendsRemoveConfirm(String name) {
    return '移除後，雙方將無法查看彼此的課表。確定要移除「$name」嗎？';
  }

  @override
  String friendsRequestSent(String name) {
    return '已送出好友請求給 $name';
  }

  @override
  String friendsNowFriends(String name) {
    return '你和 $name 已成為好友';
  }

  @override
  String get friendsTimetableEmpty => '此好友的課表目前沒有課程';

  @override
  String get friendsMyLink => '我的個人連結';

  @override
  String get friendsCopyLink => '複製連結';

  @override
  String get friendsMyPass => '我的好友條碼';

  @override
  String get friendsShowPass => '好友條碼';

  @override
  String get friendsScan => '掃描好友條碼';

  @override
  String get friendsScanHint => '將好友條碼對準方框';

  @override
  String get friendsScanNoCamera => '無法使用相機，請在系統設定中允許 UniCou 使用相機';

  @override
  String get friendsScanInvalid => '此條碼或連結不是 UniCou 好友條碼或個人連結。請重新掃描。';

  @override
  String get friendsNeedUsername => '設定使用者名稱後即可分享個人連結';

  @override
  String get friendsSetUsername => '設定使用者名稱';

  @override
  String get friendsAddByUsername => '輸入對方的使用者名稱';

  @override
  String get friendsRequests => '好友請求';

  @override
  String get friendsNoRequests => '目前沒有好友請求';

  @override
  String get friendsTimetableHidden => '此好友的課表未公開';

  @override
  String friendsPassCountdown(int s) {
    return '$s 秒後更新';
  }

  @override
  String get friendsPassPaused => '好友條碼已暫停更新';

  @override
  String get friendsPassRegenerate => '重新產生';

  @override
  String get friendsPassHelp => '請對方以 UniCou 掃描，或以手機相機開啟';

  @override
  String get profileNotFound => '找不到此使用者';

  @override
  String get profileTimetableHidden => '此使用者的課表未公開';

  @override
  String get profileTimetableEmpty => '此使用者的課表目前沒有課程';

  @override
  String get profileOnlyInPerson => '此使用者僅接受當面掃碼加入';

  @override
  String get profileRequestSent => '已送出請求';

  @override
  String get profileFriends => '好友';

  @override
  String get profileLoginToAdd => '登入後加入好友';

  @override
  String get profileThisIsYou => '這是你的個人頁面';

  @override
  String get profileEditSettings => '編輯設定';

  @override
  String get privacyTitle => '隱私';

  @override
  String get privacyTimetable => '課表公開範圍';

  @override
  String get visibilityPrivate => '僅自己';

  @override
  String get visibilityFriends => '好友';

  @override
  String get visibilityPublic => '公開';

  @override
  String get visibilityHelpPrivate => '僅你本人可以查看';

  @override
  String get visibilityHelpFriends => '已接受的好友可以查看';

  @override
  String get visibilityHelpPublic => '任何取得連結的人皆可查看，包括未登入的訪客';

  @override
  String get privacyRequestsOpen => '開放加入好友';

  @override
  String get privacyRequestsOpenOn => '任何取得你連結的人都可以送出好友請求';

  @override
  String get privacyRequestsOpenOff => '僅接受當面掃描好友條碼加入';

  @override
  String get gradeWhatIf => '成績試算';

  @override
  String get gradeWhatIfNote => '輸入假設得分率以試算加權總成績。試算結果不會送出，亦不會影響正式成績。未繳交項目請輸入 0。';

  @override
  String get gradeWhatIfPending => '尚未批改；留空則不計入';

  @override
  String get gradeWhatIfMissing => '目前沒有分數，以 0 計';

  @override
  String gradeWhatIfCurrent(String value) {
    return '目前 $value；留空則沿用';
  }

  @override
  String get gradeWhatIfInvalid => '請輸入 0 到 100';

  @override
  String get gradeWhatIfTotal => '試算結果（非正式成績）';

  @override
  String gradeWhatIfActual(String value) {
    return '目前平時成績：$value';
  }

  @override
  String get dataExportTitle => '下載我的資料';

  @override
  String get dataExportHint => '將你在 UniCou 的資料匯出為 JSON 檔，包含個人檔案、設定、課程、出缺席、成績、作答與作業繳交。不含匿名作答、考卷題目、進行中的作答，以及密碼等登入資料。';

  @override
  String get usernameTitle => '使用者名稱';

  @override
  String get usernameHelper => '3–20 個字元，可使用英文小寫、數字與底線';

  @override
  String get usernameSaved => '已更新使用者名稱';

  @override
  String get usernameLink => '個人連結';

  @override
  String get err_friends_errUserNotFound => '找不到此使用者';

  @override
  String get err_friends_errRequestsClosed => '此使用者僅接受當面掃碼加入';

  @override
  String get err_friends_errPassInvalid => '好友條碼無效';

  @override
  String get err_friends_errPassExpired => '好友條碼已過期，請對方重新出示';

  @override
  String get err_friends_errTimetableHidden => '此好友的課表未公開';

  @override
  String get err_users_errUsernameTaken => '此使用者名稱已被使用。請改用其他名稱。';

  @override
  String get err_users_errSchoolManaged => '你的學校由學校帳號決定，無法自行變更';

  @override
  String get err_users_errUsernameReserved => '此使用者名稱無法使用。請改用其他名稱。';

  @override
  String get err_users_errAlreadyTeacher => '你已經是教師帳號';

  @override
  String get err_users_errTeacherApplicationPending => '你已有一筆審核中的教師申請，請等候結果或先撤回';

  @override
  String get v_users_validation_usernameFormat => '使用者名稱須為 3–20 個字元，僅能使用英文小寫、數字與底線';

  @override
  String get v_users_validation_timetableVisibility => '請選擇課表公開範圍';

  @override
  String get v_friends_validation_passFormat => '好友條碼格式不符';

  @override
  String get v_friends_validation_usernameOrPass => '請輸入使用者名稱或掃描好友條碼';

  @override
  String get err_friends_errSelf => '無法將自己加為好友';

  @override
  String get err_friends_errAlreadyFriends => '你們已是好友';

  @override
  String get err_friends_errTooMany => '好友與邀請數量已達上限。請先移除好友或取消邀請。';

  @override
  String get err_friends_errNotFriends => '你們尚未成為好友，無法查看課表';

  @override
  String get ttPersonalAdd => '自行新增課程';

  @override
  String get ttPersonalEdit => '編輯課程';

  @override
  String get ttPersonalTitle => '課程名稱';

  @override
  String get ttPersonalWeekday => '星期';

  @override
  String get ttPersonalFrom => '從';

  @override
  String get ttPersonalTo => '到';

  @override
  String get ttPersonalLocation => '教室（選填）';

  @override
  String get ttPersonalTeacher => '授課教師（選填）';

  @override
  String get ttPersonalDelete => '刪除';

  @override
  String ttPersonalDeleteConfirm(String title) {
    return '刪除後 30 天內可從「已刪除與已修改的課程」還原。確定要從課表刪除「$title」嗎？';
  }

  @override
  String get v_timetable_validation_titleRequired => '請輸入課程名稱';

  @override
  String get v_timetable_validation_titleTooLong => '課程名稱最多 100 字';

  @override
  String get v_timetable_validation_teacherTooLong => '教師名稱最多 50 字';

  @override
  String get v_timetable_validation_periodRange => '節次超出你的節次表';

  @override
  String get v_timetable_validation_tooMany => '自行新增的課程最多 40 筆';

  @override
  String get timetableEmptyStaff => '尚無上課時間。在課程的「設定」新增上課時間後，將顯示於此。';

  @override
  String get timetableEmptyStudent => '你的課程尚未設定上課時間';

  @override
  String get timetableTerm => '課表學期';

  @override
  String get timetableThisTerm => '本學期';

  @override
  String get timetableEarlierTerms => '以前的學期';

  @override
  String timetableNextNotice(String term) {
    return '下學期 $term 的課表';
  }

  @override
  String get timetableTermEmpty => '這個學期的課程沒有上課時間';

  @override
  String get timetableEarlierEmpty => '以前的學期沒有課程';

  @override
  String get timetableDayEmpty => '當天沒有課程';

  @override
  String get meetingsTitle => '上課時間';

  @override
  String get meetingsHint => '以節次設定，時間依本課程的節次表（台北時間）；學生會在課表與首頁看到。';

  @override
  String get meetingsEmpty => '尚未設定上課時間';

  @override
  String get meetingsAdd => '新增時段';

  @override
  String get meetingsSave => '儲存上課時間';

  @override
  String get meetingsSaved => '已儲存上課時間';

  @override
  String get meetingsStale => '上課時間已由他人更新。直接儲存將覆蓋對方的修改。';

  @override
  String get meetingsStaleReload => '載入最新版本並捨棄我的修改';

  @override
  String get liveListUpdated => '清單已更新';

  @override
  String get meetingLocation => '地點（選填）';

  @override
  String get meetingRemove => '移除時段';

  @override
  String meetingsMax(int n) {
    return '最多 $n 個時段';
  }

  @override
  String get close => '關閉';

  @override
  String get v_courses_validation_meetingLocationTooLong => '地點最多 50 字';

  @override
  String get v_courses_validation_meetingWeekday => '星期不正確';

  @override
  String get v_courses_validation_meetingsOverlap => '與同一天的其他時段重疊';

  @override
  String get v_courses_validation_meetingsTooMany => '上課時段數量超過上限';

  @override
  String get timetableShowDay => '顯示單日';

  @override
  String get timetableShowWeek => '顯示整週';

  @override
  String get timetableOpenCourse => '進入課程';

  @override
  String get timetableInstructor => '教師';

  @override
  String get courseInstructor => '教師';

  @override
  String periodNth(String label) {
    return '第$label節';
  }

  @override
  String periodRangeNth(String from, String to) {
    return '第$from–$to節';
  }

  @override
  String get periodSourceCourse => '本課程自訂';

  @override
  String get periodSourceUser => '個人自訂';

  @override
  String get periodSourceSchool => '學校預設';

  @override
  String get periodSourceBuiltin => '內建';

  @override
  String get periodsTitle => '節次表';

  @override
  String periodsSource(String source) {
    return '來源：$source';
  }

  @override
  String periodsSummary(int n, String from, String to) {
    return '共 $n 節，$from–$to';
  }

  @override
  String periodEditorHint(int n) {
    return '名稱可用數字或字母（例如 1–10、A–D），最多 $n 字。時間以台北時間（UTC+8）為準，節次需依序排列且不可重疊（可相連）。';
  }

  @override
  String get periodLabel => '名稱';

  @override
  String get periodStart => '開始';

  @override
  String get periodEnd => '結束';

  @override
  String get periodAdd => '新增節次';

  @override
  String get periodRemove => '移除此節';

  @override
  String periodsMax(int n) {
    return '最多 $n 節';
  }

  @override
  String get periodsFromMine => '從我的節次表帶入';

  @override
  String get periodsFromSchool => '從學校預設帶入';

  @override
  String get periodsSaved => '已儲存節次表';

  @override
  String get coursePeriodsHint => '上課時間以節次記錄；修改節次表後，所有上課時間都會依新的節次時間顯示。';

  @override
  String get coursePeriodsCustomize => '自訂本課程節次';

  @override
  String get coursePeriodsEditTitle => '本課程節次表';

  @override
  String get coursePeriodsReset => '改回學校預設';

  @override
  String get coursePeriodsResetConfirm => '本課程將改用學校預設節次表，上課時間會依預設的節次時間顯示。確定要改回學校預設嗎？';

  @override
  String get coursePeriodsResetRefused => '學校預設的節次比本課程的上課時間少。請先到「上課時間」調整，再改回學校預設。';

  @override
  String get coursePeriodsFitTitle => '有上課時間超出新的節次表';

  @override
  String coursePeriodsFitBody(int n) {
    return '新的節次表只有 $n 節，儲存時會一併調整這些上課時間：';
  }

  @override
  String coursePeriodsFitRemove(String meeting) {
    return '$meeting：移除';
  }

  @override
  String coursePeriodsFitTrim(String meeting, String to) {
    return '$meeting：改到$to結束';
  }

  @override
  String get coursePeriodsFitHint => '若不採用此調整，請取消，並先至「上課時間」修改後再儲存節次表。';

  @override
  String get coursePeriodsFitSave => '調整並儲存';

  @override
  String get myPeriodsTitle => '我的節次表';

  @override
  String get myPeriodsNote => '僅影響個人課表的節次與時間，不會變更任何課程的上課時間。設定課程節次時，可帶入此表作為範本。';

  @override
  String get myPeriodsCustomize => '自訂節次';

  @override
  String get myPeriodsReset => '改回學校預設';

  @override
  String get myPeriodsResetConfirm => '個人課表將改用學校預設節次表。確定要變更嗎？';

  @override
  String get meetingFrom => '開始節次';

  @override
  String get meetingTo => '結束節次';

  @override
  String meetingSummary(String day, String periods, String times) {
    return '$day $periods（$times）';
  }

  @override
  String get timetableCourseOwnTimes => '本課程使用自訂的節次時間，與你的節次表不同。';

  @override
  String get v_periods_validation_required => '至少需要一節';

  @override
  String get v_periods_validation_tooMany => '節次數量超過上限';

  @override
  String get v_periods_validation_labelRequired => '請輸入名稱';

  @override
  String get v_periods_validation_labelTooLong => '名稱過長，請縮短名稱';

  @override
  String get v_periods_validation_labelDuplicate => '名稱重複';

  @override
  String get v_periods_validation_codeFormat => '節次代碼須為 1 至 16 字';

  @override
  String get v_periods_validation_codeDuplicate => '節次代碼不可重複';

  @override
  String get v_periods_validation_timeFormat => '時間格式為 HH:MM';

  @override
  String get v_periods_validation_endBeforeStart => '結束時間需晚於開始時間';

  @override
  String get v_periods_validation_overlap => '與上一節重疊或順序錯誤';

  @override
  String get v_courses_validation_meetingPeriodRange => '節次超出本課程的節次表';

  @override
  String get v_courses_validation_meetingPeriodOrder => '結束節次不可早於開始節次';

  @override
  String get v_courses_validation_periodsMeetingOutOfRange => '有上課時間不在新的節次表中，請先調整上課時間';

  @override
  String get homeGreetingMorning => '早安';

  @override
  String get homeGreetingAfternoon => '午安';

  @override
  String get homeGreetingEvening => '晚安';

  @override
  String homeGreetingNamed(String greeting, String name) {
    return '$greeting，$name';
  }

  @override
  String homeDate(int month, int day, String weekday) {
    return '$month月$day日 $weekday';
  }

  @override
  String homeSummaryLive(int n) {
    return '$n 項進行中';
  }

  @override
  String homeSummaryClasses(int n) {
    return '$n 堂課';
  }

  @override
  String homeSummaryTodo(int n) {
    return '$n 項待辦';
  }

  @override
  String homeSummaryUnread(int n) {
    return '$n 則未讀公告';
  }

  @override
  String get homeActionCheckIn => '簽到';

  @override
  String get homeActionAnswer => '作答';

  @override
  String get homeActionView => '查看';

  @override
  String get homeActionConsole => '開啟作答畫面';

  @override
  String homeTimeLeft(String time) {
    return '剩餘時間 $time';
  }

  @override
  String get homeOpenNoTimer => '開放中';

  @override
  String homeClassStartsInBig(int n) {
    return '$n 分鐘後';
  }

  @override
  String get homeHeadline => '今天';

  @override
  String homeClassEndsIn(int n) {
    return '剩餘 $n 分鐘';
  }

  @override
  String get homeClassFinished => '已結束';

  @override
  String get homeOpenTimetable => '查看課表';

  @override
  String get homeAllClearTitle => '目前沒有待處理事項';

  @override
  String get homeRelJustNow => '剛剛';

  @override
  String homeRelMinutes(int n) {
    return '$n 分鐘前';
  }

  @override
  String homeRelHours(int n) {
    return '$n 小時前';
  }

  @override
  String get homeRelYesterday => '昨天';

  @override
  String homeRelDays(int n) {
    return '$n 天前';
  }

  @override
  String get homeMarkAllRead => '全部標為已讀';

  @override
  String homeSectionCount(int n) {
    return '$n 項';
  }

  @override
  String get attShowOnHome => '顯示在學生首頁';

  @override
  String get attShowOnHomeHint => '關閉後，學生需進入課程才能看到本次點名';

  @override
  String get v_attendance_validation_revRequired => '缺少版本資訊，請重新整理後再試';

  @override
  String get err_courses_errArchived => '課程已封存，無法進行此操作';

  @override
  String get err_courses_errOwnerDeleted => '主授教師已刪除帳號，需由平台管理員指派新教師後才能解除封存';

  @override
  String get err_courses_errOwnerActive => '這門課程的主授教師仍在，不需要指派';

  @override
  String get archivedCoursesTitle => '封存的課程';

  @override
  String get archivedCoursesEmpty => '沒有封存的課程';

  @override
  String courseArchivedOn(String date) {
    return '封存於 $date';
  }

  @override
  String get courseArchive => '封存課程';

  @override
  String get courseArchiveHint => '封存後，課程將移至「封存的課程」並轉為唯讀，紀錄仍可查看，並可隨時取消封存。';

  @override
  String get courseArchiveOwnerOnly => '僅主授教師可封存課程';

  @override
  String courseArchiveConfirmTitle(String title) {
    return '封存「$title」？';
  }

  @override
  String get courseArchiveConfirm => '課程將移至「封存的課程」並轉為唯讀，無法點名、出題、新增作業或公告，學生也無法使用加課碼加入。既有紀錄仍可查看與匯出，並可隨時取消封存。';

  @override
  String get courseLeave => '退出課程';

  @override
  String courseLeaveConfirmTitle(String title) {
    return '退出「$title」？';
  }

  @override
  String get courseLeaveConfirm => '退出後本課程將從你的課程列表移除，作答與出缺席紀錄仍保留在課程中。之後可使用加課碼重新加入。';

  @override
  String get courseLeft => '已退出課程';

  @override
  String get courseArchived => '已封存課程';

  @override
  String get courseUnarchive => '取消封存';

  @override
  String get courseUnarchiveHint => '這門課程已封存，目前為唯讀。取消封存後即可恢復正常使用。';

  @override
  String courseUnarchiveConfirmTitle(String title) {
    return '取消封存「$title」？';
  }

  @override
  String get courseUnarchiveConfirm => '課程將移回「我的課程」，並恢復點名、出題與新增內容的功能。';

  @override
  String get courseUnarchived => '已取消封存';

  @override
  String get courseArchivedBanner => '此課程已封存，僅供檢視';

  @override
  String get schoolTitle => '學校';

  @override
  String get schoolNote => '未自訂節次時，個人課表使用所選學校的節次表；課程則使用授課教師所屬學校的節次表。此欄位為選填。';

  @override
  String get schoolNone => '未選擇';

  @override
  String get schoolSaved => '已更新學校';

  @override
  String get schoolPickerTitle => '選擇學校';

  @override
  String get schoolPickerNone => '不選擇';

  @override
  String get schoolSearch => '搜尋學校';

  @override
  String get schoolsEmpty => '目前沒有可選的學校';

  @override
  String get orDivider => '或';

  @override
  String get appleSignIn => '使用 Apple 登入';

  @override
  String schoolAccountSignIn(String school) {
    return '使用$school帳號登入';
  }

  @override
  String get googleSignIn => '使用 Google 登入';

  @override
  String get googleUnavailable => '無法載入 Google 登入，請改用其他登入方式。';

  @override
  String get err_auth_errGoogleNotConfigured => 'Google 登入目前無法使用，請改用 CycleUni 帳號';

  @override
  String get err_auth_errGoogleTokenInvalid => 'Google 登入驗證失敗，請再試一次';

  @override
  String get err_auth_errGoogleEmailUnverified => '此 Google 帳號的 Email 尚未驗證。請先完成驗證，或改用其他登入方式。';

  @override
  String get err_auth_errEmailNotVerified => '請先開啟 CycleUni 寄送的確認信以完成 Email 驗證；亦可透過「忘記密碼」重設密碼完成驗證';

  @override
  String get err_auth_errSignInCodeInvalid => '這次登入已失效，請重新登入';

  @override
  String get err_auth_errGoogleAccountMismatch => '此 Email 的帳號已連結另一個 Google 帳號';

  @override
  String get err_auth_errGoogleNoAccount => '找不到這個 Google 帳號 Email 對應的帳號';

  @override
  String get err_auth_errNoPassword => '此帳號尚未設定密碼。請使用其他登入方式，或透過「忘記密碼」設定密碼。';

  @override
  String get reauthTitle => '確認身分';

  @override
  String get reauthIntro => '此操作需要再次確認身分。驗證完成後，將繼續剛才的操作。';

  @override
  String get accountWindowBlocked => '瀏覽器已封鎖登入視窗。請允許本站開啟彈出式視窗，再試一次。';

  @override
  String get accountWindowDone => '你可以關閉此視窗。';

  @override
  String get reauthSchoolPassword => '學校密碼';

  @override
  String get reauthConfirm => '驗證';

  @override
  String get reauthNoMethod => '此裝置無法使用本帳號的登入方式驗證，請登出後重新登入。';

  @override
  String get err_auth_errReauthWrongAccount => '此帳號不是目前登入的帳號，請使用本帳號綁定的登入方式';

  @override
  String get registerLink => '建立 CycleUni 帳號';

  @override
  String get linkOpenFailed => '無法開啟網頁。請檢查網路連線後再試一次。';

  @override
  String get accountSignInTitle => '使用 CycleUni 帳號登入';

  @override
  String get accountCenterTitle => 'CycleUni 帳號';

  @override
  String get accountCenterIntro => '密碼、Email、登入方式與登入裝置都在 CycleUni 帳號中心管理。';

  @override
  String get accountCenterManage => '開啟帳號中心';

  @override
  String get accountCenterDeleteHint => '在 CycleUni 帳號中心刪除帳號時，各服務中的個人資料將一併移除，你主授的課程也會封存。';

  @override
  String get usernameFirstHint => '僅能在此設定一次。';

  @override
  String get profileNamesInAccountCenter => '姓名和使用者名稱請至 CycleUni 帳號中心修改。';

  @override
  String get profileNameInAccountCenter => '姓名請至 CycleUni 帳號中心修改。';

  @override
  String get err_auth_errManagedByAccountCenter => '請到 CycleUni 帳號中心進行這項操作';

  @override
  String get pulseButton => '30 秒理解度調查';

  @override
  String pulseCollecting(int n) {
    return '$n 人已回答';
  }

  @override
  String get pulseEndNow => '立即結束';

  @override
  String get pulseStudentTitle => '教師即時回饋（匿名）';

  @override
  String get pulseAxisUnderstanding => '理解';

  @override
  String get pulseAxisPace => '節奏';

  @override
  String get pulseAxisVolume => '音量';

  @override
  String get pulseClear => '理解';

  @override
  String get pulsePartly => '部分理解';

  @override
  String get pulseLost => '不理解';

  @override
  String get pulseSlow => '太慢';

  @override
  String get pulseOk => '剛好';

  @override
  String get pulseFast => '太快';

  @override
  String get pulseQuiet => '太小聲';

  @override
  String get pulseLoud => '太大聲';

  @override
  String get pulseSent => '已送出';

  @override
  String pulseAlertReteach(int percent) {
    return '$percent% 學生表示不理解：建議以其他方式重新說明';
  }

  @override
  String pulseAlertSlowDown(int percent) {
    return '$percent% 學生認為進度太快：建議放慢進度';
  }

  @override
  String pulseAlertSpeedUp(int percent) {
    return '$percent% 學生認為進度太慢：可適度加快進度';
  }

  @override
  String pulseAlertLouder(int percent) {
    return '$percent% 學生表示聽不清楚：建議提高音量';
  }

  @override
  String pulseAlertQuieter(int percent) {
    return '$percent% 學生認為音量過大：建議降低音量';
  }

  @override
  String get pulseAllFine => '多數學生可跟上進度，可維持目前步調';

  @override
  String pulseTooFew(int n) {
    return '僅 $n 人回答，人數不足，不顯示比例';
  }

  @override
  String pulseResultCount(int n) {
    return '上一次即時回饋 · $n 人回答';
  }

  @override
  String pulseTrend(String values) {
    return '不理解比例：$values';
  }

  @override
  String get pulseHide => '收起';

  @override
  String get err_feedback_errPulseOver => '這次即時回饋已經結束';

  @override
  String decisionThresholds(String version) {
    return '閾值 $version';
  }

  @override
  String get decisionAsk => '結束作答並查看建議';

  @override
  String get decisionAskClosed => '查看建議';

  @override
  String get decisionRecAdvance => '建議：公布答案並繼續授課';

  @override
  String get decisionRecDiscuss => '建議：全班討論後再次作答';

  @override
  String get decisionRecReteach => '建議：重新說明後，再進行驗證題作答';

  @override
  String get decisionRecNone => '作答人數不足，無法提供建議';

  @override
  String decisionWhyAdvance(int p) {
    return '答對率 $p%，高於 70%。';
  }

  @override
  String decisionWhyDiscuss(int p) {
    return '答對率 $p%，介於 35%–70%，最適合進行討論。';
  }

  @override
  String decisionWhyReteach(int p) {
    return '答對率 $p%，低於 35%，同儕討論的成效有限。';
  }

  @override
  String decisionWhyFew(int answered, int joined) {
    return '$joined 人中僅 $answered 人作答，請先確認網路連線與參與情況。';
  }

  @override
  String decisionClarify(String option) {
    return '繼續授課前，請先說明 $option。';
  }

  @override
  String decisionNumbers(int answered, int joined, int p) {
    return '已答 $answered / $joined 人 · 未答 $p%';
  }

  @override
  String decisionDistractor(String option, int p) {
    return '最多學生誤選 $option（$p%）';
  }

  @override
  String get decisionLowParticipation => '參與率偏低，請謹慎解讀結果';

  @override
  String get decisionConfidenceHigh => '判讀信心：高';

  @override
  String get decisionConfidenceMedium => '判讀信心：中';

  @override
  String get decisionConfidenceLow => '低樣本信心';

  @override
  String decisionSureWrong(int n) {
    return '$n 人表示高度自信但答錯';
  }

  @override
  String get decisionDiscuss => '討論 90 秒後再次作答';

  @override
  String get decisionVerify => '重新說明後開啟驗證題';

  @override
  String get decisionAdvance => '公布答案';

  @override
  String get decisionIgnore => '不採用建議並結束作答';

  @override
  String get decisionNoVerify => '這題尚未綁定驗證題（在下方「連結變式題」設定）';

  @override
  String get decisionNoDiscuss => '題目已結束或已完成第二輪投票，無法再進行討論';

  @override
  String decisionDoneAccepted(String action) {
    return '已採用建議：$action';
  }

  @override
  String decisionDoneChanged(String action) {
    return '已改選：$action';
  }

  @override
  String get decisionDoneIgnored => '已略過建議';

  @override
  String get decisionWhyNot => '未採用建議的原因（選填）';

  @override
  String get decisionReasonThreshold => '標準不適用於此題';

  @override
  String get decisionReasonNoTime => '時間不足';

  @override
  String get decisionReasonUnderstood => '學生已理解';

  @override
  String get decisionReasonExplain => '需要先講解';

  @override
  String get decisionReasonBadQuestion => '題目有問題';

  @override
  String get decisionReasonOther => '其他';

  @override
  String get decisionRepairPending => '此為驗證題，結束後將顯示是否改善';

  @override
  String get decisionRepaired => '已改善';

  @override
  String get decisionNotRepaired => '尚未改善；是否再次說明，由教師決定';

  @override
  String get decisionRepairFew => '作答人數不足，無法判定';

  @override
  String decisionRepairRate(int p) {
    return '答對 $p%';
  }

  @override
  String decisionRepairCluster(int p) {
    return '仍有原本的迷思 $p%';
  }

  @override
  String get decisionRepairNoCluster => '沒有可比對的迷思概念標籤，僅依答對率判定';

  @override
  String get decisionProjectorConfirming => '教師確認中';

  @override
  String get decisionProjectorAnswering => '作答中';

  @override
  String get decisionStudentHeld => '作答已結束，教師確認中';

  @override
  String get decisionSuggested => '建議的驗證題';

  @override
  String get decisionSharedIdea => '有相同的迷思概念標籤';

  @override
  String get decisionSharedTag => '有相同的題目標籤';

  @override
  String get decisionSameFolder => '位於同一章節';

  @override
  String get err_live_errHeld => '教師已結束作答';

  @override
  String get err_learning_errNoCard => '目前沒有可處理的建議卡，請重新整理後再試';

  @override
  String get v_learning_validation_overrideReason => '原因無效';

  @override
  String get feedbackTitle => '課堂回饋';

  @override
  String get feedbackOk => '理解';

  @override
  String get feedbackLost => '不理解';

  @override
  String get feedbackFast => '太快';

  @override
  String get feedbackSlow => '太慢';

  @override
  String get feedbackReset => '清除並重新統計';

  @override
  String get feedbackTurnOff => '關閉回饋';

  @override
  String feedbackResponders(int n) {
    return '$n 人已回饋';
  }

  @override
  String feedbackShare(int n, int pct) {
    return '$n 人 · $pct%';
  }

  @override
  String get err_feedback_errClosed => '教師已關閉課堂回饋';

  @override
  String get v_feedback_validation_open => '開關設定不正確';

  @override
  String get v_feedback_validation_choice => '回饋選項不正確';

  @override
  String get gradeTab => '平時成績';

  @override
  String get gradeSettings => '權重設定';

  @override
  String get gradeCompAttendance => '出席';

  @override
  String get gradeCompExam => '考試';

  @override
  String get gradeCompHomework => '作業';

  @override
  String get gradeCompPeer => '互評';

  @override
  String gradeWeightTotal(int n) {
    return '合計 $n%';
  }

  @override
  String get gradeLeaveExcluded => '不列入';

  @override
  String get gradeVisibleToStudents => '學生可查看';

  @override
  String get gradeEmpty => '尚無可計分的資料';

  @override
  String get gradeSchemeSaved => '已儲存權重';

  @override
  String get exportKindWeightedGrades => '平時成績';

  @override
  String get err_grades_errHidden => '教師尚未開放查看平時成績';

  @override
  String get v_grades_validation_weightRange => '權重須為 0～100 的整數';

  @override
  String get v_grades_validation_weightsTotal => '權重合計須為 100%';

  @override
  String get v_grades_validation_creditRange => '計分比例須為 0～100';

  @override
  String get aboutUniCou => '關於 UniCou';

  @override
  String get privacyPolicy => '隱私權政策';

  @override
  String get termsOfService => '服務條款';

  @override
  String get err_auth_errTermsRequired => '請先同意最新的服務條款與隱私權政策';

  @override
  String get err_auth_errTermsOutdated => '條款已更新，請閱讀最新條款後再同意';

  @override
  String get consentTitle => '條款已更新';

  @override
  String get consentBody => '我們更新了服務條款與隱私權政策。請閱讀以下文件，同意後即可繼續使用。';

  @override
  String get consentAccept => '同意並繼續';

  @override
  String get legalNoticePrefix => '登入即表示同意';

  @override
  String get legalNoticeAnd => '與';

  @override
  String get legalNoticeSuffix => '。';

  @override
  String get rebindTitle => '更換綁定？';

  @override
  String get rebindGoogleBody => '此 Email 的帳號已綁定另一個 Google 帳號。確定要改為綁定你剛才使用的 Google 帳號嗎？';

  @override
  String get rebindAppleBody => '此 Email 的帳號已綁定另一個 Apple 帳號。確定要改為綁定你剛才使用的 Apple 帳號嗎？';

  @override
  String get rebindVerifyIntro => '為確認帳號所有權，請使用目前的登入方式驗證。驗證完成後將更換綁定並登入。';

  @override
  String get rebindNoMethod => '此裝置無法使用這個帳號目前的登入方式驗證，因此無法更換綁定。';

  @override
  String get rebindContinue => '更換綁定';

  @override
  String get err_auth_errRebindTokenInvalid => '更換綁定的確認已過期，請重新登入';

  @override
  String get err_auth_errSchoolAccountMismatch => '此 Email 的帳號已連結同校的另一個校務帳號，請聯絡學校管理員';

  @override
  String get err_auth_errSchoolEmailTaken => '此 Email 已有 UniCou 帳號，請使用原有的登入方式登入';

  @override
  String get err_auth_errSchoolSsoUnavailable => '這所學校目前沒有開放校務帳號登入';

  @override
  String get err_auth_errSchoolUnreachable => '學校的系統沒有回應，請稍後再試';

  @override
  String get err_auth_errSchoolSsoFailed => '校務帳號登入未完成，請再試一次';

  @override
  String get err_auth_errSchoolSsoNoEmail => '學校未提供 Email，無法登入。請聯絡學校管理員。';

  @override
  String get err_auth_errSchoolHandoffInvalid => '登入已逾時，請以校務帳號重新登入';

  @override
  String get err_admin_errSsoDiscoveryFailed => '無法讀取此網址的 OpenID 設定，請確認網址後再試';

  @override
  String get err_admin_errRosterInvalid => '選課檔案格式不正確，請修正後重新上傳';

  @override
  String get err_admin_errRosterSourceFailed => '無法連線至學校的選課資料服務，請稍後再試';

  @override
  String get qaTitle => '提問牆';

  @override
  String qaQuestions(int n) {
    return '$n 則提問';
  }

  @override
  String get qaTurnOff => '關閉提問牆';

  @override
  String get qaClear => '清空提問牆';

  @override
  String get qaClearConfirm => '所有提問與讚數皆會刪除，無法復原。確定要清空嗎？';

  @override
  String get qaSortTop => '熱門';

  @override
  String get qaSortNewest => '最新';

  @override
  String get qaAskHint => '輸入提問內容';

  @override
  String get qaAnonymousNote => '匿名提問：教師與學生無法得知提問者身分';

  @override
  String get qaSend => '送出';

  @override
  String get qaEmpty => '尚無人提問';

  @override
  String get qaClosedNote => '提問牆已關閉，目前無法提問或按讚';

  @override
  String get qaAnswered => '已回答';

  @override
  String get qaPinned => '置頂';

  @override
  String get qaHidden => '已隱藏';

  @override
  String get qaMarkAnswered => '標記已回答';

  @override
  String get qaUnmarkAnswered => '取消已回答';

  @override
  String get qaPin => '置頂';

  @override
  String get qaUnpin => '取消置頂';

  @override
  String get qaHide => '隱藏';

  @override
  String get qaUnhide => '取消隱藏';

  @override
  String get qaWithdraw => '撤回提問';

  @override
  String get qaMine => '我的提問';

  @override
  String qaUpvote(int n) {
    return '按讚（$n）';
  }

  @override
  String get wordCloud => '文字雲';

  @override
  String get wordCloudCards => '答案卡片';

  @override
  String get err_qa_errClosed => '教師已關閉提問牆';

  @override
  String get err_qa_errFull => '提問數已達上限';

  @override
  String get err_qa_errTooFast => '提問過於頻繁，請稍候再試';

  @override
  String get err_qa_errOwnQuestion => '無法對自己的提問按讚';

  @override
  String get err_qa_errNotFound => '此提問已不存在，請重新整理頁面';

  @override
  String get v_qa_validation_open => '開關設定不正確';

  @override
  String get v_qa_validation_text => '請輸入提問內容';

  @override
  String get v_qa_validation_textTooLong => '提問最多 200 字';

  @override
  String get v_qa_validation_up => '按讚設定不正確';

  @override
  String get v_qa_validation_flag => '請選擇要變更的狀態';

  @override
  String get hubAlerts => '學習預警';

  @override
  String get alertsTitle => '學習預警';

  @override
  String get alertsSettings => '預警設定';

  @override
  String get alertStatusOpen => '待關懷';

  @override
  String get alertStatusCared => '已關懷';

  @override
  String get alertStatusResolved => '已處理';

  @override
  String get alertsFilterAll => '全部';

  @override
  String get alertsShowCleared => '顯示已改善';

  @override
  String get alertsCleared => '已改善';

  @override
  String get alertsEmpty => '目前沒有需要關懷的學生';

  @override
  String get alertsPrivacyNote => '學習預警僅教師與助教可查看，不會通知學生。';

  @override
  String get alertsDisabled => '本課程已關閉學習預警';

  @override
  String get alertRuleConsecutiveAbsence => '連續缺席';

  @override
  String get alertRuleAbsenceRate => '缺席率過高';

  @override
  String get alertRuleAnswerRate => '作答率過低';

  @override
  String get alertRuleGrade => '平時成績偏低';

  @override
  String get alertRuleOverdueHomework => '作業逾期未繳';

  @override
  String alertValueConsecutive(int n) {
    return '連續缺席 $n 次';
  }

  @override
  String alertValueAbsenceRate(String value, String threshold) {
    return '缺席率 $value%（門檻 $threshold%）';
  }

  @override
  String alertValueAnswerRate(String value, String threshold) {
    return '最近作答率 $value%（門檻 $threshold%）';
  }

  @override
  String alertValueGrade(String value, String threshold) {
    return '平時成績 $value（門檻 $threshold）';
  }

  @override
  String alertValueOverdue(int n) {
    return '$n 份作業逾期未繳';
  }

  @override
  String alertTriggeredOn(String date) {
    return '$date 預警';
  }

  @override
  String alertHandledBy(String name, String date) {
    return '$name 於 $date 標記';
  }

  @override
  String get alertHandle => '處理預警';

  @override
  String get alertNote => '備註';

  @override
  String get alertNoteHint => '例如：已於課後面談';

  @override
  String get alertSaved => '已更新預警';

  @override
  String get alertCareSend => '傳送關懷訊息';

  @override
  String get alertCareSent => '已傳送關懷訊息';

  @override
  String alertCareSentOn(String date) {
    return '$date 已傳送關懷訊息';
  }

  @override
  String get alertCareHint => '學生將收到推播通知，內容僅包含你輸入的訊息，不會提及學習預警。';

  @override
  String get alertCareMessage => '訊息';

  @override
  String get alertCareDefault => '近期學習狀況如何？如課程上有需要協助之處，歡迎與我聯繫。';

  @override
  String get alertCareSendAction => '傳送';

  @override
  String get alertSettingsEnabled => '啟用學習預警';

  @override
  String get alertSettingsDaily => '每天早上 7 點檢查，新的預警會推播通知教師與助教。';

  @override
  String get alertFieldConsecutiveCount => '連續缺席次數';

  @override
  String get alertFieldAbsencePercent => '缺席率高於';

  @override
  String get alertFieldMinSheets => '至少點名次數';

  @override
  String get alertFieldRecent => '最近題數';

  @override
  String get alertFieldAnswerPercent => '作答率低於';

  @override
  String get alertFieldGradeBelow => '平時成績低於';

  @override
  String get alertFieldOverdueCount => '逾期份數達';

  @override
  String get alertDepartment => '系所（學校統計用）';

  @override
  String get alertSettingsSaved => '已儲存預警設定';

  @override
  String get err_alerts_errCareAlreadySent => '這次預警已傳送過關懷訊息';

  @override
  String get err_alerts_errNoDevice => '學生目前無法接收推播，請改用其他方式聯繫';

  @override
  String get v_alerts_validation_thresholdRange => '門檻超出可設定的範圍';

  @override
  String get v_alerts_validation_departmentTooLong => '系所名稱最多 60 字';

  @override
  String get v_alerts_validation_noteTooLong => '備註最多 1000 字';

  @override
  String get v_alerts_validation_messageLength => '訊息須為 1～200 字';

  @override
  String get tabDiscussions => '討論';

  @override
  String get discTopics => '公開討論';

  @override
  String get discMessagesStudent => '私訊教師';

  @override
  String get discMessagesStaff => '學生私訊';

  @override
  String get discNew => '新增主題';

  @override
  String get discEdit => '編輯主題';

  @override
  String get discDelete => '刪除主題';

  @override
  String get discDeleteConfirm => '刪除後，全班將無法查看此主題與所有留言。確定要刪除嗎？';

  @override
  String get discDeleted => '已刪除主題';

  @override
  String get discEmpty => '尚無討論主題';

  @override
  String discReplyCount(int n) {
    return '$n 則留言';
  }

  @override
  String get discClosed => '已關閉留言';

  @override
  String get discCloseReplies => '關閉留言';

  @override
  String get discOpenReplies => '開放留言';

  @override
  String get discFieldTitle => '標題';

  @override
  String get discFieldBody => '說明（選填）';

  @override
  String get discCreate => '建立';

  @override
  String get discReplyHint => '輸入留言…';

  @override
  String get discSend => '送出';

  @override
  String get discNoReplies => '尚無人留言';

  @override
  String get discDeleteReply => '刪除留言';

  @override
  String get discDeleteReplyConfirm => '確定要刪除這則留言嗎？';

  @override
  String get discClosedHint => '這個主題已關閉留言';

  @override
  String get discTeacher => '教師';

  @override
  String get discRepliesHeading => '留言';

  @override
  String get msgOpenSwitch => '開放學生私訊';

  @override
  String get msgOpenHint => '開啟後，學生可傳送訊息給教師與助教，訊息僅學生、教師與助教可查看';

  @override
  String get msgClosedTitle => '私訊功能關閉中';

  @override
  String get msgClosedBody => '教師開啟私訊後才能傳送訊息';

  @override
  String get msgEmptyStudent => '可在此向教師提問，訊息僅教師與助教可查看';

  @override
  String get msgEmptyStaff => '尚無學生訊息';

  @override
  String get msgEmptyWithStudent => '尚無訊息';

  @override
  String get msgAwaiting => '待回覆';

  @override
  String get msgHint => '輸入訊息…';

  @override
  String get err_discuss_errClosed => '這個主題已關閉留言';

  @override
  String get err_discuss_errMessagesClosed => '教師尚未開放私訊';

  @override
  String get v_discuss_validation_titleRequired => '請輸入標題';

  @override
  String get v_discuss_validation_titleTooLong => '標題最多 100 個字';

  @override
  String get v_discuss_validation_bodyTooLong => '說明最多 5000 個字';

  @override
  String get v_discuss_validation_replyRequired => '請輸入內容';

  @override
  String get v_discuss_validation_replyTooLong => '最多 2000 個字';

  @override
  String get actAllowOther => '開放「其他」';

  @override
  String get actAllowOtherHint => '學生可選「其他」自行填寫（200 字內），「其他」不算答對';

  @override
  String get actAllowOtherExam => '考試不支援開放「其他」選項（自由填寫無法計分）';

  @override
  String get liveOtherOption => '其他';

  @override
  String liveOtherWithText(String text) {
    return '其他：$text';
  }

  @override
  String get liveOtherHint => '輸入回答（200 字以內）';

  @override
  String liveOtherAnswers(int n) {
    return '「其他」的回答（$n）';
  }

  @override
  String get liveExamResultsLater => '結束後顯示結果';

  @override
  String examOtherEmpty(int n) {
    return '第 $n 題已選擇「其他」但未填寫內容。請填寫內容或改選其他選項後再交卷。';
  }

  @override
  String get qimpTitle => '匯入題目';

  @override
  String get qimpIntro =>
      '每列一題。必填欄位：題型（single 單選、multi 多選、text 問答）、題目，以及選擇題的選項1、選項2…（也可使用選項A、選項B…、A、B… 或 Option A）。選填欄位：正確答案、開放其他（是／否）、章節、標籤（以逗號分隔）與迷思1、迷思2…（對應相同編號的選項，僅教師與助教可見）。正確答案可填選項編號（1、2…）、字母（A、B…）或選項文字，多選以逗號分隔；選項本身為數字時，請使用字母。';

  @override
  String qimpLimits(int max) {
    return '最多 $max 題，檔案 1 MB 以內；CSV 請存成 UTF-8。章節不存在時會自動新增。';
  }

  @override
  String get qimpFormats => 'Excel 可能將 1/2、3-4 等內容轉為日期，或將 50% 與分數轉為小數，匯入時會讀取轉換後的值。範本欄位已設為文字格式；自行建立檔案時，請先將欄位設為「文字」再輸入，或改用 CSV。';

  @override
  String get qimpTemplateXlsx => '下載 Excel 範本';

  @override
  String get qimpTemplateCsv => '下載 CSV 範本';

  @override
  String get qimpPick => '選擇檔案（.xlsx／.csv／QTI）';

  @override
  String get qimpParsing => '正在檢查檔案…';

  @override
  String qimpTotal(int n) {
    return '共 $n 題';
  }

  @override
  String qimpValid(int n) {
    return '可匯入 $n 題';
  }

  @override
  String qimpErrors(int n) {
    return '$n 列有錯誤';
  }

  @override
  String qimpNewFolders(String names) {
    return '將新增章節：$names';
  }

  @override
  String get qimpFixErrors => '請先在檔案中修正有錯誤的列，再重新選擇檔案；有錯誤時不會匯入任何題目。';

  @override
  String qimpRow(int n) {
    return '第 $n 列';
  }

  @override
  String qimpKey(String answers) {
    return '正確答案：$answers';
  }

  @override
  String qimpParenthetical(String text) {
    return '（$text）';
  }

  @override
  String qimpFieldError(String field, String message) {
    return '$field：$message';
  }

  @override
  String get listSeparator => '、';

  @override
  String quoted(String text) {
    return '「$text」';
  }

  @override
  String get rosterSampleRow => 'B11200001,王小明,ming@example.edu,第 1 組';

  @override
  String get rosterSamplePasted => 'B11200001\t王小明\t第 01 組';

  @override
  String get qimpSaveAs => '匯入為';

  @override
  String get qimpStatusReady => '可開放作答';

  @override
  String get qimpStatusDraft => '草稿';

  @override
  String qimpConfirm(int n) {
    return '匯入 $n 題';
  }

  @override
  String qimpDone(int n) {
    return '已匯入 $n 題';
  }

  @override
  String qimpDoneFolders(int n) {
    return '已新增 $n 個章節';
  }

  @override
  String get qimpBack => '回到題庫';

  @override
  String get qimpFieldType => '題型';

  @override
  String get qimpFieldPrompt => '題目';

  @override
  String get qimpFieldOptions => '選項';

  @override
  String get qimpFieldCorrect => '正確答案';

  @override
  String get qimpFieldOther => '開放其他';

  @override
  String get qimpFieldFolder => '章節';

  @override
  String get qimpFieldTags => '標籤';

  @override
  String get qimpFieldFile => '檔案';

  @override
  String get qimpZuvioHint => '從 Zuvio 匯入題目：在各題點選「更多」→「下載數據」，再於此處一次選取所有檔案（最多 200 個，每個 1 MB、合計 20 MB 以內）。支援單選、多選與問答題；學生作答不會匯入。';

  @override
  String qimpFilesPicked(int n) {
    return '已選擇 $n 個檔案';
  }

  @override
  String get qimpBundleSetTitle => '匯入的題目';

  @override
  String qimpSourceRow(String file, int row) {
    return '$file，第 $row 列';
  }

  @override
  String get qimpMixedFiles => '一次選擇多個檔案時，僅支援 .xlsx 或 .csv。QTI 題庫請單獨匯入。';

  @override
  String get qimpFilesTooLarge => '這些檔案合計超過 20 MB，請分批匯入。';

  @override
  String qimpTooManyFiles(int max) {
    return '一次最多選 $max 個檔案，請分批匯入。';
  }

  @override
  String get err_qimport_errUnreadable => '無法讀取這個檔案，請使用 .xlsx 或 UTF-8 的 .csv';

  @override
  String get err_qimport_errNoHeader => '第一列需要「題型」與「題目」欄位，請參考範本';

  @override
  String get err_qimport_errEmpty => '檔案中沒有題目，請確認檔案內容後再試';

  @override
  String get err_qimport_errTooManyRows => '一次最多匯入 200 題，請分成多個檔案';

  @override
  String get err_qimport_errInvalidRows => '部分列有錯誤，未匯入任何題目。請修正後重新選擇檔案。';

  @override
  String get v_activities_validation_allowOther => '「開放其他」設定無效';

  @override
  String get v_activities_validation_allowOtherType => '僅單選題可開放「其他」';

  @override
  String get v_activities_validation_tagRequired => '標籤不可空白';

  @override
  String get v_activities_validation_tagTooLong => '每個標籤最多 30 個字';

  @override
  String get v_activities_validation_tagInvalid => '標籤不可包含換行或控制字元';

  @override
  String get v_activities_validation_tooManyTags => '最多 10 個標籤';

  @override
  String get v_live_validation_otherNotAllowed => '這題沒有開放「其他」';

  @override
  String get v_live_validation_otherText => '請填寫「其他」的內容（200 字內）';

  @override
  String get v_qimport_validation_typeInvalid => '題型需為 single、multi 或 text（單選、多選、問答）';

  @override
  String get v_qimport_validation_promptRequired => '題目不可空白';

  @override
  String get v_qimport_validation_promptTooLong => '題目最多 5000 個字';

  @override
  String get v_qimport_validation_needTwoOptions => '選擇題至少要有 2 個選項';

  @override
  String get v_qimport_validation_tooManyOptions => '最多 20 個選項';

  @override
  String get v_qimport_validation_optionTooLong => '每個選項最多 500 個字';

  @override
  String get v_qimport_validation_textHasOptions => '問答題不可包含選項';

  @override
  String get v_qimport_validation_textHasCorrect => '問答題不可填寫正確答案';

  @override
  String get v_qimport_validation_correctInvalid => '正確答案需為存在的選項編號、字母或選項文字';

  @override
  String get v_qimport_validation_correctAmbiguous => '正確答案的數字同時是另一個選項的文字，無法判斷是第幾個選項；請改用字母（A、B…）或直接填選項文字';

  @override
  String get v_qimport_validation_singleOneCorrect => '單選題僅能有一個正確答案';

  @override
  String get v_qimport_validation_otherInvalid => '「開放其他」請填寫「是」或「否」';

  @override
  String get v_qimport_validation_otherSingleOnly => '僅單選題可開放「其他」';

  @override
  String get v_qimport_validation_folderTooLong => '章節名稱最多 50 個字';

  @override
  String get v_qimport_validation_tooManyTags => '最多 10 個標籤';

  @override
  String get v_qimport_validation_tagTooLong => '每個標籤最多 30 個字';

  @override
  String get v_qimport_validation_fileEmpty => '請選擇檔案';

  @override
  String get v_qimport_validation_status => '匯入狀態需為草稿或可開放作答';

  @override
  String get v_qimport_validation_fileUnreadable => '無法讀取這個檔案，請使用 .xlsx 或 UTF-8 的 .csv';

  @override
  String get v_qimport_validation_fileNotRecognized => '無法辨識為題目檔';

  @override
  String get v_qimport_validation_fileNoQuestions => '檔案中沒有題目';

  @override
  String get v_qimport_validation_fileTooLarge => '檔案超過 1 MB';

  @override
  String liveItemOf(int n, int total) {
    return '第 $n / $total 題';
  }

  @override
  String get liveItemPrev => '上一題';

  @override
  String get liveItemNext => '下一題';

  @override
  String get liveItemAll => '全部';

  @override
  String liveItemAnswered(int n) {
    return '本題 $n 份作答';
  }

  @override
  String get examMonitorTitle => '作答監控';

  @override
  String examMonitorRecordOnly(int seconds) {
    return '離開作答畫面超過 $seconds 秒記為可疑。僅記錄供教師參考，不會自動處置。';
  }

  @override
  String examMonitorAwayNow(int n) {
    return '離開中 $n 人';
  }

  @override
  String examMonitorSuspiciousTotal(int n) {
    return '可疑 $n 次';
  }

  @override
  String examMonitorLeft(String duration) {
    return '離開作答畫面 $duration';
  }

  @override
  String examMonitorMultiDevice(int n) {
    return '在第 $n 台裝置開啟考卷';
  }

  @override
  String get examMonitorSuspicious => '可疑';

  @override
  String get examMonitorEmpty => '目前尚無離開作答畫面或多裝置開啟的紀錄';

  @override
  String get examMonitorSetting => '作答監控（防作弊）';

  @override
  String get examMonitorSettingHint =>
      '預設關閉。開啟後，學生作答前會先看到告知，系統將記錄離開作答畫面、多裝置開啟、裝置類型（僅記錄平台與瀏覽器種類）與監控資料中斷。網頁版另記錄複製、貼上、剪下（不含內容）與視窗失焦；Android 與 iOS App 另記錄分割畫面、截圖與螢幕錄影（依系統支援）；Windows 與 macOS App 另記錄視窗失焦。透過 UniCou 的相機、相簿或檔案視窗上傳作答會記錄次數與時間，不計為離開。網頁版與電腦版 App 無法偵測截圖。紀錄僅供教師參考，不會自動處置。';

  @override
  String get examMonitorSettingLocked => '考卷已開放，無法變更作答監控設定；結束並重設為新一輪後可修改。';

  @override
  String get examMonitorGateTitle => '本考卷開啟作答監控';

  @override
  String get examMonitorGateIntro => '開始作答後，教師可查看以下紀錄：';

  @override
  String get examMonitorGateLeave => '離開作答畫面（切換 App、分頁或視窗）的時間與次數';

  @override
  String get examMonitorGateDevices => '是否在多台裝置開啟同一份考卷';

  @override
  String get examMonitorGateDeviceType => '裝置類型：僅記錄平台與瀏覽器種類（例如「Web · Windows · Chrome」「iOS App」），不記錄裝置型號或完整的瀏覽器資訊';

  @override
  String get examMonitorGateNoAction => '以上紀錄僅供教師參考，不會因此自動交卷或扣分。';

  @override
  String get examMonitorGateAccept => '我已了解，開始作答';

  @override
  String get examMonitorGateClipboard => '網頁版：在作答頁面貼上、複製或剪下的次數（不記錄內容）；貼上本考卷內複製的文字時會另行註明，不列為可疑';

  @override
  String get examMonitorGateBlur => '網頁版：瀏覽器視窗失去焦點的次數與時間長度（僅記錄，不列為可疑）';

  @override
  String get examMonitorGateFullscreen => '網頁版：本次考試要求全螢幕作答。未處於全螢幕時，題目會被遮蔽，計時仍會持續；離開全螢幕及未處於全螢幕的時間會列入紀錄。';

  @override
  String get examMonitorGateDesktop => '電腦版 App：視窗失去焦點的次數與時間長度（僅記錄，不列為可疑）';

  @override
  String get examMonitorGatePicker => '使用 UniCou 的相機、相簿或檔案視窗上傳作答的次數與時間：不視為離開，也不列為可疑；單次超過 2 分鐘時，會記錄為離開或視窗失焦';

  @override
  String get examMonitorFullscreenSetting => '網頁作答時要求全螢幕';

  @override
  String get examMonitorFullscreenSettingHint =>
      '預設關閉，僅適用網頁版。未處於全螢幕時，題目會被遮蔽，計時與答案儲存持續進行，相關時間會列入紀錄。瀏覽器不支援全螢幕（例如 iPhone 的 Safari）或兩次未能進入時，題目仍會正常顯示，並留下紀錄。不適用於 App、Safe Exam Browser 與 Take a Test。';

  @override
  String get sebMonitorTitle => '作答監控';

  @override
  String get sebMonitorHelp => '與考試設定中的「作答監控」為同一設定。僅記錄供教師參考，不會自動處置。';

  @override
  String get sebMonitorLocked => '考卷已開放，無法變更作答監控與全螢幕設定；其他設定仍可儲存。';

  @override
  String get examFullscreenEnter => '進入全螢幕';

  @override
  String get examMonitorSignalPaste => '貼上';

  @override
  String get examMonitorSignalCopy => '複製';

  @override
  String get examMonitorSignalCut => '剪下';

  @override
  String get examMonitorSignalFullscreenExit => '離開全螢幕';

  @override
  String get examMonitorSignalBlur => '視窗失焦';

  @override
  String get examMonitorSignalMultiWindow => '分割畫面';

  @override
  String get examMonitorSignalScreenshot => '截圖';

  @override
  String get examMonitorSignalRecording => '螢幕錄影或投放';

  @override
  String examMonitorSignalCount(String label, int count) {
    return '$label $count 次';
  }

  @override
  String get examMonitorPickerLeave => '在相機或檔案視窗開始';

  @override
  String get examMonitorNotEnabled => '這份考卷沒有開啟作答監控';

  @override
  String get examMonitorStatRoster => '應考人數';

  @override
  String get examMonitorStatNotEntered => '尚未開始';

  @override
  String get examMonitorStatEntered => '已開啟考卷';

  @override
  String get examMonitorStatSuspicious => '可疑動態';

  @override
  String get examMonitorStatSubmitted => '已交卷';

  @override
  String get examMonitorStateNotEntered => '未進入';

  @override
  String get examMonitorStateInProgress => '作答中';

  @override
  String get examMonitorStateSubmitted => '已交卷';

  @override
  String get examMonitorAwayMarker => '離開作答畫面';

  @override
  String get examMonitorClassTitle => '全班學生狀態';

  @override
  String get examMonitorAlerts => '即時警示動態';

  @override
  String get examMonitorOnlySuspicious => '僅顯示可疑';

  @override
  String get examMonitorColState => '狀態';

  @override
  String get examMonitorColDevice => '裝置類型';

  @override
  String get examMonitorDeviceWeb => 'Web';

  @override
  String get examMonitorDeviceIosApp => 'iOS App';

  @override
  String get examMonitorDeviceAndroidApp => 'Android App';

  @override
  String get examMonitorDeviceMacosApp => 'macOS App';

  @override
  String get examMonitorDeviceWindowsApp => 'Windows App';

  @override
  String get examMonitorDeviceUnknown => '—';

  @override
  String get examMonitorDeviceListJoin => '、';

  @override
  String get examMonitorDeviceOsWindows => 'Windows';

  @override
  String get examMonitorDeviceOsMacos => 'macOS';

  @override
  String get examMonitorDeviceOsLinux => 'Linux';

  @override
  String get examMonitorDeviceOsChromeos => 'ChromeOS';

  @override
  String get examMonitorDeviceOsIos => 'iOS';

  @override
  String get examMonitorDeviceOsAndroid => 'Android';

  @override
  String get examMonitorDeviceBrowserChrome => 'Chrome';

  @override
  String get examMonitorDeviceBrowserEdge => 'Edge';

  @override
  String get examMonitorDeviceBrowserFirefox => 'Firefox';

  @override
  String get examMonitorDeviceBrowserSafari => 'Safari';

  @override
  String get examMonitorDeviceBrowserOpera => 'Opera';

  @override
  String get examMonitorDeviceBrowserSamsung => 'Samsung Internet';

  @override
  String get examMonitorRemoved => '已不在課程中';

  @override
  String get examMonitorNoStudents => '沒有符合的學生';

  @override
  String get examMonitorColLeaves => '離開次數';

  @override
  String get examMonitorColSuspicious => '可疑次數';

  @override
  String get examMonitorColAway => '累計離開';

  @override
  String examMonitorDeviceTime(String time) {
    return '裝置時間 $time';
  }

  @override
  String examMonitorLatest(String text) {
    return '最新：$text';
  }

  @override
  String examMonitorTruncated(int n) {
    return '僅顯示最近 $n 則動態';
  }

  @override
  String examMonitorSeconds(int n) {
    return '$n 秒';
  }

  @override
  String examMonitorMinutes(int m, int s) {
    return '$m 分 $s 秒';
  }

  @override
  String get err_exam_errMonitorClosed => '考卷已結束，不再記錄離開作答畫面';

  @override
  String get err_exam_errMonitorOff => '這份考卷沒有開啟作答監控，不會記錄';

  @override
  String get err_exam_errAlreadySubmitted => '此學生已交卷，且本考試不允許修改答案，無法再延長作答時間';

  @override
  String get err_exam_errEverRevealed => '本輪結果曾公布，僅能縮短或刪除個別時段';

  @override
  String get err_exam_errItemNotAssigned => '考卷中包含不屬於你的題目。請重新整理頁面後再交卷。';

  @override
  String get err_exam_errMakeupOpen => '補考進行中，目前無法執行此操作';

  @override
  String get err_exam_errMonitorSubmitted => '已交卷，不再記錄離開作答畫面';

  @override
  String get err_exam_errNotStudent => '對象不是本課程的學生';

  @override
  String get err_exam_errWindowExpired => '考試已結束，無法再延長作答時間。請改為設定補考時段。';

  @override
  String get err_exam_errWindowsPending => '仍有學生的延時或補考尚未結束，請於結束後再公布或重設';

  @override
  String get v_exam_validation_drawGroups => '抽題組設定不正確（代號限小寫英數、- 或 _，最多 16 字，不可重複，最多 20 組）';

  @override
  String get v_exam_validation_drawPick => '每人抽題數須介於 1 與該組題數之間';

  @override
  String get v_exam_validation_drawPoints => '同一抽題組的題目配分必須相同';

  @override
  String get v_exam_validation_drawGroupUnknown => '題目指定的抽題組不存在';

  @override
  String get v_exam_validation_windowExtra => '延長時間不正確（分鐘與倍率擇一，倍率 110%～300%）';

  @override
  String get v_exam_validation_windowMultiplier => '不限時的考卷無法使用倍率延長';

  @override
  String get v_exam_validation_windowRange => '補考時段不正確（結束須晚於開始，最長 3 小時，60 天內）';

  @override
  String get v_exam_validation_windowEmpty => '請設定延長時間或補考時段';

  @override
  String get v_exam_validation_windowReason => '請選擇原因';

  @override
  String get v_exam_validation_windowNote => '備註最多 200 字';

  @override
  String get v_exam_validation_windowUsers => '請選擇 1～200 位不重複的學生';

  @override
  String get v_monitor_validation_events => '作答監控紀錄格式不正確，請更新 App 後再試';

  @override
  String get reminderTitle => '上課前提醒';

  @override
  String get reminderSwitch => '上課前提醒我';

  @override
  String get reminderHelp => '包含自行新增的課程。此設定僅適用於本裝置與目前登入的帳號。';

  @override
  String reminderLead(int minutes) {
    return '$minutes 分鐘';
  }

  @override
  String reminderBody(int minutes, String time) {
    return '$minutes 分鐘後上課（$time）';
  }

  @override
  String reminderBodyAt(int minutes, String time, String location) {
    return '$minutes 分鐘後上課（$time，$location）';
  }

  @override
  String get reminderChannelName => '上課提醒';

  @override
  String get reminderChannelDescription => '每堂課開始前的提醒';

  @override
  String get reminderPermissionDenied => '沒有通知權限，請到系統設定允許 UniCou 傳送通知';

  @override
  String get reminderUnsupported => '上課提醒由手機 App 在裝置上排程，網頁版不支援。請在 iOS 或 Android 的 UniCou App 開啟。';

  @override
  String get pushChannelName => '課程通知';

  @override
  String get pushChannelDescription => '公告、題目開放作答等課程消息';

  @override
  String get notifyPermissionOff => 'UniCou 通知已於系統設定中關閉，即使開啟此處開關也無法接收通知。';

  @override
  String get notifyOpenSettings => '前往系統設定';

  @override
  String get webPushTitle => '瀏覽器通知';

  @override
  String get webPushHelp => '公告、題目開放等通知將傳送至此瀏覽器（包含已安裝的網頁 App）。每個瀏覽器須分別開啟。';

  @override
  String get webPushEnable => '開啟通知';

  @override
  String get webPushOn => '此瀏覽器已開啟通知';

  @override
  String get webPushBlocked => '瀏覽器已封鎖 UniCou 的通知。請在網址列旁的網站設定允許通知，再重新整理頁面。';

  @override
  String get webPushFailed => '無法開啟通知，請稍後再試。';

  @override
  String get calendarFeedTitle => '行事曆訂閱';

  @override
  String get calendarFeedHelp => '產生個人訂閱網址後，可在 Google 日曆、Apple 行事曆或 Outlook 訂閱課表（含自行新增的課程）。課表會顯示為每週重複的活動，並自動更新。';

  @override
  String get calendarFeedEnable => '產生訂閱網址';

  @override
  String get calendarFeedUrl => '訂閱網址';

  @override
  String get calendarFeedCopy => '複製網址';

  @override
  String get calendarFeedSubscribe => '加入行事曆';

  @override
  String get calendarFeedPrivacy => '任何取得此網址的人皆可查看你的課表，請勿公開分享。如網址外流，請重設網址。';

  @override
  String calendarFeedLastFetched(String time) {
    return '行事曆最近讀取：$time';
  }

  @override
  String get calendarFeedAssignments => '包含作業截止日';

  @override
  String get calendarFeedUrlHidden => '基於安全考量，訂閱網址僅於產生或重設時顯示一次，已加入行事曆的訂閱可繼續使用。如需再次取得網址，請點選「重設網址」；重設後須重新訂閱。';

  @override
  String get calendarFeedReset => '重設網址';

  @override
  String get calendarFeedResetConfirm => '重設後，原網址將立即失效，已訂閱的行事曆須以新網址重新訂閱。確定要重設嗎？';

  @override
  String get calendarFeedDisable => '停用訂閱';

  @override
  String get calendarFeedDisableConfirm => '停用後，網址將失效，行事曆不再更新。之後可重新產生網址。確定要停用嗎？';

  @override
  String get calendarFeedOpenFailed => '找不到可以開啟的行事曆 App，請複製網址後在行事曆中手動訂閱';

  @override
  String get err_calendar_errFeedNotFound => '行事曆訂閱網址無效或已停用，請重新產生訂閱網址';

  @override
  String get gradingSourceAuto => '自動';

  @override
  String get gradingSourceManual => '人工';

  @override
  String get examKeyLabel => '正確答案（選填）';

  @override
  String get examKeyHint => '每行輸入一個可接受的答案。不分大小寫，忽略前後空白，中間空白須完全相同。留空則由教師人工批改。';

  @override
  String get examKeyEdit => '設定正確答案';

  @override
  String get examKeyNone => '未設正確答案：人工批改';

  @override
  String examKeyShown(String answers) {
    return '正確答案：$answers';
  }

  @override
  String get examKeyRegradeNote => '儲存後將重新計算本輪所有自動計分的答案，人工評分不受影響。';

  @override
  String examKeySaved(int regraded, int kept) {
    return '已重算 $regraded 筆，保留 $kept 筆人工分數';
  }

  @override
  String get err_exam_errKeyWhileOpen => '考試開放期間無法修改正確答案。請於考試結束後修改，系統將自動重新計算分數。';

  @override
  String get v_exam_validation_keyText => '正確答案格式不正確';

  @override
  String get v_exam_validation_keyTooLong => '正確答案長度超過上限，請縮短後再試';

  @override
  String get v_exam_validation_keyTextOnly => '僅文字作答的問答題可設定正確答案';

  @override
  String get v_exam_validation_keyTooManyAnswers => '可接受答案最多 20 個';

  @override
  String get v_exam_validation_keyExamOnly => '僅計分考卷的問答題可設定正確答案';

  @override
  String get v_exam_validation_titleRequired => '請輸入考卷標題';

  @override
  String get pickTitle => '從其他課程加入題目';

  @override
  String get pickSourceHint => '僅列出同一學校中，你擔任教師或助教的課程（包含已封存課程）';

  @override
  String get pickSourceArchived => '已封存';

  @override
  String get pickNoSources => '沒有可挑題的課程：需要是同一學校、你擔任教師或助教的其他課程';

  @override
  String get pickAllFolders => '全部章節';

  @override
  String get pickSearch => '搜尋題目或標籤';

  @override
  String pickItemCount(int n) {
    return '$n 題';
  }

  @override
  String get pickHasPictures => '含圖片（會複製到本課程）';

  @override
  String pickAdd(int n) {
    return '加入 $n 題';
  }

  @override
  String get err_courses_errCrossSchool => '僅能從同一學校的課程複製題目';

  @override
  String get v_courses_validation_pickItemNotFound => '有題目已不存在，請重新選擇';

  @override
  String get v_courses_validation_pickSameCourse => '請選擇其他課程';

  @override
  String get v_courses_validation_copyTooManyFiles => '一次複製的圖片與詳解檔過多（最多 100 個），請分次加入';

  @override
  String get v_courses_validation_copyFilesTooLarge => '一次複製的圖片與詳解檔過大（最多 200 MB），請分次加入';

  @override
  String get notifyExamMakeup => '我的考卷補考開始';

  @override
  String appUpdateMinVersion(String version) {
    return '最低版本：$version';
  }

  @override
  String get appUpdateLater => '稍後';

  @override
  String get appUpdateReload => '重新整理';

  @override
  String get updateNow => '更新';

  @override
  String get updateNeededTitle => '請更新 UniCou';

  @override
  String get updateNeededMessage => '目前版本不支援此頁面，請更新 UniCou。';

  @override
  String get updateNeededWebMessage => '目前版本不支援此頁面，請重新整理。';

  @override
  String get updateNeededHint => '更新後仍看到這個畫面，表示連結可能有誤。';

  @override
  String get updateGoHome => '回首頁';

  @override
  String get updateRequiredMessage => '這個版本已停止支援，請更新 UniCou。';

  @override
  String get updateRequiredWebMessage => '這個版本已停止支援，請重新整理。';

  @override
  String get updateContinue => '暫時繼續使用';

  @override
  String get updateReady => '新版本已下載完成';

  @override
  String updateAvailable(String version) {
    return '有新版本 $version';
  }

  @override
  String get updateRestart => '重新啟動';

  @override
  String get actKindNeedsUpdate => '這是新類型的活動，請更新 App（網頁版重新整理）後再開啟。';

  @override
  String get examMakeupTag => '補考時段';

  @override
  String examExtraIncluded(int minutes) {
    return '含延長 $minutes 分鐘';
  }

  @override
  String examExtraAfterEnd(int minutes) {
    return '教師結束作答後，你仍有 $minutes 分鐘作答時間';
  }

  @override
  String get examMakeupTitle => '補考時段';

  @override
  String examMakeupStartsAt(String time) {
    return '補考開始時間：$time';
  }

  @override
  String get examMakeupHint => '時間到會自動開放作答，屆時再開啟這份考卷即可。';

  @override
  String get examTimeUpTitle => '作答時間已結束';

  @override
  String get examTimeUpNotHandedIn => '你未於作答時間內交卷。結果公布後可在此查看。';

  @override
  String get examWindowsTitle => '個別時段';

  @override
  String get examMonitorOnlyMakeup => '僅顯示補考中';

  @override
  String get examMonitorStatWindowsActive => '延時／補考中';

  @override
  String get examMonitorStatWindowsPending => '待補考';

  @override
  String get examMonitorCapped => '已達紀錄上限，之後的離開不再記錄';

  @override
  String get examWindowStateExtended => '延時中';

  @override
  String get examWindowStateMakeup => '補考中';

  @override
  String get examWindowStatePending => '待補考';

  @override
  String get examDrawGroups => '抽題組';

  @override
  String get examDrawGroupsHint => '系統從同組題目中為每位學生隨機抽題，題目不同但總分相同。同組題目的配分必須相同；考卷開放後無法變更。';

  @override
  String get examDrawGroupTitle => '組名（僅教師與助教可見）';

  @override
  String examDrawGroupDefaultName(int n) {
    return '抽題組 $n';
  }

  @override
  String get examDrawGroupRemove => '刪除抽題組';

  @override
  String get examDrawGroupPick => '每人抽';

  @override
  String get examDrawGroupFewer => '少抽一題';

  @override
  String get examDrawGroupMore => '多抽一題';

  @override
  String examDrawGroupSummary(int pick, int count, String points) {
    return '抽 $pick／$count 題 · 每題 $points 分';
  }

  @override
  String examDrawGroupSummaryNoPoints(int pick, int count) {
    return '抽 $pick／$count 題';
  }

  @override
  String get examDrawGroupEmpty => '這組尚無題目：請在題目中選擇這個抽題組';

  @override
  String get examDrawGroupWhole => '抽題數等於整組題數，每位學生都會取得該組的所有題目';

  @override
  String get examDrawGroupMixed => '這組的題型不同，抽到的題目難度可能有差異';

  @override
  String get examDrawGroupAdd => '新增抽題組';

  @override
  String get examItemDrawGroup => '抽題組';

  @override
  String get examItemFixed => '固定題（所有學生皆作答）';

  @override
  String examPerStudent(int count, String points) {
    return '每人 $count 題、總分 $points 分';
  }

  @override
  String get examWindowsHint => '為個別學生延長作答時間或安排補考時段。僅適用於本輪；清除紀錄後須重新設定。';

  @override
  String get examWindowsEmpty => '尚無個別時段';

  @override
  String get examWindowsAdd => '新增個別時段';

  @override
  String get examWindowEdit => '編輯個別時段';

  @override
  String get examWindowDelete => '刪除個別時段';

  @override
  String examWindowDeleteConfirm(String name) {
    return '確定要刪除 $name 的個別時段嗎？';
  }

  @override
  String get examWindowSaved => '已儲存個別時段';

  @override
  String get examWindowDeleted => '已刪除個別時段';

  @override
  String get examWindowStudents => '學生';

  @override
  String get examWindowSearch => '搜尋姓名、學號或 Email';

  @override
  String examWindowSelected(int count) {
    return '已選 $count 位';
  }

  @override
  String get examWindowNoStudents => '請至少選一位學生';

  @override
  String get examWindowBulkOverwrite => '一次設定多位學生時，會取代他們原有的個別時段。';

  @override
  String get examWindowHasOne => '已有個別時段';

  @override
  String get examWindowExtra => '延長時間';

  @override
  String get examWindowExtraNone => '不延長';

  @override
  String get examWindowExtraMinutes => '分鐘';

  @override
  String get examWindowExtraMultiplier => '倍率';

  @override
  String get examWindowMinutes => '延長分鐘數（1～180）';

  @override
  String get examWindowMultiplierLabel => '作答時間倍率 %（110～300，5 的倍數）';

  @override
  String get examWindowMinutesInvalid => '請輸入 1～180 的整數';

  @override
  String get examWindowMultiplierInvalid => '請輸入 110～300 之間 5 的倍數';

  @override
  String get examWindowMakeup => '安排補考時段';

  @override
  String get examWindowMakeupLength => '補考長度（分鐘，最多 180）';

  @override
  String get examWindowReason => '原因';

  @override
  String get examWindowReasonAccommodation => '特殊需求';

  @override
  String get examWindowReasonLeave => '請假';

  @override
  String get examWindowReasonOther => '其他';

  @override
  String get examWindowNote => '備註（僅教師與助教可見，最多 200 字）';

  @override
  String get examWindowEmptyInput => '請設定延長時間或補考時段';

  @override
  String get examWindowMakeupOpenHint => '補考進行中：現在新增的延長時間不適用於本次補考，補考學生僅適用補考時段。';

  @override
  String examWindowExtraText(int minutes) {
    return '延長 $minutes 分鐘';
  }

  @override
  String examWindowMultiplierText(int pct) {
    return '時間 ×$pct%';
  }

  @override
  String examWindowMakeupText(String range) {
    return '補考 $range';
  }

  @override
  String examWindowEndsAt(String time) {
    return '到 $time';
  }

  @override
  String get examWindowInactive => '已不在課程中';

  @override
  String get examWindowStateClass => '班級時段';

  @override
  String get examWindowStateEnded => '已結束';

  @override
  String get examWindowsNamesTitle => '無法完成';

  @override
  String examWindowsLatestEnd(String time) {
    return '最晚的時段在 $time 結束。';
  }

  @override
  String get examStopTitle => '結束考試';

  @override
  String get examStopConfirm => '結束後，所有學生將立即停止作答，畫面上的答案會自動交卷。確定要結束嗎？';

  @override
  String get formCheckFields => '尚未儲存，請修正標示的欄位';

  @override
  String get attMinutesRequired => '請輸入分鐘數';

  @override
  String get examStopExtended => '以下學生有延長時間。結束班級時段後，仍可繼續作答至各自的結束時間：';

  @override
  String get examStopClassPeriod => '結束班級時段';

  @override
  String get examStopEveryone => '全部結束';

  @override
  String get examStopEveryoneConfirm => '延時中的學生也將立即結束作答，未交卷者將以目前內容交卷。確定要結束所有學生的作答嗎？';

  @override
  String get examStopForceOnly => '班級時段已結束，仍有學生於延長時間作答。是否立即結束所有學生的作答？';

  @override
  String get examResetWindowsTitle => '仍有個別時段未結束';

  @override
  String get examResetWindows => '以下學生的延時或補考尚未結束。仍要清除紀錄嗎？';

  @override
  String get examRevealPendingTitle => '尚無法公布結果';

  @override
  String get examRevealPending => '以下學生的延時或補考尚未結束，結束後才能公布結果：';

  @override
  String examConsoleExtended(int count) {
    return '延時中 $count';
  }

  @override
  String examConsoleMakeup(int count) {
    return '補考中 $count';
  }

  @override
  String examConsolePending(int count) {
    return '未結束時段 $count';
  }

  @override
  String get examProjectorPending => '部分學生仍在延時或補考，暫不顯示結果';

  @override
  String examStatsDrawn(int answered, int drawn) {
    return '$answered 份作答／抽到 $drawn 人';
  }

  @override
  String examStatsPendingWindows(int count) {
    return '仍有 $count 位學生的延時或補考尚未結束';
  }

  @override
  String get teacherApplyTitle => '成為教師';

  @override
  String get teacherApplyHint => '啟用教師身分後，可建立與管理課程';

  @override
  String get teacherApplySchool => '任教學校';

  @override
  String get teacherApplySchoolNotListed => '不在清單中';

  @override
  String get teacherApplySchoolNotListedHint => '學校不在清單中時，由平台管理者審核';

  @override
  String get teacherApplySchoolRequired => '請選擇學校，或選「不在清單中」';

  @override
  String get teacherApplySubmit => '送出申請';

  @override
  String get teacherApplySubmitted => '已送出教師申請，請等候審核';

  @override
  String get teacherApplyApproved => '教師身分已啟用，現在可建立課程';

  @override
  String get teacherApplyPendingTitle => '教師申請審核中';

  @override
  String get teacherApplyPendingBody => '審核通過後即可開課，結果會以推播通知';

  @override
  String get teacherApplyRejectedTitle => '教師申請未通過';

  @override
  String get teacherApplyRejectedBody => '可以依理由修改後重新申請';

  @override
  String get teacherApplyReapply => '修改後重新申請';

  @override
  String get teacherApplyWithdraw => '撤回申請';

  @override
  String get teacherApplyWithdrawConfirm => '撤回後可以再重新申請。確定要撤回這筆教師申請嗎？';

  @override
  String get teacherApplyWithdrawn => '已撤回教師申請';

  @override
  String get teacherApplyView => '查看';

  @override
  String get teacherInviteInvited => '受邀';

  @override
  String get err_users_errTeacherInviteInvalid => '此邀請連結無效，可能已結束或過期';

  @override
  String get err_users_errTeacherInviteOtherSchool => '你的學校帳號屬於另一所學校，無法使用此邀請';

  @override
  String get teacherApplyNoSchool => '未選學校（平台審核）';

  @override
  String get welcomeTitle => '歡迎使用 UniCou';

  @override
  String get welcomeBody => '課堂上的點名、作答與作業，都在同一個地方。';

  @override
  String get welcomeIAmTeacher => '我是教師';

  @override
  String get welcomeContinue => '開始使用';

  @override
  String get welcomeNext => '下一步';

  @override
  String welcomeProgress(int step, int total) {
    return '第 $step 步，共 $total 步';
  }

  @override
  String get welcomeDemoCheckedIn => '簽到成功';

  @override
  String get welcomeDemoCourseA => '統計學';

  @override
  String get welcomeDemoCourseB => '英文寫作';

  @override
  String get welcomeDemoCourseC => '普通物理';

  @override
  String get welcomeDemoWork => '習題 3-2';

  @override
  String get welcomeDemoDue => '明天 23:59 截止';

  @override
  String welcomeDemoNext(String course) {
    return '下一節：$course';
  }

  @override
  String get welcomeDemoRoom => '理學院 201';

  @override
  String welcomeDemoAnswered(int count) {
    return '$count 人已作答';
  }

  @override
  String get welcomeDemoNow => '現在';

  @override
  String get welcomeDemoHourAgo => '1 小時前';

  @override
  String get welcomeDemoAnnouncement => '新公告：下週改到線上上課';

  @override
  String get welcomeDemoGrades => '期中考成績已公布';

  @override
  String get welcomeNotifyTitle => '課程通知';

  @override
  String get welcomeNotifyBody => '公告、題目開放作答、作業快到期和成績公布時通知你。';

  @override
  String get welcomeNotifyEnable => '開啟通知';

  @override
  String get welcomeNotifyLater => '稍後再說';

  @override
  String get welcomeNotifyLaterWeb => '之後可在「帳號 › 通知」開啟。';

  @override
  String get welcomeNotifyLaterSystem => '之後可在系統設定中開啟。';

  @override
  String get welcomeNotifyBlocked => 'UniCou 的通知目前是關閉的，可到系統設定中開啟。';

  @override
  String get welcomeRoleTitle => '你是學生還是教師？';

  @override
  String get welcomeStudentTitle => '我是學生';

  @override
  String get welcomeStudentBody => '加入課程、簽到、作答與繳交作業';

  @override
  String get welcomeTeacherBody => '建立課程、點名、出題與評分';

  @override
  String teacherConsequences(int days, int notice) {
    return '啟用後可建立與管理課程，其他人會看到你是教師。若 $days 天內沒有建立任何課程，帳號會改回學生身分，改回前 $notice 天會通知你。';
  }

  @override
  String get teacherConfirmTick => '我確實是教師';

  @override
  String get notifyTeacherApplication => '教師申請結果';

  @override
  String teacherApplySentAt(String date) {
    return '$date 送出';
  }

  @override
  String teacherApplyReviewedAt(String date) {
    return '$date 審核';
  }

  @override
  String teacherApplyReason(String reason) {
    return '退回理由：$reason';
  }

  @override
  String get sebTitle => '考試防護設定';

  @override
  String get sebManage => '考試防護設定';

  @override
  String get sebIntro => '設定本次考試採用的考試防護。這些機制可提高作弊難度並留下紀錄供查核，但無法完全防止作弊；重要考試仍需現場監考。設定僅適用於本份考卷。';

  @override
  String get secLevelLabel => '安全等級';

  @override
  String get secLevelOff => '關閉';

  @override
  String get secLevelStandard => '標準';

  @override
  String get secLevelFull => '完整';

  @override
  String get secLevelStrict => '嚴格';

  @override
  String get secLevelOffHelp => '不限制考生作答時使用的瀏覽器或裝置環境。';

  @override
  String get secLevelStandardHelp =>
      '使用 UniCou 內建的作答監控，適用於網頁版與各平台 App，無須安裝其他程式。記錄離開作答畫面、多裝置開啟與監控資料中斷；網頁版另記錄複製貼上與視窗失焦，Android 與 iOS App 另記錄分割畫面、截圖與錄影（依系統支援），電腦版 App 另記錄視窗失焦。供教師事後查閱，不會自動處置。無法防範使用第二台裝置或以手機拍攝螢幕。';

  @override
  String get secLevelFullHelp =>
      '要求考生使用 Safe Exam Browser 或 Windows Take a Test 作答。未附相符金鑰的請求會被拒絕並留下紀錄。金鑰仍可能遭偽造，因此僅能提高作弊難度，無法完全防止。同時保留作答監控，並停用拼字檢查與文字建議等輔助功能。';

  @override
  String get secLevelStrictHelp => '在完整等級之上，進一步停用結束程式、上一頁與下一頁、重新整理，每次啟動清除 Cookie，並要求全螢幕。僅適用於 Safe Exam Browser。';

  @override
  String get secPresetNote => '所選等級會套用對應的預設設定，細項仍可於下方調整。';

  @override
  String get secTitle => '安全機制';

  @override
  String get secMethodSeb => 'Safe Exam Browser';

  @override
  String get secMethodTat => 'Windows Take a Test';

  @override
  String get secSebHelp =>
      '考生須以 Safe Exam Browser（SEB）開啟考試，並須事先安裝。系統會檢查每個請求附帶的設定金鑰，拒絕未附或不符的請求並留下紀錄。金鑰由考生電腦計算，仍可能在一般瀏覽器中偽造，因此無法保證考生確實在 SEB 內作答。從 UniCou 點選「以 SEB 開啟」會自動登入。';

  @override
  String get secTatHelp =>
      '考生須以 Windows 內建的 Take a Test 開啟考試，僅適用於 Windows。伺服器無法驗證其鎖定狀態，僅能採計頁面自行回報的結果，故屬於提醒與紀錄性質，不具強制效力。需要伺服器端驗證時，請選用 Safe Exam Browser。';

  @override
  String get sebVerifyLabel => '驗證方式';

  @override
  String get sebVerifyConfigKey => '設定金鑰';

  @override
  String get sebVerifyBek => '瀏覽器考試金鑰';

  @override
  String get sebVerifyEither => '任一個符合';

  @override
  String get sebVerifyBoth => '兩個都要符合（高風險考試）';

  @override
  String get sebVerifyBothHelp => '適用於高風險考試。此模式的設定檔無法自動登入，學生須在 SEB 中輸入考試登入碼（可由其他已登入的裝置，或於開啟 SEB 前從考試頁面取得）。一般考試建議使用「設定金鑰」。';

  @override
  String get sebConfigKeyLabel => '設定金鑰（依下方設定自動產生）';

  @override
  String get sebBekLabel => '瀏覽器考試金鑰';

  @override
  String get sebBekHelp => '從 SEB Config Tool 複製，一行一個。不同系統與版本各有一個金鑰。';

  @override
  String get sebBekInvalid => '每個金鑰須為 64 個十六進位字元，請修正後再試';

  @override
  String get sebBekNeeded => '此驗證方式至少須填入一個瀏覽器考試金鑰';

  @override
  String get sebFeaturesTitle => 'SEB 功能';

  @override
  String get sebFeatureDefault => '預設';

  @override
  String get sebFeatureOn => '開啟';

  @override
  String get sebFeatureOff => '關閉';

  @override
  String get sebOptAllowQuit => '允許學生結束 SEB';

  @override
  String get sebOptSpellcheck => '拼字檢查';

  @override
  String get sebOptBackForward => '上一頁與下一頁';

  @override
  String get sebOptReload => '重新整理';

  @override
  String get sebOptTaskbar => '顯示工作列';

  @override
  String get sebOptAudio => '音量控制';

  @override
  String get sebOptClearCookies => '每次啟動清除 Cookie';

  @override
  String get sebHostsLabel => '允許連線的其他網站';

  @override
  String get sebHostsHelp => '一行一個網域，例如單一登入用的 accounts.google.com。本站已自動允許。';

  @override
  String get sebProgramsTitle => '應用程式限制';

  @override
  String get sebProgramsHelp => '限制考生在考試期間可以執行的程式，僅適用於 Safe Exam Browser。名單會加入範本原有的名單，不會取代。';

  @override
  String get sebProhibitedLabel => '禁止執行的程式（黑名單）';

  @override
  String get sebProhibitedHelp => '一行一個。Windows 填執行檔名稱，例如 TeamViewer.exe；macOS 填程式識別碼（如 com.example.App）或程序名稱。SEB 偵測到時會要求關閉。';

  @override
  String get sebPermittedLabel => '允許並行的程式（白名單）';

  @override
  String get sebPermittedHelp => '一行一個，格式同上，例如 calc.exe。僅供考試中需要使用的程式，例如計算機。';

  @override
  String get sebQuitPasswordLabel => '結束密碼';

  @override
  String get sebQuitPasswordSet => '已設定。留空表示不變。';

  @override
  String get sebQuitPasswordClear => '移除結束密碼';

  @override
  String get sebTemplateTitle => '設定檔範本';

  @override
  String get sebTemplateHelp => '上傳 SEB Config Tool 匯出的 .seb 當作基礎，沒有在這裡設定的項目沿用範本。';

  @override
  String get sebTemplateUpload => '上傳 .seb';

  @override
  String get sebTemplateRemove => '移除範本';

  @override
  String get sebTemplatePresent => '已使用範本';

  @override
  String get sebTemplateAsIs => '直接使用範本，不套用上方的選項';

  @override
  String get sebTemplatePasswordTitle => '這個設定檔有密碼';

  @override
  String get sebTemplatePasswordLabel => '設定檔密碼';

  @override
  String get sebTemplateBad => '這不是有效的 SEB 設定檔';

  @override
  String get sebTemplateWrongPassword => '密碼不正確';

  @override
  String get sebTemplateUnsupported => '不支援以憑證加密的設定檔';

  @override
  String get sebSave => '儲存';

  @override
  String get sebSaved => '已儲存';

  @override
  String get sebDownload => '下載 .seb 設定檔';

  @override
  String get sebDownloadHint => '此共用設定檔僅供教師與助教測試，學生無法使用。學生請從考試頁面的按鈕開啟個人設定檔。';

  @override
  String get sebEventsTitle => '封鎖紀錄';

  @override
  String get sebEventsEmpty => '目前沒有紀錄';

  @override
  String get sebEventRequired => '沒有使用 SEB';

  @override
  String get sebEventInvalid => 'SEB 設定不符';

  @override
  String get sebEventEnforced => '已封鎖';

  @override
  String get sebEventRecorded => '僅記錄';

  @override
  String get sebEventNetwork => '不在考場網路範圍內';

  @override
  String get sebEventNonce => '缺少或過期的短效驗證值（可能是複製或重送的請求）';

  @override
  String get sebEventUserAgent => '金鑰正確，但瀏覽器未識別為 SEB（金鑰可能遭複製至一般瀏覽器）';

  @override
  String get sebPassConfigKey => '首次通過：用 Config Key 進入';

  @override
  String get sebPassBek => '首次通過：用 Browser Exam Key 進入';

  @override
  String get sebPassBoth => '首次通過：用 Config Key 與 Browser Exam Key 進入';

  @override
  String get sebPassTat => '首次通過：用 Take a Test 進入（網頁自行回報）';

  @override
  String get sebLiveSyncFailed => '設定已儲存，但尚未同步至進行中的考試，學生的即時頁面暫時不會顯示題目。請再次點選「儲存」。';

  @override
  String get secExtraTitle => '額外限制（選用）';

  @override
  String get secIpAllowLabel => '僅允許這些網路（CIDR）';

  @override
  String get secIpAllowHelp => '每行輸入一個，例如 10.0.0.0/8 或 2001:db8::/32。留空表示不限制。僅檢查需要考試防護的學生請求，不記錄 IP 位址。';

  @override
  String get secIpAllowInvalid => '有一行不是有效的網路範圍（例如 10.0.0.0/8）';

  @override
  String get sebStrictNonce => '每個請求皆須附帶近期的驗證值';

  @override
  String get sebStrictNonceHelp => '拒絕固定值或逾時重送的 SEB 標頭（例如以瀏覽器擴充套件偽造）。驗證值約一分鐘內有效，期間仍可能被重送。此功能尚未以 SEB 完整測試，正式考試前請先自行試考。';

  @override
  String get sebStrictNonceTatOff => '允許使用 Take a Test 時無法啟用，因為 Take a Test 無法附帶驗證值。';

  @override
  String sebTemplateStartWarn(String url) {
    return '此範本的起始網址不是本次考試的頁面（$url），學生開啟後須自行從課程進入考試。建議將起始網址改為考試頁面，或取消「直接使用範本」。';
  }

  @override
  String get sebGateOutsideNetwork => '目前未連線至考場網路。請連線後點選「重新檢查」。';

  @override
  String get sebExemptTitle => '豁免名單';

  @override
  String get sebExemptHelp => '名單內的學生不受考試防護限制，例如補考，或無法安裝所需程式的學生。';

  @override
  String get sebExemptAdd => '新增豁免';

  @override
  String get sebExemptRemove => '移除豁免';

  @override
  String get sebExemptNone => '沒有學生可以新增';

  @override
  String get sebGateTitle => '這份考試需要 Safe Exam Browser';

  @override
  String get sebGateBody => '請先安裝 SEB，再用下方按鈕開啟考試。';

  @override
  String get sebOpenInSeb => '以 SEB 開啟';

  @override
  String get sebGetSeb => '下載 SEB';

  @override
  String get sebGateDownload => '下載設定檔';

  @override
  String get sebGateRecheck => '重新檢查';

  @override
  String get sebLaunchFailed => '無法開啟 SEB，請確認已安裝，或改為下載設定檔後用 SEB 開啟。';

  @override
  String get examSessionEndedTitle => '考試已結束';

  @override
  String get examSessionEndedBody => '本次考試的專用登入已失效，請離開 SEB（Safe Exam Browser）。若使用 Take a Test，請依畫面指示結束。';

  @override
  String get examSessionQuit => '離開 SEB';

  @override
  String get examSessionNoPending => '此裝置沒有待傳送的交卷紀錄。';

  @override
  String get examSessionToLogin => '回到登入畫面';

  @override
  String get examCodeTitle => '輸入考試登入碼';

  @override
  String get examCodeBody => '請於已登入 UniCou 的手機或其他裝置上開啟本考試，點選「取得考試登入碼」，並於 5 分鐘內在此輸入 8 位登入碼。';

  @override
  String get examCodeLabel => '考試登入碼';

  @override
  String get examCodeWrong => '登入碼錯誤或已過期，請重新取得';

  @override
  String get examCodeSubmit => '登入考試';

  @override
  String get examCodeUseAccount => '改用帳號登入';

  @override
  String get examShortCodeGet => '取得考試登入碼';

  @override
  String get examShortCodeTitle => '考試登入碼';

  @override
  String examShortCodeHelp(int minutes) {
    return '在 SEB 或 Take a Test 的考試畫面輸入此登入碼即可登入。$minutes 分鐘內有效，僅能使用一次，且僅能作答本次考試。';
  }

  @override
  String get examShortCodeDone => '完成';

  @override
  String get tatTitle => 'Take a Test 選項';

  @override
  String get tatTextSuggestions => '文字建議';

  @override
  String get tatPrinting => '允許列印';

  @override
  String get tatScreenCapture => '允許螢幕擷取';

  @override
  String get tatLink => '連結（可供測試）';

  @override
  String get tatOpen => '以 Take a Test 開啟';

  @override
  String get tatGateBody => '請用下方按鈕在 Take a Test 開啟考試。';

  @override
  String get tatLaunchFailed => '無法開啟 Take a Test。此功能僅支援 Windows。';

  @override
  String get tatEventRequired => '沒有使用 Take a Test';

  @override
  String get tatEventInsecure => 'Take a Test 回報環境未鎖定';

  @override
  String get tatGateTitle => '這份考試需要 Take a Test';

  @override
  String get secGateTitle => '這份考試需要在電腦上作答';

  @override
  String get secGateNeedComputer => '此裝置無法開啟這份考試，請改用 Windows 或 Mac 電腦。';

  @override
  String get deferredLoadingSecurity => '正在載入考試防護…';

  @override
  String get secMethodEither => 'SEB 或 Take a Test（學生任選）';

  @override
  String get secEitherHelp =>
      '學生可選用 Safe Exam Browser 或 Windows Take a Test，通過任一項即可作答。整體防護強度等同 Take a Test：其狀態由頁面自行回報，一般瀏覽器可能偽造。嚴格等級的額外限制僅適用於 SEB。';

  @override
  String get tatGateNeedWindows => '此裝置無法開啟這份考試，請改用 Windows 電腦。';

  @override
  String get secGateNeedWindowsTitle => '這份考試需要使用 Windows 電腦';

  @override
  String examProtectionLabel(String level) {
    return '考試防護：$level';
  }

  @override
  String get examProtectionHelp => '考試防護說明';

  @override
  String get examProtectionFull => '這份考試需在鎖定的考試環境中作答。';

  @override
  String get examProtectionRecords => '作答期間，教師可查看以下紀錄：';

  @override
  String get examProtectionOk => '關閉';

  @override
  String get sebQuitPasswordWarn => '設定檔僅儲存此密碼未加鹽的 SHA-256 雜湊值（SEB 格式），取得檔案者可進行離線猜測。請勿使用已於其他服務使用的密碼。';

  @override
  String get sebTemplateEncryptionNotKept => '範本的密碼加密不會套用至學生的設定檔。如需加密，請在「額外限制（選用）」設定監考密碼。';

  @override
  String get sebOptOpenBook => '開書考：允許在 SEB 中查看課程公告';

  @override
  String get sebOptOpenBookHelp => '預設僅能停留在考試頁面。開啟後，學生可在 SEB 中開啟本課程的公告與附件（課程教材）。';

  @override
  String get sebOptNarrowFilter => '僅允許考試需要的網址';

  @override
  String get sebOptNarrowFilterHelp =>
      '預設允許本站所有網址。開啟後，僅允許考試頁面、登入、本站 API、App 檔案（開書考另含課程公告）與上方允許的其他網站。此功能尚未以實機 SEB 驗證，使用前請先在 Windows 與 macOS 的 SEB 自行試考。';

  @override
  String get sebProctorPasswordLabel => '監考密碼（加密設定檔）';

  @override
  String get sebProctorPasswordHelp => '設定後，所有 .seb 設定檔皆以此密碼加密，學生開啟時須由監考人員輸入密碼。限英文字母、數字與一般符號，至少 4 個字元。';

  @override
  String get sebProctorPasswordSet => '已設定。留空表示不變。';

  @override
  String get sebProctorPasswordClear => '移除監考密碼';

  @override
  String get sebProctorPasswordInvalid => '請用至少 4 個英文字母、數字或一般符號';

  @override
  String get sebLeaveTitle => '離開 Safe Exam Browser？';

  @override
  String get sebLeaveBody => 'SEB 中僅能使用本次考試。離開後將結束 SEB；如需繼續作答，須從考試頁面重新以 SEB 開啟。';

  @override
  String get sebLeaveConfirm => '離開 SEB';

  @override
  String get sebLeavePageTitle => '結束 Safe Exam Browser';

  @override
  String get sebLeavePageBody => '請直接關閉 Safe Exam Browser。如果 SEB 要求結束密碼，請向監考人員詢問。';

  @override
  String get sebLeaveBackToExam => '回到考試';

  @override
  String get sebOpenBookMaterials => '課程教材';

  @override
  String get examPageTitle => '考試';

  @override
  String get liveExamInProgress => '考試進行中';

  @override
  String get liveExamOpen => '進入考試';

  @override
  String get liveReconnecting => '即時連線中斷，正在重新連線…';

  @override
  String get liveRetry => '重試';

  @override
  String get examsToday => '今天的考試';

  @override
  String get examsView => '查看';

  @override
  String get examsTitle => '考試';

  @override
  String get examsEmpty => '目前沒有考試';

  @override
  String get errorGoSignIn => '前往登入';

  @override
  String get drawCountDecrease => '減少抽取數量';

  @override
  String get drawCountIncrease => '增加抽取數量';

  @override
  String get projectorReconnecting => '重新連線中…';

  @override
  String get projectorDisconnected => '連線已中斷';

  @override
  String get projectorRefreshFailed => '更新失敗，稍後重試';

  @override
  String projectorLastUpdated(String time) {
    return '最後更新 $time';
  }

  @override
  String get peerProjectorResultsLater => '評分進行中，名次與分數於結束後公布';

  @override
  String peerProjectorMember(int n) {
    return '成員 $n';
  }

  @override
  String get liveProjectorWaiting => '等待作答…';

  @override
  String get liveProjectorWaitingHint => '請以手機或電腦開啟 UniCou，進入本課程作答';

  @override
  String get actUnsavedTitle => '有未儲存的變更';

  @override
  String get actUnsavedMessage => '離開後，此題尚未儲存的內容將會遺失。確定要離開嗎？';

  @override
  String get unsavedChangesMessage => '離開後，尚未儲存的內容將會遺失。確定要離開嗎？';

  @override
  String get actDiscard => '放棄變更';

  @override
  String get feedbackResetConfirm => '重新統計將清除目前所有學生的回饋，且無法復原。確定要重新統計嗎？';

  @override
  String get liveStopConfirmTitle => '結束作答？';

  @override
  String get liveStopConfirmMessage => '結束後，學生將無法繼續作答。';

  @override
  String get liveStopDone => '已結束作答';

  @override
  String get liveStopUndo => '復原（重新開放）';

  @override
  String get liveAttendanceRunning => '點名進行中';

  @override
  String get liveGoAttendance => '前往點名';

  @override
  String get projectorTimeUp => '時間到';

  @override
  String get projectorFullscreen => '全螢幕';

  @override
  String get projectorHintStep => '空白鍵、→、PageDown：下一步；←、PageUp：上一步';

  @override
  String get projectorHintScroll => '空白鍵、→、PageDown：往下；←、PageUp：往上';

  @override
  String get projectorHintFullscreen => 'F 全螢幕';

  @override
  String get projectorHintExit => 'Esc 退出';

  @override
  String get projectorHintLandscape => '橫向擺放可顯示更多內容';

  @override
  String get projectorScanToJoin => '掃描 QR code 加入課程，將自動填入加課碼';

  @override
  String get projectorScanToCheckIn => '掃描 QR code 直接簽到';

  @override
  String get projectorQrCheckInLabel => '簽到頁面的 QR code';

  @override
  String projectorQrJoinLabel(String code) {
    return '加入課程頁面的 QR code，加課碼 $code';
  }

  @override
  String get courseCopyTitle => '複製課程至新學期';

  @override
  String get courseCopyHint => '使用本課程的題目與作業建立新課程，本課程不受影響。';

  @override
  String get courseCopyOpen => '複製課程';

  @override
  String get courseCopyView => '查看複製狀態';

  @override
  String get courseCopyNewTitle => '新課程名稱';

  @override
  String get courseCopyStart => '開始複製';

  @override
  String get courseCopyIncludesTitle => '將複製至新課程';

  @override
  String get courseCopyIncludesContent => '章節、所有題目與考卷（含圖片與附件）';

  @override
  String get courseCopyIncludesAssignments => '作業（皆設為草稿，並清除截止時間）';

  @override
  String get courseCopyIncludesSettings => '課程說明與設定、節次表、成績加權、學習預警規則';

  @override
  String get courseCopyExcludesTitle => '不會複製';

  @override
  String get courseCopyExcludesPeople => '學生、助教、共同教師與分組（將重新產生加課碼）';

  @override
  String get courseCopyExcludesRecords => '作答、成績、出缺席、公告與討論';

  @override
  String get courseCopyExcludesSchedule => '每週上課時間、點名排程、依日期自動建立的章節';

  @override
  String get courseCopyExcludesSeb => '考試防護設定（Safe Exam Browser 等），需在新課程重新設定';

  @override
  String get courseCopyCrossSchool => '這門課屬於另一所學校，無法複製到你目前的學校。';

  @override
  String get courseCopyRunning => '正在複製課程…';

  @override
  String get courseCopyRunningHint => '關閉此視窗後，複製仍將繼續進行。完成前請勿結束或重新整理 UniCou。';

  @override
  String courseCopyFiles(int done, int total) {
    return '正在複製檔案：$done / $total';
  }

  @override
  String get courseCopyInterrupted => '複製已中斷，尚未完成。';

  @override
  String get courseCopyResumeHint => '點選「繼續複製」將接續上次進度，不會建立第二門課程。';

  @override
  String get courseCopyResume => '繼續複製';

  @override
  String get courseCopyAbandon => '放棄本次複製';

  @override
  String courseCopyDone(String title) {
    return '已建立新課程「$title」';
  }

  @override
  String courseCopyCounts(int folders, int activities, int assignments, int files) {
    return '章節 $folders、題目 $activities、作業 $assignments、檔案 $files';
  }

  @override
  String get courseCopyNext => '接下來可以邀請學生、設定上課時間，並為作業設定截止時間後發布。';

  @override
  String courseCopySebWarning(int n) {
    return '$n 份考卷的考試防護設定未複製，請於開考前在新課程重新設定。';
  }

  @override
  String courseCopyFilesMissing(int n) {
    return '$n 個檔案的原始內容已不存在，因此未複製。請檢查新課程的題目圖片與作業附件。';
  }

  @override
  String get courseCopyGo => '前往新課程';

  @override
  String get itemAnalysisTitle => '題目品質檢查';

  @override
  String get itemAnalysisStillOpen => '此題目仍在作答中。結束作答後即可查看題目品質檢查。';

  @override
  String get itemAnalysisSettling => '正在整理作答結果，請稍後再重新整理。';

  @override
  String get itemAnalysisNotClosed => '此題目尚無已結束的作答。開放並結束作答後，結果將顯示於此。';

  @override
  String get itemAnalysisNoItems => '此題目沒有題目內容。';

  @override
  String itemAnalysisToCheck(int n, int total) {
    return '$total 題中有 $n 題建議檢查';
  }

  @override
  String get itemAnalysisAllFine => '沒有發現需要檢查的題目';

  @override
  String get itemAnalysisCannotJudge => '目前沒有可評估的題目';

  @override
  String itemAnalysisBasis(int n) {
    return '依 $n 人的作答自動比對，僅供參考。';
  }

  @override
  String itemAnalysisTooFewItems(int n) {
    return '另有 $n 題作答人數不足。';
  }

  @override
  String itemAnalysisFilterFlagged(int n) {
    return '僅顯示建議檢查的 $n 題';
  }

  @override
  String itemCorrectRate(String rate, int total, int correct) {
    return '答對率 $rate（$total 人中 $correct 人答對）';
  }

  @override
  String get itemFlagMiskey => '正確答案可能設定有誤';

  @override
  String get itemFlagMiskeyWhy => '整體表現較佳的學生較常選擇另一個選項。請核對正確答案。';

  @override
  String get itemFlagNegative => '表現較佳的學生答錯比例較高';

  @override
  String get itemFlagNegativeWhy => '其他題表現較佳的學生，本題答對率低於表現較差的學生。題意可能造成誤解，或正確答案設定有誤。';

  @override
  String get itemFlagTooHard => '難度偏高：答對率低於 30%';

  @override
  String get itemFlagTooHardWhy => '可能為相關內容尚未充分教授，或題目敘述不清楚，建議於課堂中再次說明。';

  @override
  String get itemFlagLow => '無法區分理解程度';

  @override
  String get itemFlagLowWhy => '其他題表現較佳與較差的學生，本題答對率相近。';

  @override
  String get itemFlagUnused => '部分錯誤選項極少被選擇';

  @override
  String get itemFlagUnusedWhy => '選擇比例低於 5%，無法發揮鑑別作用。建議改為更具混淆性的內容。';

  @override
  String get itemFlagTooEasy => '難度偏低：答對率高於 90%';

  @override
  String get itemFlagTooEasyWhy => '若用於確認基本觀念，可予保留；若要區分理解程度，建議提高難度。';

  @override
  String get itemNoProblem => '沒有發現問題';

  @override
  String itemInsufficient(int min, int n) {
    return '作答人數不足：至少需要 $min 人，本題僅 $n 人，無法評估。';
  }

  @override
  String get itemNotScored => '本題未設定正確答案，無法評估。';

  @override
  String itemDistributionHidden(int min, int n) {
    return '作答人數少於 $min 人（目前 $n 人），不顯示作答分布。';
  }

  @override
  String itemNoCompareRespondents(int min, int n) {
    return '無法比較高分組與低分組：至少需要 $min 人作答，目前 $n 人。';
  }

  @override
  String itemNoCompareItems(int min) {
    return '無法比較高分組與低分組：分組依其他題的成績計算，每人至少須有 $min 題設有正確答案的題目。';
  }

  @override
  String get itemNoCompareSpread => '無法比較高分組與低分組：所有學生在其他題的成績相同。';

  @override
  String get itemShowDetail => '檢視詳細作答情形';

  @override
  String get itemHideDetail => '收合詳細作答情形';

  @override
  String itemGroupsExplained(int n) {
    return '高分組、低分組：依其他題的答對比例排序，最高和最低的各 $n 人。';
  }

  @override
  String itemGroupsUpperHigher(int points) {
    return '高分組的答對率比低分組高 $points 個百分點。';
  }

  @override
  String itemGroupsUpperLower(int points) {
    return '高分組的答對率比低分組低 $points 個百分點。';
  }

  @override
  String get itemGroupsSame => '高分組與低分組的答對率相同。';

  @override
  String get itemMultiShares => '多選題可選擇多個選項，各選項比例合計可能超過 100%。';

  @override
  String itemOptionNumber(int n) {
    return '選項 $n';
  }

  @override
  String get itemCorrectOption => '正確答案';

  @override
  String itemOptionShare(String rate, int n) {
    return '全班 $rate 選擇此選項（$n 人）';
  }

  @override
  String itemOptionGroups(String upper, String lower) {
    return '高分組 $upper、低分組 $lower';
  }

  @override
  String get itemOptionMiskey => '高分組選擇此選項的人數多於正確答案';

  @override
  String get itemOptionAttractsStrong => '高分組選擇此錯誤選項的比例高於低分組';

  @override
  String get itemOptionUnused => '選取率極低';

  @override
  String itemBlank(int n) {
    return '沒有作答：$n 人';
  }

  @override
  String itemOther(int n) {
    return '選「其他」：$n 人';
  }

  @override
  String inviteExpiresOn(String date) {
    return '邀請效期至 $date';
  }

  @override
  String inviteExpiringOn(String date) {
    return '即將到期：邀請期限至 $date';
  }

  @override
  String inviteExpiredOn(String date) {
    return '邀請已於 $date 過期';
  }

  @override
  String get inviteRenew => '續期邀請';

  @override
  String get inviteRenewAll => '全部邀請續期';

  @override
  String inviteExpiringSummary(int n, int days) {
    return '$n 份邀請將在 $days 天內到期。到期未認領的成員會從名單移除。';
  }

  @override
  String inviteRenewed(int n, String date) {
    return '已續期 $n 份邀請，效期至 $date。';
  }

  @override
  String inviteRenewActivated(int n) {
    return '$n 人已經登入啟用，不需要續期。';
  }

  @override
  String inviteRenewFailed(int n) {
    return '$n 份無法續期：帳號服務找不到。到期移除後請重新匯入。';
  }

  @override
  String get inviteRenewNone => '沒有待認領的邀請';

  @override
  String get studentNoStateClaimed => '自填學號，待確認';

  @override
  String get studentNoStateConflict => '學號衝突';

  @override
  String studentNoConflictsSummary(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n 位學生的學號衝突，請確認學號歸屬。', zero: '學號衝突皆已處理。');
    return '$_temp0';
  }

  @override
  String get studentNoConflictsOnly => '僅顯示學號衝突';

  @override
  String get rosterFilterAll => '顯示全部';

  @override
  String get studentNoConfirm => '確認這個學號';

  @override
  String get studentNoChange => '改成其他學號';

  @override
  String get studentNoSet => '設定學號';

  @override
  String get studentNoClear => '清除學號';

  @override
  String studentNoTakenAtJoin(String no) {
    return '加入時填的學號 $no 已有人使用';
  }

  @override
  String get studentNoTakenDismiss => '略過這個衝突';

  @override
  String studentNoTakenDismissMessage(String name, String no) {
    return '「$name」將維持沒有學號，名單不再提示學號 $no 已有人使用。之後仍可設定學號。確定略過嗎？';
  }

  @override
  String studentNoConfirmMessage(String name, String no) {
    return '確認後，其他自行填寫或衝突中使用此學號的學生，其學號將被清除。確定學號 $no 屬於「$name」嗎？';
  }

  @override
  String studentNoClearMessage(String name) {
    return '清除後可重新填寫學號。確定要清除「$name」的學號嗎？';
  }

  @override
  String get studentNoSaved => '學號已更新';

  @override
  String importStudentNoConflicts(int n) {
    return '學號衝突 $n';
  }

  @override
  String get importConflictsNote => '學號衝突的資料列仍會匯入，名單中雙方都會標示「學號衝突」。匯入後，請在名單中確認學號歸屬。';

  @override
  String importClaimConflict(String name) {
    return '與「$name」自填的學號相同';
  }

  @override
  String importConflictsDone(int n) {
    return '其中 $n 位的學號與學生自填的相同，請在名單確認。';
  }

  @override
  String get dupTag => '可能重複，查看說明';

  @override
  String get dupTitle => '可能是重複的帳號';

  @override
  String dupIntro(String name, String email) {
    return '下列帳號可能與「$name」（$email）為同一人。此為系統推測，不會自動處理。';
  }

  @override
  String get dupReasonStudentNo => '學號相同';

  @override
  String get dupReasonName => '姓名相同，且至少一方沒有學號（也可能為同名的不同人）';

  @override
  String get dupActivated => '已啟用';

  @override
  String dupAdviceRemoveSelfJoined(String email) {
    return '此帳號以加課碼自行加入，$email 則是名單中尚未認領的邀請。與學生確認為同一人後，請學生以 $email 登入認領，再自行合併兩個帳號。也可直接移除此帳號，但未合併時，其在本課程的紀錄不會轉移。';
  }

  @override
  String dupAdviceTwinActivated(String email) {
    return '此邀請尚未認領，而 $email 已在使用中。若該帳號是以加課碼加入，請至該列查看說明。';
  }

  @override
  String get dupAdviceBothActivated => '兩個帳號皆已啟用。與學生確認為同一人後，請學生自行合併帳號。僅移除其中一個帳號，不會轉移其紀錄。';

  @override
  String get dupAdviceCheck => '請與學生確認使用的信箱。若為同一人，認領邀請後可由學生自行合併；僅移除帳號不會轉移其紀錄。';

  @override
  String get dupRemoveSelfJoined => '移除這個自行加入的帳號';

  @override
  String get dupAccountCenter => '合併須由學生本人在帳號中心操作。出缺席與成績將合併；同一筆紀錄重複時，保留學校信箱帳號的紀錄，並刪除另一筆，無法復原。兩個帳號在同一課程中分別為教職員與學生時，無法合併。';

  @override
  String get dupCopyAccountCenter => '複製帳號中心網址';

  @override
  String mergeRefused(String date, String reason) {
    return '帳號合併未成功（$date）：$reason';
  }

  @override
  String get mergeRefusedRole => '兩個帳號在某課程中分別為教師或助教與學生，無法合併。';

  @override
  String get mergeRefusedBusy => '課程當時正在點名或作答，或有尚未結束的考試時段。請學生於結束後重新合併。';

  @override
  String get mergeRefusedSuspended => '這兩個帳號目前無法合併，請學生聯絡 UniCou 管理員。';

  @override
  String get mergeRefusedOther => '系統未接受此次合併。請學生重新操作。';

  @override
  String get joinStudentNo => '學號';

  @override
  String get joinStudentNoHelp => '教師以學號核對名單，請填寫學校核發的學號。';

  @override
  String get claimTitle => '請先確認學號';

  @override
  String claimCheck(String no) {
    return '本課程名單中，學號「$no」已有一份尚未認領的邀請。為避免誤認他人的邀請，請先確認學號是否正確。';
  }

  @override
  String get claimCheckNoNumber => '本課程名單中，你的學號已有一份尚未認領的邀請。請先確認帳號中的學號是否正確。';

  @override
  String claimSignIn(String domain) {
    return '若學號正確，請登出後改用學校信箱（@$domain 結尾）登入，即可進入課程，無須再輸入加課碼。';
  }

  @override
  String get claimSignInNoDomain => '若學號正確，請登出後改用學校信箱登入，即可進入課程，無須再輸入加課碼。';

  @override
  String get claimAskTeacher => '若無此信箱，或登入後仍未顯示課程，請聯絡教師。';

  @override
  String get claimEdit => '返回檢查學號';

  @override
  String get claimSignOut => '登出，改用學校信箱登入';

  @override
  String get actMisconceptionToggle => '標記錯誤選項的迷思概念（選填）';

  @override
  String get actMisconceptionHint => '填寫選擇此選項的學生可能有的誤解，結果會納入題目品質檢查。僅教師與助教可查看。';

  @override
  String actMisconceptionLabel(String letter) {
    return '選項 $letter 的迷思概念';
  }

  @override
  String qimpMisconceptions(String list) {
    return '迷思概念：$list';
  }

  @override
  String get qimpFieldMisconception => '迷思概念';

  @override
  String get misconTitle => '全班最常見的迷思概念';

  @override
  String misconShare(int n, String rate, int total) {
    return '$n 人（$rate）選擇此類答案，共 $total 人作答';
  }

  @override
  String misconWhere(String list) {
    return '出現在$list';
  }

  @override
  String misconTooFew(int min) {
    return '作答人數未達 $min 人，暫不統計迷思概念。';
  }

  @override
  String get misconNobody => '沒有學生選擇已標記迷思概念的答案。';

  @override
  String itemOptionMisconception(String label) {
    return '迷思概念：$label';
  }

  @override
  String get v_activities_validation_misconceptionTooLong => '迷思概念最多 60 個字';

  @override
  String get v_activities_validation_sectionTooLong => '部分標題最多 100 個字';

  @override
  String get v_activities_validation_sectionInvalid => '部分標題僅能有一行，且不可包含換行或控制字元';

  @override
  String get v_activities_validation_sectionKind => '僅考卷與題組可劃分部分';

  @override
  String get v_activities_validation_misconceptionInvalid => '迷思概念不可包含換行或控制字元';

  @override
  String get v_qimport_validation_misconceptionTooLong => '迷思概念最多 60 個字';

  @override
  String get v_qimport_validation_misconceptionInvalid => '迷思概念不可包含換行或控制字元';

  @override
  String get v_qimport_validation_misconceptionNoOption => '已填寫迷思概念，但對應的選項為空白';

  @override
  String get wrongConcentrated => '錯誤集中：建議重新講解';

  @override
  String wrongConcentratedWhy(String rate, String option) {
    return '答錯的學生中有 $rate 選擇相同答案「$option」，可能有共同的誤解。';
  }

  @override
  String get wrongScattered => '錯誤分散：建議先複習基礎';

  @override
  String get wrongScatteredWhy => '錯誤作答分散於不同答案，可能是本題所需的基礎觀念尚未熟悉。';

  @override
  String qualityLongestKey(String letter) {
    return '正確答案（$letter）明顯比其他選項長，學生可能依長度猜出答案。';
  }

  @override
  String qualitySimilar(String a, String b) {
    return '選項 $a 與 $b 的內容高度相似。';
  }

  @override
  String get qualityIgnorable => '此為提示，不影響儲存與使用。';

  @override
  String qimpWarned(int n) {
    return '$n 題有提示';
  }

  @override
  String get memberAuditing => '試聽生';

  @override
  String get memberAddAuditing => '以試聽生身分加入（可作答，不計分）';

  @override
  String get gradeAuditing => '你是這門課的試聽生，不計算學期成績。';

  @override
  String get importFrozen => '正式名單已凍結，無法匯入新學生。如需新增學生，請授課教師先解除凍結。';

  @override
  String importPromotes(int count) {
    return '檔案中有 $count 位目前是試聽生，匯入後會改為正式學生。';
  }

  @override
  String importPromoted(int count) {
    return '$count 位試聽生改為正式學生';
  }

  @override
  String importMissing(int count) {
    return '$count 位現有學生不在這份名單中';
  }

  @override
  String get importMissingNote => '匯入不會移除任何人；若已退選，請自行移除。';

  @override
  String get enrolTitle => '加退選對帳';

  @override
  String get enrolRoster => '正式名單';

  @override
  String get enrolFreeze => '凍結正式名單';

  @override
  String get enrolUnfreeze => '解除凍結';

  @override
  String enrolFreezeConfirm(int count) {
    return '目前有 $count 位計分學生。凍結後，無法新增或移除正式學生，也無法切換試聽身分；以加課碼加入者將成為試聽生。授課教師可解除凍結。確定要凍結嗎？';
  }

  @override
  String get enrolUnfreezeConfirm => '解除後，名單與成績分母可再次變動，本次解除會留下紀錄。確定要解除凍結嗎？';

  @override
  String enrolNotFrozen(int count) {
    return '尚未凍結，目前 $count 位計分學生。';
  }

  @override
  String enrolFrozen(String time, String name, int count) {
    return '$time 由 $name 凍結，$count 位計分學生。';
  }

  @override
  String enrolFreezeHistory(String frozenAt, String frozenBy, String unfrozenAt, String unfrozenBy) {
    return '紀錄：$frozenAt $frozenBy 凍結，$unfrozenAt $unfrozenBy 解除。';
  }

  @override
  String get enrolDiffs => '名單差異報告';

  @override
  String get enrolNoDiffs => '匯入名單或校務同步有變動時，差異會列在這裡。';

  @override
  String get enrolSourceImport => '名單匯入';

  @override
  String get enrolSourceSync => '校務同步';

  @override
  String get enrolNotApplied => '名單已凍結，未套用';

  @override
  String enrolDiffCounts(int added, int removed, int missing) {
    return '新增 $added・退選 $removed・不在名單 $missing';
  }

  @override
  String get enrolAdded => '新增';

  @override
  String get enrolRemoved => '退選';

  @override
  String get enrolMissing => '不在名單中（未移除）';

  @override
  String get enrolAuditors => '試聽生';

  @override
  String get enrolAuditorsNote => '開啟後，該學生為試聽生：可作答、簽到與繳交作業，但不計分，也不列入成績統計。';

  @override
  String enrolWithdrawn(int count) {
    return '已退選（$count）';
  }

  @override
  String get enrolNoWithdrawn => '沒有退選的學生。退選者的作答與成績紀錄會保留。';

  @override
  String get gbTitle => '回填學校計分簿';

  @override
  String get gbIntro => '上傳學校提供的 Excel 計分簿（.xlsx），並指定學號欄與要填入的欄位。系統將依學號填入分數，其他欄位與格式維持不變。下載前請先確認預檢報告。';

  @override
  String get gbPick => '選擇 .xlsx 檔';

  @override
  String get gbSheet => '工作表';

  @override
  String get gbHeaderRow => '標題列';

  @override
  String get gbNoHeader => '沒有標題列';

  @override
  String gbRowOption(int row, String preview) {
    return '第 $row 列：$preview';
  }

  @override
  String get gbIdColumn => '學號欄';

  @override
  String get gbFills => '要填入的成績';

  @override
  String get gbScore => '成績';

  @override
  String get gbIntoColumn => '填入欄位';

  @override
  String get gbAddFill => '新增填入欄位';

  @override
  String get gbRemoveFill => '移除此填入欄位';

  @override
  String get gbCheck => '產生預檢報告';

  @override
  String get gbReport => '預檢報告';

  @override
  String gbSummary(int students, int changes, int issues) {
    return '檔案中 $students 位學生，將填入 $changes 格，$issues 項需要注意。';
  }

  @override
  String get gbMissingScore => '缺分（不填）';

  @override
  String get gbDuplicate => '學號重複';

  @override
  String get gbWithdrawn => '停修／退選';

  @override
  String get gbOutOfRange => '超出 0–100';

  @override
  String get gbNotSubmitted => '有未繳交的項目';

  @override
  String get gbFormula => '儲存格是公式（不覆蓋）';

  @override
  String get gbUnknown => '課程名單中沒有這個學號';

  @override
  String get gbAuditor => '試聽生（不填）';

  @override
  String get gbNotInFile => '課程學生不在檔案中';

  @override
  String get gbConflictHelp => '課程中有兩位以上學生使用這個學號，無法判斷成績屬於誰，因此整列不填。請到名單處理學號衝突後，再產生一次預檢報告。';

  @override
  String get gbOtherIssue => '其他項目';

  @override
  String gbSourceComponent(String title) {
    return '平時成績項目：$title';
  }

  @override
  String gbSourceExam(String title) {
    return '考卷：$title';
  }

  @override
  String gbSourceHomework(String title) {
    return '作業：$title';
  }

  @override
  String gbCellAt(String cell) {
    return '位置 $cell';
  }

  @override
  String gbRow(int row) {
    return '第 $row 列';
  }

  @override
  String gbChanges(int count) {
    return '將填入的內容（$count）';
  }

  @override
  String get gbEmptyCell => '空白';

  @override
  String get gbDownload => '下載回填後的檔案';

  @override
  String get layoutTitle => '校務匯出格式';

  @override
  String get layoutSaved => '已儲存匯出格式';

  @override
  String get layoutTextColumn => '固定文字欄';

  @override
  String get layoutGoneColumn => '已不存在的欄位（匯出為空白）';

  @override
  String get layoutHeading => '欄位標題';

  @override
  String get layoutTextValue => '每一列填入的文字';

  @override
  String get layoutRemoveColumn => '移除欄位';

  @override
  String get layoutAddColumn => '加入欄位';

  @override
  String get layoutEncoding => 'CSV 編碼';

  @override
  String get layoutEncodingNote => '只影響 CSV；xlsx 一律是 Unicode。';

  @override
  String get layoutUtf8Bom => 'UTF-8（含 BOM，Excel 可直接開）';

  @override
  String get layoutUtf8 => 'UTF-8（不含 BOM）';

  @override
  String get layoutBig5 => 'Big5（舊版校務系統）';

  @override
  String get layoutHeaderRow => '輸出標題列';

  @override
  String get layoutScope => '儲存給';

  @override
  String get layoutScopeMine => '只有我';

  @override
  String get layoutScopeCourse => '整門課的教學團隊';

  @override
  String get layoutSave => '儲存格式';

  @override
  String get layoutExport => '用這個格式匯出';

  @override
  String layoutUnencodable(String chars) {
    return 'Big5 無法表示這些字，檔案中以「?」代替：$chars';
  }

  @override
  String get err_roster_errFrozen => '正式名單已凍結。如需變更，請授課教師先解除凍結。';

  @override
  String get err_grades_errGradebookUnreadable => '無法讀取此計分簿。請確認檔案為不含巨集的 .xlsx 檔，且大小未超過上限。';

  @override
  String get err_grades_errReportStale => '成績或名單在預檢之後有變動，請重新產生預檢報告';

  @override
  String get v_roster_validation_auditing => '名單已凍結，僅能以試聽生身分加入';

  @override
  String get v_exports_validation_column => '不支援的欄位';

  @override
  String get v_exports_validation_columnTitle => '欄位標題過長';

  @override
  String get v_exports_validation_columnValue => '固定文字過長';

  @override
  String get v_exports_validation_noColumns => '至少要有一個欄位';

  @override
  String get v_exports_validation_tooManyColumns => '欄位數量超過上限';

  @override
  String get v_exports_validation_encoding => '不支援的編碼';

  @override
  String get v_exports_validation_scope => '請選擇儲存範圍';

  @override
  String get v_exports_validation_layoutUnsupported => '這種匯出不支援自訂格式';

  @override
  String get v_gradebook_validation_column => '欄位代號不正確';

  @override
  String get v_gradebook_validation_source => '不支援的成績來源';

  @override
  String get v_gradebook_validation_noFills => '至少須填入一欄';

  @override
  String get v_gradebook_validation_tooManyFills => '一次最多填 20 欄';

  @override
  String get v_gradebook_validation_columnTwice => '同一欄位不可重複填入';

  @override
  String get v_gradebook_validation_idColumn => '學號欄無法同時填入成績';

  @override
  String get v_gradebook_validation_file => '請選擇 .xlsx 檔';

  @override
  String get v_gradebook_validation_digest => '請重新產生預檢報告';

  @override
  String get v_gradebook_validation_sheet => '找不到這個工作表';

  @override
  String get v_gradebook_validation_sourceGone => '選擇的成績項目已不存在';

  @override
  String get onboardingTitle => '開課設定：三個步驟';

  @override
  String get onboardingStepRoster => '匯入名單';

  @override
  String get onboardingStepRosterHint => '在課程的「學生與成績」開啟「學生名單」，匯入檔案或貼上名單。';

  @override
  String get onboardingStepClass => '開第一堂課';

  @override
  String get onboardingStepClassHint => '於「上課」開始點名或快問快答，或先於「評量」新增題目。';

  @override
  String get onboardingStepExport => '匯出成績';

  @override
  String get onboardingStepExportHint => '在「學生與成績」開啟「匯出」，下載 CSV 或 Excel。';

  @override
  String get onboardingGo => '前往';

  @override
  String get onboardingHide => '關閉引導';

  @override
  String get onboardingShow => '開課引導';

  @override
  String get sampleCreate => '建立範例課程';

  @override
  String get sampleCreateHint => '範例課程不含學生資料，檢視後可直接刪除。';

  @override
  String get sampleBanner => '此為範例課程，不含學生資料。';

  @override
  String get sampleDelete => '刪除範例';

  @override
  String get sampleDeleteConfirmTitle => '刪除範例課程？';

  @override
  String get sampleDeleteConfirm => '範例課程的點名、題目與考卷將一併刪除，且無法復原。刪除後可重新建立範例課程。';

  @override
  String get sampleDeleted => '已刪除範例課程';

  @override
  String get faqTitle => '教師常見問題';

  @override
  String get faqJoinQ => '學生如何加入課程？';

  @override
  String get faqJoinA => '在課程中點選「邀請學生」，將加課碼提供給學生；或在「學生與成績」的「學生名單」匯入名單。匯入名單不會寄信，請通知學生以名單上的 Email 登入。邀請 90 天內有效，課程持續上課時會自動展延。';

  @override
  String get faqZuvioQ => '可以匯入 Zuvio 的資料嗎？';

  @override
  String get faqZuvioA =>
      '可以匯入題目。在 Zuvio 的各題點選「更多」→「下載數據」，再於「評量」的「題庫」使用匯入功能，一次選取所有檔案；支援單選、多選與問答，匯入前請檢查正確答案。名單可在網頁版以 Excel、CSV 或 Zuvio 的出缺席檔匯入，也可直接貼上。過去的作答與出席紀錄無法匯入，請在 Zuvio 停止服務前自行下載保存。';

  @override
  String get faqAppQ => '學生是否需要安裝 App？';

  @override
  String get faqAppA => '不需要，使用手機瀏覽器即可簽到與作答。';

  @override
  String get faqProxyQ => '如何降低代為簽到的情形？';

  @override
  String get faqProxyA => '快速點名可要求輸入每 10 秒更新的點名碼，或改用 GPS 點名，將簽到位置限制在教室附近。上述方式可提高代簽難度，但無法完全防止。';

  @override
  String get faqGpsQ => '學生的定位資料會保存多久？';

  @override
  String get faqGpsA => '每次點名結束滿 30 天後清除該次的座標，出席結果會保留。';

  @override
  String get faqExportQ => '如何匯出成績？';

  @override
  String get faqExportA => '在課程的「學生與成績」開啟「匯出」，可以匯出出缺席、成績總表、作答結果與平時成績；考卷成績在該考卷的統計頁匯出。格式為 CSV 或 Excel，匯出檔保留 7 天。';

  @override
  String get faqDeleteQ => '刪除課程後，資料是否會保留？';

  @override
  String get faqDeleteA => '主授教師可在課程「設定」中刪除課程，刪除後無法復原。課程將不再顯示，但學生的作答、成績、出席紀錄與上傳的檔案仍會保留於系統中。UniCou 目前不提供永久刪除這些資料的功能。';

  @override
  String get faqContactTitle => '聯絡客服';

  @override
  String get faqContactNone => '本服務尚未提供客服聯絡信箱，請聯絡學校或單位管理者。';

  @override
  String get dataBadge => '不使用第三方 AI 模型';

  @override
  String get dataDialogTitle => '學生資料處理方式';

  @override
  String get dataDialogNoAi => 'UniCou 不會將作答、名單與成績傳送至任何 AI 模型服務。僅當使用者自行連接 AI 工具時，資料才會傳送至該工具；教師連接並勾選後，可能包含學生的姓名、學號、作答與成績。';

  @override
  String get dataDialogHosting =>
      '帳號、名單、作答與成績等文字資料存放在 Neon 代管的資料庫，資料中心在台灣境外。上傳的檔案與進行中的課堂資料存放在 Cloudflare，可能在台灣境內或境外。登入由 CycleUni 帳號處理；登入、推播與錯誤回報等功能可能用到 Google、Apple、Sentry 等第三方服務。';

  @override
  String dataDialogAnalytics(String names) {
    return '本站另外使用網站分析服務（$names），它會收到使用紀錄，處理方式依該服務的條款。';
  }

  @override
  String get dataDialogPack => '完整的服務清單與保存期限，請向學校的系統管理者索取資料審查包。';

  @override
  String get dataDialogClose => '關閉';

  @override
  String get err_courses_errNotSample => '這不是範例課程';

  @override
  String get err_courses_errSampleHasMembers => '範例課程裡已經有其他成員，請改用課程設定中的「刪除課程」';

  @override
  String legalHelp(String email) {
    return '文件無法開啟時，請寄送電子郵件至 $email。';
  }

  @override
  String get legalHelpNoContact => '文件無法開啟時，請向提供本服務的學校或單位反映。';

  @override
  String get legalUnavailable => '此文件目前無法開啟，請稍後再試，或聯絡管理者。';

  @override
  String get outboxExamWaiting => '待送出：答案已儲存於此裝置，恢復連線後將自動送出。於考試結束後送達者，可能不予計分。';

  @override
  String get outboxAnswerWaiting => '待送出：答案已儲存於此裝置，恢復連線後將自動送出。於作答時間結束後送達者，可能不予計分。';

  @override
  String get outboxCheckInWaiting => '待送出：簽到尚未完成，恢復連線後將自動重新送出。以伺服器接收時間判定，可能記錄為遲到或缺席。';

  @override
  String get outboxSending => '送出中…';

  @override
  String get outboxExamDelivered => '交卷完成';

  @override
  String get outboxAnswerDelivered => '答案已送出';

  @override
  String get outboxCheckInDelivered => '簽到完成';

  @override
  String outboxExamRefused(String reason) {
    return '交卷失敗：$reason。伺服器未收到此考卷，請聯絡教師。';
  }

  @override
  String outboxAnswerRefused(String reason) {
    return '答案送出失敗：$reason。請聯絡教師確認。';
  }

  @override
  String outboxCheckInRefused(String reason) {
    return '簽到失敗：$reason。如有需要，請聯絡教師。';
  }

  @override
  String outboxUnverified(String reason) {
    return '無法確認是否已送達：$reason。請向教師確認。';
  }

  @override
  String get outboxExamReopened => '考試已重新開放，先前待送出的交卷未自動送出。請確認答案後再交卷。';

  @override
  String get outboxReset => '教師已重設這個題目，先前待送出的作答不會再送出。';

  @override
  String get outboxCodeExpiredReason => '點名碼於送達前已過期';

  @override
  String get outboxPeerWaiting => '待送出：評分已儲存於此裝置，連線恢復後自動送出。於作答時間結束後送達者，可能不予計入。';

  @override
  String get outboxPeerDelivered => '評分已送達';

  @override
  String outboxPeerRefused(String reason) {
    return '評分送出失敗：$reason。請聯絡教師。';
  }

  @override
  String get outboxRetryNow => '立即重送';

  @override
  String get outboxDismiss => '關閉';

  @override
  String get learnSure => '有把握';

  @override
  String get learnUnsure => '不確定';

  @override
  String get learnGuess => '猜測';

  @override
  String get learnConfidenceAsk => '請選擇把握程度';

  @override
  String get learnDiscussTitle => '與鄰座同學討論';

  @override
  String get learnDiscussHint => '請說明選擇此答案的理由。倒數結束後可進行第二輪投票。';

  @override
  String get learnRevoteHint => '第二輪投票：可修改或維持原答案，並重新送出';

  @override
  String get learnSubmitSecond => '送出第二輪答案';

  @override
  String get learnRevoteOpen => '第二輪投票中';

  @override
  String learnYouSaid(String level) {
    return '你選擇的把握度：$level';
  }

  @override
  String get learnNoteSureRight => '把握度高，且答對。';

  @override
  String get learnNoteSureWrong => '本題把握度高但答錯。請比較正確答案與原先的想法，並於隔日再次複習。';

  @override
  String get learnNoteUnsureRight => '本題答對，但把握度較低。建議數日後再次複習。';

  @override
  String get learnNoteUnsureWrong => '本題尚未掌握，請查看正確答案。';

  @override
  String get learnMine => '我的把握度紀錄';

  @override
  String get learnClassTitle => '全班把握度校準';

  @override
  String get learnHistoryOff => '這門課不開放回顧過去的作答。';

  @override
  String get learnNoData => '尚無附把握度的作答紀錄。僅計入已結束且已公布答案的題目。';

  @override
  String get learnTooFew => '作答紀錄不足，尚無法顯示趨勢。';

  @override
  String learnLevelRight(String level, int percent, int count) {
    return '選「$level」時答對 $percent%（$count 次）';
  }

  @override
  String get learnOverconfidentTitle => '把握度高但答錯的概念';

  @override
  String get learnOverconfidentNone => '目前沒有符合的題目。';

  @override
  String learnSureWrongShare(int percent) {
    return '$percent% 有把握但答錯';
  }

  @override
  String get learnReviewTitle => '建議複習';

  @override
  String get learnReviewSureWrong => '把握度高但答錯';

  @override
  String get learnReviewUnsureRight => '答對但把握度低';

  @override
  String learnReviewDue(String date) {
    return '建議 $date 起複習';
  }

  @override
  String get learnPanelTitle => '同儕教學';

  @override
  String get learnCollect => '收集把握度';

  @override
  String get learnTransferLink => '連結同概念變式題';

  @override
  String learnTransferLinked(String title) {
    return '變式題：$title';
  }

  @override
  String get learnTransferRemove => '取消連結';

  @override
  String get learnTransferPick => '選擇同概念的題目';

  @override
  String get learnTransferNone => '沒有可用的題目。請先在題庫建立一題可開放作答的選擇題。';

  @override
  String get learnTransferMixed => '兩題的匿名設定不同，無法比較。';

  @override
  String get learnStartDiscussion => '開始討論，之後進行第二輪投票';

  @override
  String learnMinutes(int minutes) {
    return '$minutes 分鐘';
  }

  @override
  String get learnDiscussing => '討論中';

  @override
  String get learnEndDiscussion => '提前開放第二輪';

  @override
  String learnRevoted(int count) {
    return '第二輪進行中：$count 人已投票';
  }

  @override
  String get learnPushAndEnd => '結束本題（不公布正確答案）並開放變式題作答';

  @override
  String get learnPush => '開放變式題作答';

  @override
  String get learnSuppressed => '匿名作答人數不足，暫不顯示細部統計。';

  @override
  String get learnVerdictUnderstood => '全班多數已理解，可進行下一題';

  @override
  String get learnVerdictDiscuss => '答對率低於 70%：建議討論後重新投票';

  @override
  String get learnVerdictAfter => '討論後已理解';

  @override
  String get learnVerdictNot => '討論後仍未理解：建議重新講解';

  @override
  String get learnVerdictFew => '作答人數不足，無法判斷';

  @override
  String get learnRoundsHeader => '第一輪 → 第二輪';

  @override
  String learnTransitions(int gained, int lost, int kept, int stuck) {
    return '答錯改為答對 $gained 人、答對改為答錯 $lost 人、維持答對 $kept 人、維持答錯 $stuck 人';
  }

  @override
  String learnQuadrants(int sureWrong, int sureRight, int unsureRight, int unsureWrong) {
    return '把握度高但答錯 $sureWrong（優先講解）· 把握度高且答對 $sureRight · 把握度低但答對 $unsureRight · 把握度低且答錯 $unsureWrong';
  }

  @override
  String learnTransferMatched(int count) {
    return '同一批 $count 人';
  }

  @override
  String learnStageFirst(int percent) {
    return '第一輪答對 $percent%';
  }

  @override
  String learnStageSecond(int percent) {
    return '第二輪 $percent%';
  }

  @override
  String learnStageTransfer(int percent) {
    return '變式題 $percent%';
  }

  @override
  String learnConformity(int wrong, int base) {
    return '從眾風險：第二輪答對的 $base 人中，有 $wrong 人在變式題答錯';
  }

  @override
  String get err_live_errDiscussing => '討論進行中，請於第二輪開放後作答';

  @override
  String get err_learning_errNotSupported => '僅個人作答的單一選擇題可使用此功能';

  @override
  String get err_learning_errRevealed => '答案已公布，無法開始第二輪';

  @override
  String get err_learning_errNoDiscussion => '此題尚未開始討論';

  @override
  String get err_learning_errNoTransfer => '尚未連結變式題';

  @override
  String get err_learning_errTransferNotReady => '變式題曾開放作答。請先清除其紀錄，或連結其他題目。';

  @override
  String get v_learning_validation_confidence => '請選擇把握程度';

  @override
  String get v_learning_validation_confidenceFlag => '把握度設定不正確';

  @override
  String get v_learning_validation_action => '操作不正確';

  @override
  String get v_learning_validation_discussionSec => '討論時間須介於 10 秒至 15 分鐘';

  @override
  String get v_learning_validation_transferNotUsable => '請選擇同一課程中另一題個人作答的選擇題';

  @override
  String get v_learning_validation_transferNeedsKey => '兩題皆須先設定正確答案';

  @override
  String get v_learning_validation_transferAnonymity => '兩題的匿名設定必須相同';

  @override
  String get remoteTitle => '投影遙控器';

  @override
  String get remoteEntry => '手機遙控投影';

  @override
  String get remoteScreenOn => '投影畫面已連線';

  @override
  String get remoteScreenOff => '未偵測到投影畫面。請在教室電腦以相同帳號開啟投影。';

  @override
  String get remoteOpen => '開放作答';

  @override
  String get remoteReopen => '重新開放';

  @override
  String get remoteReveal => '公布答案';

  @override
  String get remoteRevealed => '答案已公布';

  @override
  String get remoteNext => '下一題';

  @override
  String get remoteUpNext => '已備妥的題目（點選後投影至螢幕，不會開放作答）';

  @override
  String get remoteNothing => '尚無已備妥的題目。請先於「評量」的「題庫」新增題目，或於「課堂互動」使用快問快答。';

  @override
  String get remoteConsoleOnly => '考試與互評請於作答畫面操作。';

  @override
  String get remoteHeldTitle => '下一題已就緒';

  @override
  String get remoteHeldHint => '教師開放作答後，題目將顯示於此';

  @override
  String get qrCodeExpired => 'QR code 中的點名碼已過期。請重新掃描，或輸入投影畫面目前顯示的點名碼。';

  @override
  String get slidesEntry => '投影片提問';

  @override
  String get slidesTitle => '投影片提問';

  @override
  String get slidesIntro => '上傳講義 PDF，投影至任一頁時，即可在該頁直接出題。';

  @override
  String get slidesRights => '我確認有權在課堂上使用這份教材';

  @override
  String get slidesUpload => '上傳 PDF';

  @override
  String get slidesLimits => '僅支援 PDF，上限 20 MB、50 頁。檔案會在瀏覽器中轉換為圖片，不會上傳原始 PDF。';

  @override
  String get slidesWebOnly => '上傳 PDF 請在電腦瀏覽器開啟網頁版。已上傳的投影片可以直接投影。';

  @override
  String slidesConverting(int done, int total) {
    return '轉換頁面中 $done／$total';
  }

  @override
  String slidesUploading(int done, int total) {
    return '上傳中 $done／$total';
  }

  @override
  String get slidesTooLarge => 'PDF 超過 20 MB';

  @override
  String get slidesTooManyPages => 'PDF 超過 50 頁';

  @override
  String get slidesPageTooLarge => '部分頁面的圖片過大，無法壓縮至上限以內';

  @override
  String get slidesBadPdf => '無法讀取此 PDF（可能已加密或損毀）。請確認檔案後重新上傳。';

  @override
  String get slidesEmpty => '這門課尚無投影片';

  @override
  String slidesDeckInfo(int pages, String size) {
    return '$pages 頁・$size MB';
  }

  @override
  String get slidesIncomplete => '上傳未完成，請刪除此投影片後重新上傳。';

  @override
  String get slidesPresent => '投影';

  @override
  String get slidesDelete => '刪除';

  @override
  String slidesDeleteTitle(String title) {
    return '刪除「$title」？';
  }

  @override
  String get slidesDeleteMessage => '頁面圖片將立即刪除且無法復原。已建立的題目與作答紀錄仍保留於題庫。';

  @override
  String get liveSlidePicture => '這一題的投影片';

  @override
  String slidesUsage(String used, String quota) {
    return '這門課已用 $used MB，上限 $quota MB';
  }

  @override
  String get slidesRetention => '學期結束後，請刪除不再使用的投影片。';

  @override
  String slidesPageOf(int page, int total) {
    return '第 $page 頁／共 $total 頁';
  }

  @override
  String get slidesPrev => '上一頁';

  @override
  String get slidesNext => '下一頁';

  @override
  String get slidesAskSingle => '出單選題';

  @override
  String get slidesAskMulti => '出多選題';

  @override
  String get slidesAskText => '出問答題';

  @override
  String get slidesResults => '檢視結果';

  @override
  String get slidesBadPage => '這一頁無法顯示';

  @override
  String get err_slides_errQuota => '這門課的投影片空間已滿，請先刪除舊的投影片';

  @override
  String get v_slides_validation_titleRequired => '請輸入標題';

  @override
  String get v_slides_validation_titleTooLong => '標題過長';

  @override
  String get v_slides_validation_rightsRequired => '請先確認有權使用這份教材';

  @override
  String get v_slides_validation_pageType => '頁面圖片格式不正確';

  @override
  String get v_slides_validation_pageTooLarge => '頁面圖片過大';

  @override
  String get v_slides_validation_noPages => 'PDF 沒有任何頁面';

  @override
  String get v_slides_validation_tooManyPages => '超過 50 頁';

  @override
  String get joinLinkCopy => '複製邀請連結';

  @override
  String get joinLinkCopied => '已複製邀請連結。學生開啟連結即可加入課程。';

  @override
  String get studyTitle => '錯題複習';

  @override
  String studyFolded(int count) {
    return '錯題複習（$count）';
  }

  @override
  String get studyEmpty => '目前沒有需要複習的題目。答案公布後，答錯或把握度低的題目將顯示於此。';

  @override
  String studyDueCount(int count) {
    return '今天有 $count 題要複習';
  }

  @override
  String studyCounts(int scheduled, int learned) {
    return '之後排定 $scheduled 題 · 已熟練 $learned 題';
  }

  @override
  String get studyTodayTitle => '今日複習';

  @override
  String get studyDueNone => '今天沒有需要複習的題目';

  @override
  String get studyReminderSection => '提醒';

  @override
  String get studyStart => '開始複習';

  @override
  String get studyPickAll => '可複選';

  @override
  String get studyCheck => '核對答案';

  @override
  String get studyNext => '下一題';

  @override
  String get studyRight => '答對';

  @override
  String get studyWrong => '答錯';

  @override
  String get studyLearned => '已熟練，不再排入複習';

  @override
  String studyNextOn(String date) {
    return '下次複習：$date';
  }

  @override
  String get studyCorrectOption => '正確答案';

  @override
  String get studyMyAnswer => '你當時的答案';

  @override
  String get studyBook => '錯題本';

  @override
  String get studyReminder => '每日複習提醒';

  @override
  String get studyReminderHint => '有題目需要複習時傳送推播，每天最多一則。';

  @override
  String get studyReminderHour => '提醒時間（台灣時間）';

  @override
  String get studyHotspots => '錯題熱點';

  @override
  String get studyHotspotsNone => '尚無足夠的作答可供統計';

  @override
  String studyWrongShare(int percent, int answered) {
    return '$percent% 答錯（$answered 人作答）';
  }

  @override
  String get err_review_errNotDue => '此題尚未到複習時間';

  @override
  String get v_review_validation_options => '請選擇答案';

  @override
  String get v_review_validation_hour => '提醒時間不正確';

  @override
  String get v_review_validation_enabled => '提醒開關設定不正確';

  @override
  String get studyCountdown => '考試倒數';

  @override
  String get studyCountdownEmpty => '新增考試日期後，系統將安排考前兩週的複習時段。作業截止日將自動列出。';

  @override
  String get studyToday => '今天';

  @override
  String studyDaysLeft(int days) {
    return '還有 $days 天';
  }

  @override
  String get studySessions => '建議複習時段（避開你的課表）';

  @override
  String get studyAddExam => '新增考試日期';

  @override
  String get studyRemoveExam => '刪除這個考試日期';

  @override
  String get studyExamName => '考試名稱';

  @override
  String get studyExamDate => '選擇日期';

  @override
  String get studyAddToCalendar => '加入行事曆（.ics）';

  @override
  String get err_review_errTooManyExams => '考試日期數量已達上限，請先刪除部分項目';

  @override
  String get err_qset_errTooMany => '題目集數量已達上限，請先刪除不需要的題目集';

  @override
  String get err_qset_errShareNotFound => '此分享連結無效，或已停止分享';

  @override
  String get err_qset_errStorageFull => '題目集的總容量已滿，請先刪除不需要的題目集或題目';

  @override
  String get v_qset_validation_duplicateItem => '題目重複，請重新整理後再試';

  @override
  String get v_qset_validation_itemIds => '請選擇這份題目集裡的題目';

  @override
  String get v_qset_validation_items => '題目格式不正確';

  @override
  String get v_qset_validation_optionId => '選項資料不正確，請重新整理後再試';

  @override
  String get v_qset_validation_progress => '練習結果格式不正確';

  @override
  String get v_qset_validation_title => '名稱需為 1 到 100 個字';

  @override
  String get v_qset_validation_tooManyItems => '超過每份題目集的題數上限';

  @override
  String get v_review_validation_examTitle => '請輸入考試名稱（100 字以內）';

  @override
  String get v_review_validation_examAt => '考試時間不正確';

  @override
  String get reportTitle => '課後報告';

  @override
  String get reportEmpty => '尚無可統計的課堂。上課期間開放的題目結束後，報告將顯示於此。';

  @override
  String get reportSession => '選擇課堂';

  @override
  String reportActivities(int count) {
    return '$count 道題目';
  }

  @override
  String reportSummary(String participation, String correct, int students) {
    return '參與率 $participation · 答對率 $correct · 全班 $students 人';
  }

  @override
  String get reportTimeline => '課堂節奏';

  @override
  String reportMinute(int minute) {
    return '第 $minute 分鐘';
  }

  @override
  String reportAnswered(int count) {
    return '$count 人作答';
  }

  @override
  String get reportSuppressed => '匿名作答人數不足，不顯示答對率';

  @override
  String get reportMisconceptions => '迷思概念排行';

  @override
  String reportPicks(int count) {
    return '被選 $count 次';
  }

  @override
  String get reportGainTitle => '前後測比較';

  @override
  String get reportPre => '前測';

  @override
  String get reportPost => '後測';

  @override
  String reportGain(String pre, String post, int matched) {
    return '答對率 $pre → $post（兩題都作答的 $matched 人）';
  }

  @override
  String reportGainNormalised(int percent) {
    return '標準化學習增益 $percent%';
  }

  @override
  String get reportNotComparable => '這兩題無法逐人比較（匿名設定不同，或為分組作答）';

  @override
  String get reportGainTooFew => '兩題皆作答的學生少於 5 人，不顯示結果';

  @override
  String get patternsTitle => '建議檢視的作答';

  @override
  String get patternsNotice => '僅供複查。以下提示依作答型態計算，不代表作弊，也不影響分數。可能原因包括作答時間不足、放棄作答，或僅準備部分範圍。學生無法查看此頁面。';

  @override
  String patternsTooFew(int min) {
    return '交卷人數未達 $min 人，資料不足，無法與全班比較。';
  }

  @override
  String patternsNone(int total) {
    return '$total 份考卷中沒有建議檢視的項目。';
  }

  @override
  String patternsCount(int count, int total) {
    return '$total 份考卷中有 $count 份建議檢視';
  }

  @override
  String get patternsOpenPaper => '查看考卷';

  @override
  String get patternFast => '作答時間偏短';

  @override
  String patternFastWhy(String seconds, String median, int scored, int correct) {
    return '平均每題 $seconds 秒，全班中位數是 $median 秒。自動計分的 $scored 題中答對 $correct 題。';
  }

  @override
  String get patternSamePosition => '連續選同一個位置';

  @override
  String patternSamePositionWhy(int run, int position, int correct) {
    return '連續 $run 題單選題都選畫面上的第 $position 個選項，其中答對 $correct 題。';
  }

  @override
  String get patternReversed => '容易的題目答錯、較難的題目答對';

  @override
  String patternReversedWhy(int easy, int easyCorrect, int hard, int hardCorrect) {
    return '全班答對率較高的 $easy 題中答對 $easyCorrect 題，答對率較低的 $hard 題中答對 $hardCorrect 題。';
  }

  @override
  String get v_activities_validation_hotspotRegion => '熱點區域的設定不正確';

  @override
  String get v_activities_validation_hotspotTolerance => '容許誤差需介於 0% 到 10%';

  @override
  String get v_activities_validation_hotspotTooManyRegions => '正確區域最多 10 個';

  @override
  String get v_activities_validation_hotspotType => '僅熱點題可設定正確區域';

  @override
  String get v_activities_validation_hotspotImageRequired => '熱點題需要一張題目圖片';

  @override
  String get v_exam_validation_hotspotKeyRequired => '考卷的熱點題需要至少一個正確區域';

  @override
  String get v_qimport_validation_typeNeedsEditor => '此題型不支援匯入，請在題目編輯器中建立';

  @override
  String get actTypeHotspot => '熱點';

  @override
  String get actTypeUnknown => '新題型';

  @override
  String get hotspotImageLabel => '熱點題圖片';

  @override
  String get hotspotNeedsImage => '請先上傳題目圖片，再標示正確區域';

  @override
  String get hotspotEditorHint => '點選圖片以加入正確區域。學生點選任一區域內即為答對；考卷至少須設定一個區域。';

  @override
  String get hotspotCircle => '圓形';

  @override
  String get hotspotRect => '矩形';

  @override
  String get hotspotSmall => '小';

  @override
  String get hotspotMedium => '中';

  @override
  String get hotspotLarge => '大';

  @override
  String hotspotRegionCount(int count) {
    return '正確區域 $count 個';
  }

  @override
  String get hotspotRemoveLast => '移除最後一個';

  @override
  String get hotspotTolerance => '容許誤差（區域外仍視為正確的距離，以圖片寬度計）';

  @override
  String get hotspotTapHint => '點選圖片中的正確位置';

  @override
  String get itemTypeNeedsUpdate => '此題為新題型，請更新 App（網頁版請重新整理）後再作答。';

  @override
  String get actTypeNumeric => '數值';

  @override
  String get numericYourAnswer => '你的答案（數字）';

  @override
  String get numericNotNumber => '請輸入數字';

  @override
  String numericExpected(String value) {
    return '正確答案：$value';
  }

  @override
  String numericEditorHint(String example) {
    return '在題目中輸入 $example 以代入變數，每位學生將取得不同的數值。';
  }

  @override
  String get numericName => '變數';

  @override
  String get numericMin => '最小';

  @override
  String get numericMax => '最大';

  @override
  String get numericStep => '間隔';

  @override
  String get numericDecimals => '小數位';

  @override
  String get numericAddVariable => '新增變數';

  @override
  String get numericRemoveVariable => '移除變數';

  @override
  String get numericFormula => '答案公式';

  @override
  String numericFormulaHint(String functions) {
    return '可用：$functions';
  }

  @override
  String get numericTolerance => '容許誤差';

  @override
  String get numericAbsolute => '絕對值';

  @override
  String get numericPercent => '百分比';

  @override
  String get numericPreview => '預覽三組數值';

  @override
  String get v_activities_validation_numericVariable => '變數設定不正確：名稱需以英文字母開頭且不重複，範圍與間隔要合理';

  @override
  String get v_activities_validation_numericTooManyVariables => '變數最多 8 個';

  @override
  String get v_activities_validation_numericFormula => '公式無法解讀，請檢查括號、函式與變數名稱';

  @override
  String get v_activities_validation_numericTolerance => '容許誤差需為 0 以上的數字';

  @override
  String get v_activities_validation_numericNotFinite => '部分數值組合無法計算出結果（例如除以零或負數開根號）';

  @override
  String get v_activities_validation_numericType => '僅數值題可設定公式';

  @override
  String get v_activities_validation_numericPlaceholder => '題目包含未定義的變數';

  @override
  String get v_activities_validation_numericRequired => '請設定答案公式';

  @override
  String get v_activities_validation_numericNotAnonymous => '數值題無法匿名作答（每位學生的數值不同，可能識別出作答者）';

  @override
  String get clusterTitle => '答案分群';

  @override
  String get clusterOpen => '分群';

  @override
  String clusterCount(int n) {
    return '$n 則';
  }

  @override
  String clusterSummary(int total, int groups, int pool, int percent) {
    return '$total 則答案 · $groups 群 · 未分類 $pool 則（$percent%）';
  }

  @override
  String get clusterRuleNote => '依用字相似度分群，不判讀語意：語意相同但用字不同的答案可能分開，用字相近但意思不同的答案可能歸為同群。請自行確認。';

  @override
  String clusterSkipped(int n) {
    return '另有 $n 則超過上限，未納入分群';
  }

  @override
  String get clusterRefresh => '重新載入答案';

  @override
  String get clusterRegroup => '重新分群';

  @override
  String get clusterRegroupConfirm => '重新分群將清除手動合併與移動的結果。確定要重新分群嗎？';

  @override
  String get clusterWall => '投影釘選的群組';

  @override
  String get clusterPoll => '轉為追問投票';

  @override
  String get clusterPollAfterClose => '停止作答後才能轉為追問投票，以避免尚未作答的學生看到他人的答案。';

  @override
  String get clusterPollWarning => '以下文字取自學生的回答，開放投票後全班皆可查看。請先移除可識別個人身分的內容。建立後不會自動開放作答。';

  @override
  String get clusterPollPrompt => '你最同意哪一個說法？';

  @override
  String get clusterPollQuestion => '題目';

  @override
  String clusterPollOption(int n) {
    return '選項 $n';
  }

  @override
  String get clusterPollCreate => '建立題目';

  @override
  String get clusterPollCreated => '已建立投票題，請到題目清單開放作答';

  @override
  String get clusterKeywordLabel => '自訂關鍵詞（含這個詞的答案歸成一群）';

  @override
  String get clusterKeywordAdd => '加入關鍵詞';

  @override
  String clusterKeywordGroup(String word) {
    return '關鍵詞「$word」';
  }

  @override
  String get clusterMixed => '此群組包含否定、數字或增減方向不同的答案，請逐則確認';

  @override
  String get clusterPin => '釘選';

  @override
  String get clusterUnpin => '取消釘選';

  @override
  String get clusterMerge => '合併群組';

  @override
  String clusterMergeInto(String name) {
    return '併入「$name」';
  }

  @override
  String get clusterMove => '移動這則答案';

  @override
  String clusterMoveTo(String name) {
    return '移到「$name」';
  }

  @override
  String get clusterMoveNew => '拆分為新群組';

  @override
  String get clusterMovePool => '移到未分類';

  @override
  String get clusterShowAnswers => '顯示全部答案';

  @override
  String get clusterHideAnswers => '收合';

  @override
  String clusterPool(int n, int percent) {
    return '未分類 $n 則（$percent%）';
  }

  @override
  String get clusterAssign => '全部指派到最接近的群組';

  @override
  String clusterAssigned(int n) {
    return '已指派 $n 則，其餘答案與現有群組無共同用字';
  }

  @override
  String get clusterEmpty => '尚無可分群的文字答案';

  @override
  String get clusterGradeToggle => '依相似答案分群批改';

  @override
  String get clusterGradeNote => '群組分數僅填入各學生的分數欄作為草稿，點選「儲存」後才會生效。已手動批改、已依正確答案給分或你已修改的欄位不會被覆蓋。儲存前請展開並逐則確認。';

  @override
  String clusterGroupNo(int n) {
    return '第 $n 群';
  }

  @override
  String get clusterGradeScore => '本群分數';

  @override
  String get clusterGradeFill => '填入本群（草稿）';

  @override
  String clusterGradeFilled(int n, int kept) {
    return '已填入 $n 則草稿，保留原分數 $kept 則';
  }

  @override
  String get clusterGradeMixedConfirm => '此群組包含否定、數字或增減方向不同的答案。確定要給予整個群組相同的分數嗎？';

  @override
  String get clusterGradeUndo => '復原上一次填入';

  @override
  String get reasonLabel => '理由（選填）';

  @override
  String get reasonHelper => '教師查看理由時不會顯示姓名。請勿填寫可識別個人身分的內容。';

  @override
  String get reasonAsk => '要求學生填寫理由';

  @override
  String reasonOpen(int n) {
    return '查看理由分群（$n 則）';
  }

  @override
  String reasonTooFew(int n, int min) {
    return '目前僅 $n 則理由。為避免識別作答者，至少須有 $min 則才會顯示。';
  }

  @override
  String get reasonAfterClose => '停止作答後即可查看理由';

  @override
  String get reasonTitle => '理由分群';

  @override
  String reasonChose(String options) {
    return '選 $options';
  }

  @override
  String get reasonEmpty => '沒有可以顯示的理由';

  @override
  String get v_explain_validation_reason => '理由最多 30 個字';

  @override
  String get v_explain_validation_enabled => '設定值不正確';

  @override
  String get notifyScoreChange => '考卷成績更正';

  @override
  String get corrTitle => '成績更正';

  @override
  String get corrIntro => '更正已結束考卷的單一題目。可先試算分數變動，確認前不會寫入任何資料。';

  @override
  String get corrQuestion => '題目';

  @override
  String get corrOpSetKey => '更正正確答案';

  @override
  String get corrOpAdd => '新增多解';

  @override
  String get corrOpFullCredit => '整題給滿分';

  @override
  String get corrFullCreditHint => '所有已交卷且作答範圍包含此題的學生皆得滿分（含空白作答），答對與否的紀錄不變。';

  @override
  String get corrCorrectOptions => '正確選項';

  @override
  String get corrAlsoAccept => '同時視為正確';

  @override
  String get corrAlreadyCorrect => '原為正確答案';

  @override
  String get corrAcceptedAnswers => '正確答案';

  @override
  String get corrOnePerLine => '一行一個答案';

  @override
  String get corrFormula => '公式';

  @override
  String get corrToleranceAbs => '絕對誤差';

  @override
  String get corrToleranceRel => '相對誤差';

  @override
  String get corrTolerance => '容許誤差';

  @override
  String get corrNeedKey => '請先填寫要更正的答案';

  @override
  String get corrPreview => '試算';

  @override
  String corrSummary(int papers, int changed, int up, int down) {
    return '$papers 份考卷中，$changed 人的分數將變動（加分 $up 人、減分 $down 人）';
  }

  @override
  String corrBlank(int count) {
    return '其中 $count 份這一題空白';
  }

  @override
  String get corrNoChange => '和目前的正確答案與分數相同，沒有需要套用的內容';

  @override
  String corrPendingWindows(int count) {
    return '仍有 $count 位學生的補考尚未結束。其作答將依更正後的答案計分，但不列入本次紀錄。';
  }

  @override
  String get corrWillNotify => '套用後，分數變動的學生將收到通知，並可查看更正前後的分數。';

  @override
  String get corrNotRevealed => '成績尚未公布，不會通知學生。公布後，學生可查看自己的更正紀錄。';

  @override
  String get corrExportsStale => '先前下載的成績檔不會自動更新，需要時請重新匯出。';

  @override
  String get corrManualTitle => '已人工評分的作答';

  @override
  String get corrManualHint => '預設保留人工分數；勾選的才改用更正後的分數。';

  @override
  String corrManualRow(String manual, String corrected) {
    return '人工 $manual 分，更正後為 $corrected 分';
  }

  @override
  String corrStudentRow(String name, String before, String after) {
    return '$name：總分 $before → $after';
  }

  @override
  String get corrFrozen => '這門課的名單已凍結，成績可能已經送交校務。套用後請自行確認是否需要辦理成績更正。';

  @override
  String get corrFrozenAck => '我了解，仍要更正';

  @override
  String get corrReason => '更正理由';

  @override
  String get corrReasonHint => '分數變動的學生可查看此說明';

  @override
  String get corrApply => '套用更正';

  @override
  String get corrConfirmTitle => '套用更正？';

  @override
  String corrConfirmBody(int count) {
    return '$count 位學生的分數將變動，並留下紀錄。';
  }

  @override
  String get corrApplied => '已套用更正';

  @override
  String get corrHistory => '更正紀錄';

  @override
  String get corrHistoryEmpty => '尚無更正紀錄';

  @override
  String corrChangedCount(int count) {
    return '$count 人分數變動';
  }

  @override
  String get corrWhileFrozen => '名單凍結期間';

  @override
  String corrReplacedManual(String score) {
    return '取代原人工分 $score';
  }

  @override
  String corrReasonShown(String reason) {
    return '理由：$reason';
  }

  @override
  String get corrMineTitle => '成績更正';

  @override
  String corrMineLine(int number, String before, String after, String totalBefore, String totalAfter) {
    return '第 $number 題 $before → $after 分，總分 $totalBefore → $totalAfter';
  }

  @override
  String get err_exam_errCorrectionUnsupported => '此題型不支援此項更正，請改用「更正正確答案」或「整題給滿分」';

  @override
  String get err_exam_errCorrectionNoChange => '沒有任何內容會改變';

  @override
  String get err_exam_errCorrectionStale => '作答或成績在試算後有變動，請重新試算';

  @override
  String get err_exam_errCorrectionRosterFrozen => '名單已凍結，請先勾選確認再套用';

  @override
  String get v_exam_validation_correctionKey => '更正的內容格式不正確';

  @override
  String get v_exam_validation_correctionReason => '請填寫更正理由（200 字以內）';

  @override
  String get v_exam_validation_correctionOverride => '選取的人工分數已不適用，請重新試算';

  @override
  String get qimpQtiHint =>
      '也可匯入 QTI 3.0／2.x／1.2 題庫（.zip 套件或單一 .xml，含圖片），最多 200 題、20 MB。智慧大師題庫的 QTI 1.2 格式亦可匯入，其分類將對應為章節與標籤。支援單選、多選、是非、填空與簡答；其他題型會在預覽中列出。';

  @override
  String qimpItem(int n) {
    return '第 $n 題';
  }

  @override
  String get qimpHasImage => '含圖片';

  @override
  String qimpSkipNote(int n) {
    return '$n 題無法匯入（原因列在下方），匯入時會略過。';
  }

  @override
  String qimpConfirmSkip(int n, int skipped) {
    return '匯入 $n 題（略過 $skipped 題）';
  }

  @override
  String qimpDoneSkipped(int n) {
    return '已略過 $n 題';
  }

  @override
  String qimpNoteTextKey(String answers) {
    return '正確答案不會匯入（只有考卷能自動批改）：$answers';
  }

  @override
  String qimpNoteTextKeyUnsupported(String answers) {
    return '這些答案無法自動批改，未匯入：$answers';
  }

  @override
  String qimpNoteImage(String file) {
    return '圖片無法使用，未匯入：$file';
  }

  @override
  String qimpNoteExtraImage(String file) {
    return '每題與每個選項只保留一張圖片，未匯入：$file';
  }

  @override
  String qimpNoteOptionLabel(String label) {
    return '選項只有圖片，文字補上「$label」';
  }

  @override
  String get qimpNoteFeedback => '作答回饋與評分說明不會匯入';

  @override
  String get qimpNoteMedia => '影音或嵌入內容不會匯入';

  @override
  String get qimpNoteTitle => '沒有題目內文，以標題代替';

  @override
  String get qimpNoteOther => '部分內容不會匯入';

  @override
  String get qimpNoteGroup => '原題目為分組作答，分組設定不會匯入';

  @override
  String get qimpNoteAnonymous => '原題目為匿名作答，匿名設定不會匯入';

  @override
  String qimpNoteCorrectUnmapped(String detail) {
    return '正確答案「$detail」無法對應至任何選項，未設定正確答案。請於匯入後確認並設定正確答案。';
  }

  @override
  String qimpNoteAnswers(String detail) {
    return '學生作答紀錄不會匯入（共 $detail 筆）';
  }

  @override
  String get qexpQti => '匯出題庫（QTI）';

  @override
  String qexpDone(int n) {
    return '已匯出 $n 題';
  }

  @override
  String qexpDoneSkipped(int n, int skipped) {
    return '已匯出 $n 題；$skipped 題的題型不支援匯出，清單在壓縮檔的 export-report.txt';
  }

  @override
  String get err_qimport_errTooLarge => '題庫套件解壓縮後超過大小上限（或檔案、圖片過多），請分批匯入';

  @override
  String get err_qimport_errExportTooLarge => '題庫過大，無法一次匯出。請先選擇章節再匯出。';

  @override
  String get err_qimport_errNothingToExport => '沒有可匯出的題目，請先建立或選取題目';

  @override
  String get v_qimport_validation_skipInvalid => '略過設定不正確';

  @override
  String get v_qimport_validation_qtiUnreadableItem => '這個題目檔無法讀取';

  @override
  String get v_qimport_validation_qtiMissingFile => '套件裡找不到這個題目檔';

  @override
  String get v_qimport_validation_qtiNoInteraction => '找不到作答欄位';

  @override
  String get v_qimport_validation_qtiMultipleInteractions => '一題有多個作答欄位（例如多個填空），不支援';

  @override
  String get v_qimport_validation_qtiUnsupportedType => '不支援的題型';

  @override
  String get v_qimport_validation_qtiEmptyOption => '有選項沒有可匯入的文字或圖片';

  @override
  String get v_qimport_validation_qtiFormula => '公式沒有附 LaTeX 原始碼，匯入會讓題目失真';

  @override
  String get v_qimport_validation_notQuestionFile => '此檔案為作答或出缺席紀錄，不是題目檔，無法匯入為題目。請改選題目檔案。';

  @override
  String get qchkNotice => '匯入檢核僅檢查重複、答案矛盾與格式殘留，不驗證題目內容的正確性（包含 AI 或其他來源的題目）。匯入前，請教師逐題審閱。';

  @override
  String qchkDuplicateInFile(String label) {
    return '和$label重複';
  }

  @override
  String qchkDuplicateInFileKey(String label) {
    return '與$label相同，但正確答案不同';
  }

  @override
  String qchkDuplicateInBank(String title) {
    return '題庫已有相同題目：$title';
  }

  @override
  String qchkDuplicateInBankKey(String title) {
    return '題庫已有相同題目，但正確答案不同：$title';
  }

  @override
  String get qchkNoKey => '未設定正確答案（調查題可忽略）';

  @override
  String get qchkAllCorrect => '多選題的每個選項都是正確答案';

  @override
  String qchkConflictingOptions(String letters) {
    return '選項 $letters 內容相同，但正確與否的設定不同';
  }

  @override
  String get qchkAnswerInText => '題目或選項中可能包含答案';

  @override
  String get qchkOptionPrefix => '選項開頭包含編號（A.、1.），將與系統編號重複顯示';

  @override
  String get qchkMarkdown => '包含 Markdown 符號（**、```、#），將以原始文字顯示';

  @override
  String get qchkOther => '請檢查這一題';

  @override
  String get err_earlyWarning_errNotListed => '這位學生目前沒有可確認的原因，請重新整理名單';

  @override
  String get err_earlyWarning_errNothingConfirmed => '尚無已確認的學生可供交接';

  @override
  String get v_earlyWarning_validation_noteTooLong => '說明最多 500 字';

  @override
  String get ewTitle => '第 4 週預警草稿';

  @override
  String get ewIntro => '此草稿依出席、作答、答對與繳交紀錄產生，不會通知任何人，也不影響成績。僅經你確認的學生會列入導師交接單。';

  @override
  String ewWeek(int week) {
    return '自本課程最早的紀錄起算，目前為第 $week 週。';
  }

  @override
  String ewWeekEarly(int week) {
    return '目前為第 $week 週（自最早的紀錄起算），紀錄尚少，建議於第 4 週後查看。';
  }

  @override
  String get ewNoData => '這門課尚無可判斷的紀錄。';

  @override
  String ewTabPending(int n) {
    return '待確認 $n';
  }

  @override
  String ewTabConfirmed(int n) {
    return '已確認 $n';
  }

  @override
  String ewTabExcluded(int n) {
    return '已排除 $n';
  }

  @override
  String get ewEmptyPending => '沒有待確認的學生';

  @override
  String get ewEmptyConfirmed => '尚未確認任何學生';

  @override
  String get ewEmptyExcluded => '沒有排除任何學生';

  @override
  String get ewConfirm => '確認';

  @override
  String get ewExclude => '排除';

  @override
  String get ewUndo => '改回待確認';

  @override
  String get ewConfirmWithNote => '確認並加上說明';

  @override
  String get ewEditNote => '編輯說明';

  @override
  String get ewNote => '給導師的說明';

  @override
  String get ewNoteHelper => '內容將原樣列於交接單，請僅填寫導師需要的資訊。';

  @override
  String get ewRuleCorrectRate => '答對率過低';

  @override
  String ewValueCorrectRate(String value, String threshold) {
    return '最近答對率 $value%（門檻 $threshold%）';
  }

  @override
  String ewRecords(int n) {
    return '依據 $n 筆紀錄';
  }

  @override
  String ewMoreRecords(int n) {
    return '另有 $n 筆較早的紀錄';
  }

  @override
  String get ewRecordAttendance => '點名';

  @override
  String get ewRecordActivity => '題目';

  @override
  String get ewRecordAssignment => '作業';

  @override
  String ewDecidedBy(String name, String date) {
    return '$name 於 $date 決定';
  }

  @override
  String ewNewRules(String rules) {
    return '決定後新增的原因：$rules';
  }

  @override
  String get ewExport => '下載導師交接單（CSV）';

  @override
  String get ewExportHint => '只含已確認的學生：學號、姓名、原因、你的說明、確認日期與確認教師。下載會留下紀錄，請只交給該生的導師。';

  @override
  String get ewExported => '已下載交接單';

  @override
  String get actTypeOrdering => '排序';

  @override
  String get orderingEditorHint => '依正確順序輸入 4–6 個步驟，學生作答時會隨機排列。僅供課堂診斷，不計分。';

  @override
  String orderingStep(int n) {
    return '步驟 $n';
  }

  @override
  String orderingStepUp(int n) {
    return '步驟 $n 上移';
  }

  @override
  String orderingStepDown(int n) {
    return '步驟 $n 下移';
  }

  @override
  String orderingRemoveStep(int n) {
    return '刪除步驟 $n';
  }

  @override
  String get orderingAddStep => '新增步驟';

  @override
  String get orderingInterchangeable => '順序可互換';

  @override
  String get orderingInterchangeableHint => '先後順序不影響正確性的步驟，請勾選「順序可互換」。僅限一組，且須相鄰。';

  @override
  String get orderingAnswerHint => '拖曳卡片或用上下按鈕排出順序，移動過卡片後即可送出。可以標記一個最不確定的步驟。';

  @override
  String orderingDrag(String step) {
    return '拖曳「$step」';
  }

  @override
  String orderingMoveUp(String step) {
    return '將「$step」上移';
  }

  @override
  String orderingMoveDown(String step) {
    return '將「$step」下移';
  }

  @override
  String get orderingUnsure => '最不確定';

  @override
  String get orderingCorrectOrder => '正確順序';

  @override
  String get orderingAfterClose => '停止作答後顯示診斷';

  @override
  String get orderingAfterReveal => '公布後顯示診斷';

  @override
  String get orderingReversedTitle => '最常被顛倒的相鄰步驟';

  @override
  String orderingReversedPair(String first, String second) {
    return '「$first」應排在「$second」之前';
  }

  @override
  String get orderingNoReversed => '沒有相鄰步驟順序顛倒的作答。';

  @override
  String get orderingStepRateTitle => '各步驟位置正確的比例';

  @override
  String get orderingDistanceTitle => '與正確順序的差異';

  @override
  String get orderingDistanceZero => '完全正確';

  @override
  String get orderingDistanceNear => '有 1–2 對順序相反';

  @override
  String get orderingDistanceFar => '有 3 對以上順序相反';

  @override
  String orderingPeople(int n, int percent) {
    return '$n 人（$percent%）';
  }

  @override
  String orderingUnsureCount(int n) {
    return '$n 人最不確定';
  }

  @override
  String orderingPartialPreview(int percent) {
    return '部分給分預覽：全班平均 $percent%（僅供參考，不計分）';
  }

  @override
  String get orderingRerun => '同題重排';

  @override
  String get v_activities_validation_orderingDisabled => '目前未開放排序題';

  @override
  String get v_activities_validation_orderingDuplicate => '步驟不可重複';

  @override
  String get v_activities_validation_orderingInterchangeable => '可互換的步驟須為一組相鄰的步驟，至少兩個，且不可為全部步驟';

  @override
  String get v_activities_validation_orderingRequired => '請輸入排序步驟';

  @override
  String get v_activities_validation_orderingStep => '每個步驟都要填寫，最多 200 字';

  @override
  String get v_activities_validation_orderingStepCount => '排序題需要 4 到 6 個步驟';

  @override
  String get v_activities_validation_orderingType => '僅排序題可設定步驟';

  @override
  String get v_exam_validation_orderingNotInExam => '排序題僅供課堂診斷、不計分，無法加入考卷';

  @override
  String get safetyReportReply => '檢舉這則留言';

  @override
  String get safetyReportQuestion => '檢舉這個提問';

  @override
  String get safetyReportUser => '檢舉此使用者';

  @override
  String get safetyReportHint => '教師與 UniCou 團隊將收到此檢舉，對方不會得知檢舉人身分。';

  @override
  String get safetyReportUserHint => 'UniCou 團隊將收到此檢舉，對方不會得知檢舉人身分。';

  @override
  String get safetyReasonSpam => '垃圾訊息或廣告';

  @override
  String get safetyReasonHarassment => '騷擾或霸凌';

  @override
  String get safetyReasonInappropriate => '不當內容';

  @override
  String get safetyReasonOther => '其他';

  @override
  String get safetyReportNote => '補充說明（選填）';

  @override
  String get safetyReportSend => '送出檢舉';

  @override
  String get safetyReportSent => '檢舉已送出';

  @override
  String get safetyBlock => '封鎖';

  @override
  String safetyBlockConfirm(String name) {
    return '封鎖後，「$name」將無法加你為好友或查看你的個人頁面，你也不會再看到對方在課程討論中的留言。對方不會收到通知。確定要封鎖嗎？';
  }

  @override
  String safetyBlocked(String name) {
    return '已封鎖「$name」';
  }

  @override
  String get safetyUnblock => '解除封鎖';

  @override
  String safetyUnblocked(String name) {
    return '已解除封鎖「$name」';
  }

  @override
  String get safetyYouBlocked => '你已封鎖此使用者';

  @override
  String get safetyBlockedListTitle => '已封鎖的使用者';

  @override
  String get safetyBlockedListHint => '已封鎖的使用者無法加你為好友或查看你的個人頁面';

  @override
  String get safetyBlockedEmpty => '沒有已封鎖的使用者';

  @override
  String get safetyCourseReports => '檢舉';

  @override
  String get safetyCourseReportsTitle => '學生的檢舉';

  @override
  String get safetyCourseReportsEmpty => '目前沒有待處理的檢舉';

  @override
  String get safetyResolve => '已處理';

  @override
  String get safetyReportOfReply => '討論留言';

  @override
  String get safetyReportOfQuestion => '提問牆的提問，請至提問牆查看並隱藏';

  @override
  String get safetyReportOfUser => '使用者';

  @override
  String get safetyReplyRemoved => '這則留言已刪除';

  @override
  String get safetyOpenTopic => '前往討論';

  @override
  String get passkeysTitle => '通行密鑰';

  @override
  String get passkeysEmpty => '尚未註冊通行密鑰';

  @override
  String passkeyCreated(String date) {
    return '建立於 $date';
  }

  @override
  String passkeyLastUsed(String date) {
    return '上次使用 $date';
  }

  @override
  String get passkeyNeverUsed => '從未使用';

  @override
  String get passkeyRenameTitle => '重新命名通行密鑰';

  @override
  String get passkeyRemoveTitle => '移除通行密鑰';

  @override
  String passkeyRemoveConfirm(String name) {
    return '移除「$name」後，將無法再以此通行密鑰登入。確定要移除嗎？';
  }

  @override
  String get passkeyRemove => '移除';

  @override
  String get passkeyRenamed => '已重新命名通行密鑰';

  @override
  String get passkeyRemoved => '已移除通行密鑰';

  @override
  String get passkeyAdd => '新增通行密鑰';

  @override
  String get passkeyAdded => '已新增通行密鑰';

  @override
  String get reauthPasskey => '使用通行密鑰';

  @override
  String get err_client_errPasskeyUnavailable => '這裡無法使用通行密鑰，請改用其他方式，例如帳號中心。';

  @override
  String get err_client_errPasskeyExists => '這個裝置已經有這個帳號的通行密鑰。';

  @override
  String liveShowAllResponses(int n) {
    return '顯示全部（$n）';
  }

  @override
  String liveWallLatest(int n, int total) {
    return '僅顯示最新 $n 則（共 $total 則）';
  }

  @override
  String get actNavGrade => '檢討與批改';

  @override
  String get actNavMonitor => '監控';

  @override
  String get actNavStats => '統計';

  @override
  String get actNavLabel => '題目頁面';

  @override
  String courseNewAnnouncements(int count) {
    return '$count 則新公告';
  }

  @override
  String courseNewMessages(int count) {
    return '$count 則新私訊';
  }

  @override
  String courseNewDiscussions(int count) {
    return '$count 則新討論';
  }

  @override
  String courseNewAssignments(int count) {
    return '$count 項待交作業';
  }

  @override
  String get courseNewSeparator => '、';

  @override
  String get actDraftPlayHint => '此題目仍為草稿，無法開放作答。請先儲存，儲存完成後即可開放作答。';

  @override
  String get actKindAll => '全部類型';

  @override
  String get actSearchEmpty => '沒有符合搜尋或篩選條件的題目';

  @override
  String studentNoMineClaimed(String no) {
    return '學號 $no 為自行填寫，尚未經教師確認。請聯絡教師確認，以免成績無法對應至本人帳號。';
  }

  @override
  String studentNoMineConflict(String no) {
    return '學號 $no 與名單中的另一筆資料衝突。請聯絡教師處理，以免成績記錄至其他帳號。';
  }

  @override
  String get faqStudentTitle => '學生常見問題';

  @override
  String get faqStudentJoinQ => '如何加入課程？';

  @override
  String get faqStudentJoinA => '請向教師取得加課碼，於首頁或「課程」點選「加入課程」並輸入加課碼。加入時請填寫學校核發的學號，教師將以學號核對名單。';

  @override
  String get faqStudentNoQ => '學號顯示待確認或衝突時，應如何處理？';

  @override
  String get faqStudentNoA => '學號僅能由教師確認或更正，請聯絡教師處理。確認前，成績可能無法對應至本人帳號。';

  @override
  String get faqStudentSebQ => '為何考試需要安裝 Safe Exam Browser（SEB）？';

  @override
  String get faqStudentSebA => '教師已為本次考試啟用考試防護。SEB 將於作答期間限制切換至其他程式與網站。請於考試前安裝並測試開啟；無法安裝時，請事先聯絡教師，勿於開考時才處理。';

  @override
  String get faqStudentMissingQ => '找不到課程或考試時，應如何處理？';

  @override
  String get faqStudentMissingA => '請先確認已以加課碼加入正確課程，再查看課程中的「即時」與「考試」。仍未顯示時，請聯絡教師確認課程與開放時間。';

  @override
  String get sebGateWhy => '教師已為本次考試啟用考試防護，SEB 將於作答期間限制切換至其他程式與網站。請於考試前安裝並測試開啟；無法安裝時，請事先聯絡教師，勿於開考時才處理。';

  @override
  String get emptyClearFilters => '清除搜尋與篩選';

  @override
  String get emptyStudentExamHint => '考試開始前，請確認已加入正確課程。';

  @override
  String get emptyNoPermissionHint => '如需使用此頁面，請聯絡課程教師。';

  @override
  String get emptyHiddenHint => '對方公開後，才能查看此內容。';

  @override
  String get emptyGoRoster => '前往名單';

  @override
  String get emptyRosterHint => '請至「學生與成績」的「學生名單」匯入名單或加入學生。';

  @override
  String get emptyEndedHint => '本次作答已結束。結果公布後，可於課程中查看。';

  @override
  String get emptyNotFoundHint => '請確認連結是否正確，或返回上一頁。';

  @override
  String get emptyTimetableStudentHint => '加入課程後，上課時間將顯示於此。';

  @override
  String get teacherApplyConfirmMessage => '確定要成為教師嗎？若需要審核，通過後才會啟用教師身分。';

  @override
  String get gradeNotReleased => '教師尚未開放平時成績。開放後，成績將顯示於此。';

  @override
  String get gradeLoadFailed => '平時成績讀取失敗。請檢查網路連線後重試。';

  @override
  String get onboardingStepCreateHint => '建立課程後，即可匯入名單並開放學生加入。';

  @override
  String get onboardingStepDone => '已完成';

  @override
  String get courseRemovedTitle => '本課程已不存在';

  @override
  String get courseRemovedHint => '本課程可能已被刪除。請回到課程列表，選擇其他課程。';

  @override
  String get courseForbiddenTitle => '你已無法存取本課程';

  @override
  String get courseForbiddenHint => '你的課程權限可能已被移除。如需恢復存取，請聯絡課程教師。';

  @override
  String get sebApplyPrevious => '套用上一份考卷的設定';

  @override
  String get sebApplyPreviousHint => '套用後請確認設定，再儲存。密碼與金鑰不會套用。';

  @override
  String get sebPreviousApplied => '已套用上一份考卷的設定。請確認後儲存。';

  @override
  String get sebAdvanced => '進階設定';

  @override
  String get sebAdvancedHint => '驗證方式、Safe Exam Browser 功能與其他選項。';

  @override
  String get statsEmptyGoActivities => '前往題目';

  @override
  String get disabledReasonBusy => '處理中，請稍候。';

  @override
  String get actSaveDisabledDrawGroups => '抽題組設定尚未完成。修正後即可儲存。';

  @override
  String get formRequired => '此欄位為必填';

  @override
  String get appearanceTitle => '外觀';

  @override
  String get appearanceLight => '淺色';

  @override
  String get appearanceDark => '深色';

  @override
  String get appearanceHint => '此設定僅保存在本裝置。';

  @override
  String get annDraftSaved => '草稿已保存在本裝置。';

  @override
  String get annDraftRestored => '已載入本裝置保存的草稿。';

  @override
  String get annDiscardDraft => '捨棄草稿';

  @override
  String get annDraftHint => '草稿僅保存標題與內容於本裝置，附件不包含在內。';

  @override
  String get hwGradeSaveNext => '儲存並批改下一位';

  @override
  String get drawTapToReveal => '點選即可直接顯示結果。';

  @override
  String errorRequestId(String id) {
    return '請求編號：$id';
  }

  @override
  String get notificationsTitle => '通知';

  @override
  String get notificationsUnreadLabel => '通知，有未讀通知';

  @override
  String get notificationsMarkAllRead => '全部標為已讀';

  @override
  String get notificationsAllRead => '已全部標為已讀';

  @override
  String get notificationsFilterAll => '全部';

  @override
  String get notificationsFilterUnread => '未讀';

  @override
  String get notificationsFilterRead => '已讀';

  @override
  String get notificationsAllCourses => '全部課程';

  @override
  String get notificationsEmpty => '目前沒有通知';

  @override
  String get notificationsEmptyUnread => '目前沒有未讀通知';

  @override
  String get notificationsEmptyRead => '目前沒有已讀通知';

  @override
  String get notifyPushEnabled => '推播通知';

  @override
  String get notifyPushEnabledHint => '關閉後，此帳號將不再接收推播通知。通知仍會保留於通知中心。';

  @override
  String get autoUpdateStopped => '已停止自動更新';

  @override
  String get courseTermsLoadFailed => '無法載入學期選項';

  @override
  String get navQuestions => '練習';

  @override
  String get questionsReview => '錯題複習';

  @override
  String get questionsMine => '我的題目';

  @override
  String get qsetEmpty => '目前沒有題目集';

  @override
  String get qsetEmptyHint => '建立題目，或匯入 Excel、CSV、QTI 檔案，即可在此練習。除非開啟分享，題目集僅本人可見。';

  @override
  String get qsetEmptyHintTeacher => '建立題目，或匯入 Excel、CSV、QTI 檔案，之後可選擇題目加入課程。除非開啟分享，題目集僅本人可見。';

  @override
  String get qsetImport => '匯入題目';

  @override
  String get qsetNew => '新增空白題目集';

  @override
  String get qsetName => '題目集名稱';

  @override
  String get qsetNameRequired => '請輸入名稱';

  @override
  String get qsetRename => '重新命名題目集';

  @override
  String qsetMenu(String title) {
    return '「$title」的更多操作';
  }

  @override
  String qsetCount(int n) {
    return '$n 題';
  }

  @override
  String qsetUpdated(String date) {
    return '更新於 $date';
  }

  @override
  String get qsetDeleteTitle => '刪除題目集';

  @override
  String qsetDeleteMessage(String title) {
    return '將刪除「$title」與練習結果，無法復原。已加入課程的題目不受影響。確定要刪除嗎？';
  }

  @override
  String get qsetDeleted => '已刪除題目集';

  @override
  String qsetImportLimits(int rows, int max) {
    return '每個檔案最多 $rows 題、每份題目集最多 $max 題；試算表最大 1 MB（CSV 請以 UTF-8 儲存），QTI 或 .zip 最大 20 MB。';
  }

  @override
  String get qsetImportQtiHint => '也可匯入 QTI 3.0、2.x 與 1.2 題庫（.zip 或單一 .xml），支援單選、多選、是非、填充與簡答。圖片會一起匯入。';

  @override
  String get qsetOpen => '開啟題目集';

  @override
  String get qsetEmptyItems => '此題目集沒有題目';

  @override
  String get qsetAddQuestion => '新增題目';

  @override
  String get qsetEditQuestion => '編輯題目';

  @override
  String qsetEditQuestionAt(int n) {
    return '編輯第 $n 題';
  }

  @override
  String get qsetDeleteQuestion => '刪除題目';

  @override
  String get qsetDeleteQuestionMessage => '將從題目集刪除此題與其練習結果，無法復原。確定要刪除嗎？';

  @override
  String qsetPictureLimit(int max) {
    return '題目集的圖片數量超過上限（$max 張）';
  }

  @override
  String get qsetPicturesFull => '題目集圖片的空間已滿，請先移除不需要的圖片';

  @override
  String get qsetPicturesBusy => '未完成的上傳過多，請稍後再試';

  @override
  String get qsetPicturePending => '圖片上傳完成後才能儲存；上傳失敗的請重試或移除。';

  @override
  String get qsetPart => '部分／章節';

  @override
  String get qsetPartNone => '未分部分';

  @override
  String qsetPartHeading(String name, int n) {
    return '$name（$n 題）';
  }

  @override
  String get qsetPartJump => '跳到部分';

  @override
  String get qsetPartRename => '重新命名這個部分';

  @override
  String get qsetPartsAll => '全部';

  @override
  String qsetPracticeParts(int n) {
    return '練習所選部分（$n 題）';
  }

  @override
  String qsetClearNotice(String date) {
    return '已超過一年未開啟，將於 $date 清除。開啟一次即可保留。';
  }

  @override
  String qsetAddPictures(int n) {
    return '會一併複製 $n 張圖片';
  }

  @override
  String qsetAddMax(int n) {
    return '一次最多加入 $n 題';
  }

  @override
  String qsetFull(int max) {
    return '每份題目集最多 $max 題';
  }

  @override
  String get qsetConflict => '此題目集已在其他地方修改，畫面已更新為最新內容。請確認後再儲存一次。';

  @override
  String get qsetPractice => '練習';

  @override
  String qsetPracticeAll(int n) {
    return '全部（$n）';
  }

  @override
  String qsetPracticeWrong(int n) {
    return '答錯題目（$n）';
  }

  @override
  String get qsetShuffle => '隨機順序';

  @override
  String get qsetLastRight => '上次答對';

  @override
  String get qsetLastWrong => '上次答錯';

  @override
  String get qsetNoKey => '無正確答案';

  @override
  String qsetAccepted(String answers) {
    return '可接受的答案：$answers';
  }

  @override
  String get qsetYourAnswer => '你的答案';

  @override
  String get qsetUnscored => '此題沒有正確答案，不計對錯';

  @override
  String get qsetSelfAssess => '此題沒有正確答案，請自行判斷是否答對';

  @override
  String get qsetIWasRight => '我答對了';

  @override
  String get qsetIWasWrong => '我答錯了';

  @override
  String get qsetSkip => '略過';

  @override
  String get qsetFinish => '完成練習';

  @override
  String get qsetEndPractice => '結束練習';

  @override
  String qsetProgress(int i, int n) {
    return '第 $i 題，共 $n 題';
  }

  @override
  String get qsetResultTitle => '練習完成';

  @override
  String qsetResult(int right, int scored) {
    return '答對 $right 題，共 $scored 題計分';
  }

  @override
  String get qsetResultNone => '此次沒有計分的題目';

  @override
  String get qsetSaving => '正在儲存練習結果';

  @override
  String get qsetSaved => '練習結果已儲存';

  @override
  String get qsetSaveFailed => '練習結果未能儲存';

  @override
  String get qsetPracticeWrongAgain => '重新練習答錯題目';

  @override
  String get qsetBackToSet => '返回題目集';

  @override
  String get qsetCorrectAnswers => '可接受的答案';

  @override
  String get qsetCorrectAnswersHint => '每行輸入一個答案，不分大小寫；留空則於練習時自行判斷對錯。';

  @override
  String qsetCorrectOption(String letter) {
    return '選項 $letter 為正確答案';
  }

  @override
  String qsetRemoveOption(String letter) {
    return '移除選項 $letter';
  }

  @override
  String qsetTooManyAnswers(int max) {
    return '最多 $max 個可接受的答案';
  }

  @override
  String get qsetShare => '分享';

  @override
  String get qsetShared => '分享中';

  @override
  String get qsetShareTitle => '分享題目集';

  @override
  String get qsetShareIntro => '任何取得分享連結或 QR code 並登入的使用者，皆可查看你的名稱與所有題目，並儲存包含答案的副本。';

  @override
  String get qsetShareCopies => '副本各自獨立：後續修改不會同步至副本；停止分享後，已儲存的副本仍會保留。';

  @override
  String get qsetShareStart => '開啟分享';

  @override
  String get qsetShareQr => '題目集分享連結的 QR code';

  @override
  String get qsetShareRenew => '換新連結';

  @override
  String get qsetShareRenewConfirm => '目前的連結與 QR code 將立即失效。確定要換新連結嗎？';

  @override
  String get qsetShareRenewed => '已換新連結';

  @override
  String get qsetShareStop => '停止分享';

  @override
  String get qsetShareStopConfirm => '連結與 QR code 將立即失效；再次開啟分享時會產生新連結，已儲存的副本不受影響。確定要停止分享嗎？';

  @override
  String get qsetShareStopped => '已停止分享';

  @override
  String get sharedSetTitle => '分享的題目集';

  @override
  String sharedSetBy(String name) {
    return '$name 分享';
  }

  @override
  String get sharedSetHint => '儲存副本後即可練習，答案會包含在副本中。副本由你自行管理，與原題目集互不影響。';

  @override
  String get sharedSetSave => '儲存至我的題目集';

  @override
  String get sharedSetSaved => '已儲存至我的題目集';

  @override
  String get sharedSetGoneHint => '請向分享的人索取新的連結。';

  @override
  String get safetyReportSet => '檢舉這份題目集';

  @override
  String get qsetAddToCourse => '加入課程';

  @override
  String get qsetSelectQuestions => '選擇題目';

  @override
  String qsetSelected(int n) {
    return '已選 $n 題';
  }

  @override
  String get qsetSelectAll => '全選';

  @override
  String get qsetSelectNone => '取消全選';

  @override
  String get qsetCourse => '課程';

  @override
  String get qsetChapterNone => '不指定章節';

  @override
  String get qsetChapterLoadFailed => '無法載入章節，仍可加入但不指定章節';

  @override
  String qsetAdd(int n) {
    return '加入 $n 題';
  }

  @override
  String qsetAdded(int n, String course) {
    return '已將 $n 題加入「$course」';
  }

  @override
  String qsetKeysDropped(int n) {
    return '其中 $n 題問答題的可接受答案未帶入，只有考卷能設定問答題的答案。';
  }

  @override
  String get qsetOpenBank => '前往課程題庫';

  @override
  String get qsetHistory => '練習紀錄';

  @override
  String qsetHistoryScore(int right, int scored, int percent) {
    return '$right／$scored 題，$percent%';
  }

  @override
  String get qsetHistoryOnlyWrong => '僅練習答錯題目';

  @override
  String get qsetHistoryViaAi => '透過 AI 工具';

  @override
  String qsetHistoryAll(int n) {
    return '顯示全部（$n）';
  }

  @override
  String get qsetHistoryLess => '收合';

  @override
  String get qsetNoneMissed => '沒有答錯的題目';

  @override
  String get err_aiChanges_errAlreadyUndone => '此修改已還原';

  @override
  String get err_aiChanges_errCannotUndo => '這項修改無法還原';

  @override
  String get err_aiChanges_errChangedSince => '此項目之後又有修改，還原將覆蓋較新的內容，因此未還原。若較新的修改也來自 AI 工具，請先還原該項修改。';

  @override
  String get err_aiChanges_errUndoFailed => '無法還原這項修改，內容維持不變';

  @override
  String get aiNoticeTitle => '透過 AI 工具（MCP）修改';

  @override
  String aiNoticeMeta(int count, String time) {
    return '$count 項 · 最後修改 $time';
  }

  @override
  String aiNoticeMetaBy(int count, String name, String time) {
    return '$count 項 · $name最後修改於 $time';
  }

  @override
  String get aiNoticeShow => '查看修改';

  @override
  String get aiNoticeClose => '關閉提示';

  @override
  String get aiActionCreate => '已新增';

  @override
  String get aiActionEdit => '已編輯';

  @override
  String get aiActionDelete => '已刪除';

  @override
  String get aiUndo => '還原';

  @override
  String get aiUndone => '已還原';

  @override
  String get aiCannotUndo => '無法還原';

  @override
  String get aiUndoTitle => '還原這項修改？';

  @override
  String aiUndoCreate(String title) {
    return '「$title」由 AI 工具新增，還原後將會移除。';
  }

  @override
  String aiUndoEdit(String title) {
    return '「$title」將恢復為修改前的內容：';
  }

  @override
  String aiUndoDelete(String title) {
    return '「$title」將恢復為刪除前的內容：';
  }

  @override
  String get aiDismissTitle => '關閉提示？';

  @override
  String aiDismissMessage(int count) {
    return '$count 項修改將維持不變。關閉後，你的所有裝置都不再顯示此提示，直到 AI 工具有新的修改。';
  }

  @override
  String aiMark(String time) {
    return '透過 AI 工具（MCP）修改 · $time';
  }

  @override
  String get aiValueEmpty => '（空白）';

  @override
  String aiValueMany(int count) {
    return '$count 項';
  }

  @override
  String aiValueMore(int count) {
    return '還有 $count 位';
  }

  @override
  String get aiValueYes => '是';

  @override
  String get aiValueNo => '否';

  @override
  String aiFieldChange(String field, String before, String after) {
    return '$field：$before → $after';
  }

  @override
  String aiFieldOnly(String field, String value) {
    return '$field：$value';
  }

  @override
  String get ttHistoryTitle => '已刪除與已修改的課程';

  @override
  String get ttHistoryHint => '自行新增的課程在刪除或修改後保留 30 天，期間內可還原。';

  @override
  String get ttHistoryEmpty => '最近 30 天沒有已刪除或已修改的課程';

  @override
  String ttHistoryDeletedAt(String time) {
    return '$time 刪除';
  }

  @override
  String ttHistoryEditedAt(String time) {
    return '$time 修改前的內容';
  }

  @override
  String ttHistoryUntil(String date) {
    return '可還原至 $date';
  }

  @override
  String get ttHistoryRestore => '還原';

  @override
  String ttHistoryRestoreDeleted(String title, String when) {
    return '「$title」（$when）將加回課表。';
  }

  @override
  String ttHistoryRestoreEdited(String title, String when) {
    return '此課程將還原為「$title」（$when）。目前的內容會保留在此清單中。';
  }

  @override
  String ttHistoryRestored(String title) {
    return '已還原「$title」';
  }

  @override
  String get ttHistoryGone => '這個版本已無法還原，清單已更新';

  @override
  String get ttPersonalGone => '此課程已不在課表中，課表已更新';

  @override
  String get aiFieldTitle => '名稱';

  @override
  String get aiFieldBody => '內文';

  @override
  String get aiFieldDescription => '說明';

  @override
  String get aiFieldWeekday => '星期';

  @override
  String get aiFieldPeriodFrom => '開始節次';

  @override
  String get aiFieldPeriodTo => '結束節次';

  @override
  String get aiFieldLocation => '教室';

  @override
  String get aiFieldTeacher => '授課教師';

  @override
  String get aiFieldKind => '類型';

  @override
  String get aiFieldStatus => '狀態';

  @override
  String get aiFieldDue => '截止時間';

  @override
  String get aiFieldOpens => '開放時間';

  @override
  String get aiFieldCloses => '結束時間';

  @override
  String get aiFieldExamAt => '考試時間';

  @override
  String get aiFieldScore => '分數';

  @override
  String get aiFieldMaxScore => '滿分';

  @override
  String get aiFieldWeight => '比重';

  @override
  String get aiFieldComment => '評語';

  @override
  String get aiFieldLeaveType => '假別';

  @override
  String get aiFieldFolder => '章節';

  @override
  String get aiFieldGroup => '組別';

  @override
  String get aiFieldMembers => '成員';

  @override
  String get aiFieldStudentNo => '學號';

  @override
  String get aiFieldRole => '身分';

  @override
  String get aiFieldSemester => '學期';

  @override
  String get aiFieldPeriods => '節次表';

  @override
  String get aiFieldMeetings => '上課時間';

  @override
  String get aiFieldItems => '題目';

  @override
  String get aiFieldTags => '標籤';

  @override
  String get aiFieldVisible => '學生可見';

  @override
  String get aiFieldPinned => '置頂';

  @override
  String get aiFieldReleased => '公布成績';

  @override
  String get aiFieldDuration => '時間長度';

  @override
  String get aiFieldEnabled => '啟用';

  @override
  String get aiFieldLanguage => '語言';

  @override
  String get aiFieldStart => '開始日期';

  @override
  String get aiFieldEnd => '結束日期';

  @override
  String get aiFieldOrder => '排序';

  @override
  String get aiFieldInvites => '待加入的名單';

  @override
  String get aiFieldJoinCode => '加課碼';

  @override
  String get aiFieldJoinCodeOn => '加課碼啟用';

  @override
  String get aiFieldFrozen => '名單凍結';

  @override
  String get aiFieldItemNo => '題號';

  @override
  String get aiFieldReason => '原因';

  @override
  String get aiFieldNote => '備註';

  @override
  String get aiFieldWeights => '配分比重';

  @override
  String get aiFieldRule => '預警規則';

  @override
  String get aiFieldShared => '分享';

  @override
  String get aiFieldProgress => '練習進度';

  @override
  String get aiFieldSchool => '學校';

  @override
  String get aiFieldItemCount => '題數';

  @override
  String get aiFieldPush => '推播通知';

  @override
  String get aiFieldNotifyPrefs => '通知項目';

  @override
  String get aiFieldTimetableVisible => '課表公開範圍';

  @override
  String get aiFieldFriendRequests => '接受好友邀請';

  @override
  String get aiFieldOpen => '開放';

  @override
  String get aiFieldReplies => '開放留言';

  @override
  String get aiFieldHour => '提醒時刻（時）';

  @override
  String get aiFieldBanned => '停權';

  @override
  String get aiFieldArchived => '封存';

  @override
  String get aiFieldNotice => '公告';

  @override
  String get aiFieldOnTime => '準時時限（分鐘）';

  @override
  String get aiFieldLate => '遲到時限（分鐘）';

  @override
  String get aiFieldWeekdays => '上課日';

  @override
  String get aiFieldTimeOfDay => '點名時間';

  @override
  String get aiFieldSettings => '設定';

  @override
  String get aiFieldAuditing => '試聽生';

  @override
  String get aiFieldRevision => '允許修改';

  @override
  String get aiFieldUntil => '期限';

  @override
  String get aiFieldAutoOpen => '自動開放';

  @override
  String get aiFieldRecordLate => '記錄遲到';

  @override
  String get aiFieldOnHome => '顯示在學生首頁';

  @override
  String get aiFieldRegion => '學期地區';

  @override
  String get aiFieldExtraTime => '延長時間（秒）';

  @override
  String get aiFieldTimePercent => '作答時間（%）';

  @override
  String get aiFieldMakeupStart => '補考開始';

  @override
  String get aiFieldMakeupEnd => '補考結束';

  @override
  String get aiFieldDecision => '預警決定';

  @override
  String get aiFieldCareSent => '傳送關懷訊息';

  @override
  String get aiFieldByHand => '人工評分';

  @override
  String get aiFieldKeyBefore => '更正前的答案';

  @override
  String get aiFieldKeyAfter => '更正後的答案';

  @override
  String get aiFieldCorrection => '更正方式';

  @override
  String get aiFieldPeer => '互評設定';

  @override
  String get aiFieldExamSettings => '考試設定';

  @override
  String get aiFieldRadius => '點名範圍（公尺）';

  @override
  String get aiFieldDrawn => '抽出人數';

  @override
  String get aiFieldDrawScope => '抽籤範圍';

  @override
  String get aiFieldRevealed => '公布答案';

  @override
  String get aiFieldShowNames => '顯示姓名';

  @override
  String get aiFieldAnswerMode => '作答方式';

  @override
  String get aiFieldRun => '第幾輪';

  @override
  String get aiFieldImagesUntil => '照片保留至';

  @override
  String get aiFieldAnswered => '標為已回答';

  @override
  String get aiFieldHidden => '對學生隱藏';

  @override
  String get aiFieldReviewStep => '複習階段';

  @override
  String get aiFieldUsername => '使用者名稱';

  @override
  String get aiFieldUser => '使用者';

  @override
  String get aiFieldNumberState => '學號狀態';

  @override
  String get aiFieldNumberTaken => '加入時已有人使用的學號';

  @override
  String get aiFieldStudents => '學生';

  @override
  String get aiFieldIndividual => '個人作答';

  @override
  String get aiFieldDid => '動作';

  @override
  String get aiDidClassEnd => '結束這堂課';

  @override
  String get aiDidFeedback => '課堂回饋';

  @override
  String get aiDidFeedbackReset => '清除課堂回饋';

  @override
  String get aiDidPulse => '發起 30 秒理解度調查';

  @override
  String get aiDidPulseEnd => '提早結束理解度調查';

  @override
  String get aiDidQa => '提問牆';

  @override
  String get aiDidQaClear => '清空提問牆';

  @override
  String get aiDidQaQuestion => '提問牆上的提問';

  @override
  String get aiDidDraw => '抽籤';

  @override
  String get aiDidDiscuss => '開始同儕討論';

  @override
  String get aiDidRevote => '開始第二輪作答';

  @override
  String get aiDidFollowUp => '推送延伸題';

  @override
  String get aiFieldOther => '內容';

  @override
  String get aiTargetTimetable => '課表';

  @override
  String get aiTargetProfile => '個人設定';

  @override
  String get aiTargetNotifications => '通知設定';

  @override
  String get aiTargetPeriods => '節次表';

  @override
  String get aiTargetFriend => '好友';

  @override
  String get aiTargetBlock => '封鎖名單';

  @override
  String get aiTargetCalendar => '行事曆訂閱';

  @override
  String get aiTargetQuestionSet => '題庫';

  @override
  String get aiTargetReview => '複習';

  @override
  String get aiTargetStudyPlan => '讀書計畫';

  @override
  String get aiTargetSubmission => '繳交內容';

  @override
  String get aiTargetMembership => '課程成員身分';

  @override
  String get aiTargetAnnouncement => '公告';

  @override
  String get aiTargetDiscussion => '討論';

  @override
  String get aiTargetMessage => '私訊';

  @override
  String get aiTargetCourse => '課程設定';

  @override
  String get aiTargetFolder => '章節';

  @override
  String get aiTargetActivity => '題目或測驗';

  @override
  String get aiTargetAssignment => '作業';

  @override
  String get aiTargetGroup => '分組';

  @override
  String get aiTargetMember => '學生';

  @override
  String get aiTargetStaff => '教學團隊';

  @override
  String get aiTargetRoster => '名單';

  @override
  String get aiTargetLive => '課堂活動';

  @override
  String get aiTargetAttendance => '點名';

  @override
  String get aiTargetSchedule => '點名排程';

  @override
  String get aiTargetGrade => '成績';

  @override
  String get aiTargetGradeScheme => '成績計算方式';

  @override
  String get aiTargetAlert => '預警';

  @override
  String get aiTargetAdmin => '管理後台';

  @override
  String get aiTargetOther => '其他';

  @override
  String aiFieldChanged(String field) {
    return '$field：已變更';
  }

  @override
  String aiFieldPeriodsValue(int n) {
    return '第 $n 個節次';
  }

  @override
  String get importReportHint => '致理科技大學教師：請從教師課程資訊系統匯出點名表，支援 Excel、Word、RTF 與 CSV，不支援 PDF；座位表不含學生資料，無法使用。也可匯入 Zuvio 的出缺席檔。班級與出缺席紀錄不會匯入。';

  @override
  String get importFromChihlee => '已從學校報表讀取學號與姓名，班級與出缺席紀錄不會匯入。';

  @override
  String get importFromZuvio => '已從 Zuvio 出缺席檔讀取學號與姓名，學校信箱與出缺席紀錄不會匯入。';

  @override
  String importNoNames(int n) {
    return '$n 位學生沒有姓名，將以 Email 開頭的文字顯示。可在檔案中補上姓名後重新匯入。';
  }

  @override
  String importNoName(String name) {
    return '沒有姓名，將顯示為「$name」';
  }

  @override
  String importUnclearNames(int n) {
    return '有 $n 位的姓名含有無法辨識的字，以「〓」表示。請在檔案中改正這些姓名，再重新匯入。';
  }

  @override
  String get importNameUnclear => '姓名含有無法辨識的字';

  @override
  String get v_roster_validation_fileUnreadable => '無法讀取這個檔案，請重新下載後再試';

  @override
  String get v_roster_validation_fileUnsupported => '不支援這種檔案，請改用 Excel、CSV、Word 或 RTF 格式';

  @override
  String get v_roster_validation_fileNoStudents => '這個檔案沒有學生資料，請改匯出點名表';

  @override
  String get importMatchHint => '僅含學號的名單會與學生加入課程後自填的學號比對，不會建立帳號。請學生以自己的帳號與加課碼加入。';

  @override
  String get matchBanner => '此名單僅含學號，因此僅與已加入課程的學生比對，不會建立帳號或邀請。';

  @override
  String matchTotalMatched(int n) {
    return '已確認 $n';
  }

  @override
  String matchTotalConfirm(int n) {
    return '學號姓名相符 $n';
  }

  @override
  String matchTotalNameDiffers(int n) {
    return '姓名不同 $n';
  }

  @override
  String matchTotalNoName(int n) {
    return '無姓名待核對 $n';
  }

  @override
  String matchTotalConflicts(int n) {
    return '需到名單處理 $n';
  }

  @override
  String matchTotalNotJoined(int n) {
    return '尚未加入 $n';
  }

  @override
  String get matchStatusMatched => '學號已確認過';

  @override
  String get matchStatusConfirm => '學號與姓名相符';

  @override
  String matchStatusNameDiffers(String name) {
    return '姓名不同，帳號顯示為「$name」。請確認是同一人再勾選。';
  }

  @override
  String get matchStatusNoName => '名單沒有姓名，請核對';

  @override
  String get matchStatusConflict => '可能有多位學生使用此學號或姓名，請至名單處理';

  @override
  String get matchStatusNotJoined => '尚未加入課程，或尚未填寫學號';

  @override
  String matchSelectDiffers(int n) {
    return '全選姓名不同的 $n 位';
  }

  @override
  String matchSelectNoName(int n) {
    return '全選無姓名的 $n 位';
  }

  @override
  String matchConfirmButton(int n) {
    return '確認 $n 位的學號';
  }

  @override
  String get matchGroupsButton => '套用組別';

  @override
  String get matchMissingNote => '學生可能尚未填寫學號、填寫有誤，或不在此名單中。此處不會移除任何人。';

  @override
  String matchDone(int n) {
    return '已確認 $n 位學生的學號';
  }

  @override
  String matchChanged(int n) {
    return '$n 位學生的資料在預覽後有變動，尚未確認。請重新匯入以查看最新狀態。';
  }

  @override
  String get v_roster_validation_fileMissingColumns => '找不到學號或 Email 欄位，請檢查欄位名稱列';

  @override
  String get importIntroCsv => '請選擇 CSV 檔案（UTF-8）。標題列須包含「學號」（或 student_no）或「Email」欄位，也可僅含學號一欄。';

  @override
  String get importWebHint => 'Excel、Word、RTF，以及致理與 Zuvio 的檔案，請用瀏覽器開啟網頁版 UniCou 匯入。';

  @override
  String get v_roster_validation_fileNeedsWeb => '這個檔案不是 UTF-8 文字，請用瀏覽器開啟網頁版 UniCou 匯入';

  @override
  String get savedRosterTitle => '已保留的名單';

  @override
  String savedRosterInfo(int n, String date) {
    return '$n 位學生，$date 保留';
  }

  @override
  String savedRosterToConfirm(int n) {
    return '$n 位已加入的學生在保留的名單上，可以確認學號';
  }

  @override
  String get savedRosterNone => '目前沒有新的學號需要確認。';

  @override
  String get savedRosterCompare => '與名單比對';

  @override
  String get savedRosterDelete => '刪除保留的名單';

  @override
  String get savedRosterDeleteConfirm => '刪除後無法復原；需要時可重新匯入檔案，已確認的學號不受影響。確定要刪除嗎？';

  @override
  String get savedRosterKeepNote => '保留名單後，學生加入時無須重新選擇檔案即可比對，並由你確認。僅保存學號、姓名與組別；學期結束、課程封存或保留滿 210 天後刪除。新名單會取代先前保留的名單。';

  @override
  String get savedRosterKeep => '保留名單';

  @override
  String get savedRosterKept => '已保留這份名單。學生加入後，可以在匯入名單頁再次比對。';

  @override
  String get examMonitorGateNoFullscreen => '網頁版：本次考試要求全螢幕作答，但此瀏覽器不支援。題目仍會正常顯示，並記錄瀏覽器不支援全螢幕。';

  @override
  String get examMonitorGateAndroid => 'Android App：分割畫面、截圖（Android 14 以上）與螢幕錄影（Android 15 以上）';

  @override
  String get examMonitorGateIos => 'iOS App：與其他 App 並排（iPad）、截圖、螢幕錄影或鏡像投放';

  @override
  String get examMonitorGateBeat => '監控是否持續運作：約每分鐘回報一次；中斷的時間僅顯示為沒有資料，不列為可疑';

  @override
  String get examMonitorNotRecordedWeb => '不會記錄：貼上或複製的內容、截圖、螢幕錄影，以及在其他分頁或程式中的操作。';

  @override
  String get examMonitorNotRecordedApp => '不會記錄：複製貼上，以及在其他 App 中的操作。';

  @override
  String get examMonitorNotRecordedDesktop => '不會記錄：複製貼上、截圖、螢幕錄影，以及在其他程式中的操作。';

  @override
  String get examMonitorCaptureAndroid => '作答期間，系統會封鎖此畫面的截圖與錄影。';

  @override
  String get examMonitorCaptureWindows => '作答期間，UniCou 會要求 Windows 在截圖、錄影、螢幕分享與遠端協助中隱藏此視窗；實際效果依系統而定。';

  @override
  String get examFullscreenCovered => '本次考試須以全螢幕作答，進入全螢幕後才會顯示題目';

  @override
  String get examFullscreenRefused => '瀏覽器未進入全螢幕，題目仍會正常顯示；未處於全螢幕的時間會列入紀錄';

  @override
  String get examMonitorSignalPasteInternal => '貼上在本考卷複製的文字';

  @override
  String get examMonitorSignalNoFullscreen => '不在全螢幕';

  @override
  String get examMonitorSignalOther => '其他紀錄';

  @override
  String examMonitorSignalTotal(String duration) {
    return '共 $duration';
  }

  @override
  String examMonitorLeftNoReturn(String duration) {
    return '離開作答畫面 $duration，未收到返回紀錄';
  }

  @override
  String get examMonitorLeftUnknown => '離開作答畫面，時間長度不明';

  @override
  String get examMonitorAfterSubmit => '交卷後';

  @override
  String get examMonitorColData => '監控資料';

  @override
  String examMonitorDataNone(String duration) {
    return '沒有監控資料（$duration）';
  }

  @override
  String examMonitorDataGaps(String duration) {
    return '缺少 $duration 的資料';
  }

  @override
  String get examMonitorDataOk => '完整';

  @override
  String get examMonitorDataUnknown => 'App 未回報，無法判斷';

  @override
  String get examMonitorDataHelp => '沒有資料或資料中斷不代表作弊，可能原因包括網路不穩、裝置休眠、瀏覽器遭系統暫停，或 App 版本較舊。';

  @override
  String examMonitorLastSeen(String time) {
    return '最後回報 $time';
  }

  @override
  String examMonitorBlurTotal(String duration) {
    return '視窗失焦共 $duration';
  }

  @override
  String examMonitorNoFullscreenTotal(String duration) {
    return '不在全螢幕共 $duration';
  }

  @override
  String get examMonitorFullscreenUnsupported => '瀏覽器不支援全螢幕';

  @override
  String get examMonitorWhyLeave => '作答畫面有一段時間未在最前方。也可能是來電、系統通知或誤觸切換。';

  @override
  String get examMonitorWhyNoReturn => '離開後未再收到此裝置的返回紀錄。也可能是電力耗盡、連線中斷、關閉分頁或改用其他裝置。';

  @override
  String get examMonitorWhyMultiDevice => '同一份考卷曾在其他裝置或瀏覽器開啟。也可能是更換裝置，或清除過瀏覽器資料。';

  @override
  String get examMonitorWhyPaste => '貼上的文字並非在本考卷複製。也可能是在他處撰寫的草稿，或重新整理前在本考卷複製的內容。';

  @override
  String get examMonitorWhyFullscreenExit => '已離開考試要求的全螢幕。也可能是誤按 Esc、系統通知，或瀏覽器自動結束全螢幕。';

  @override
  String get examMonitorWhyMultiWindow => '考卷與其他 App 並排顯示。也可能是誤觸系統手勢，或裝置原本已處於分割畫面。';

  @override
  String get examMonitorWhyScreenshot => '系統回報有截圖。也可能是誤觸按鍵。';

  @override
  String get examMonitorWhyRecording => '系統回報畫面正在錄影或投放。也可能是裝置原本已投放至其他螢幕。';

  @override
  String get examMonitorSignalPicker => '開啟相機、相簿或檔案視窗上傳作答';

  @override
  String examMonitorPickerTotal(String duration) {
    return '上傳用的相機或檔案視窗共 $duration';
  }

  @override
  String examMonitorAfterSubmitTotals(String facts) {
    return '交卷後（仍可修改時）：$facts';
  }

  @override
  String examMonitorAfterLeaves(int count, String duration) {
    return '離開作答畫面 $count 次，共 $duration';
  }

  @override
  String examMonitorAfterSignals(int count) {
    return '其他紀錄 $count 筆';
  }

  @override
  String get sebAlwaysFullscreen => '考試固定以全螢幕顯示，學生無法縮小或切換為視窗模式。';

  @override
  String get tatAlwaysLocked => 'Take a Test 一律鎖定電腦並固定全螢幕，學生無法縮小或切換至其他程式。';

  @override
  String get outboxExamSavedAll => '考試時間已到。伺服器已儲存你的答案，並以此計分。';

  @override
  String get outboxExamSavedOnly => '此次交卷未送達。計分以伺服器上已儲存或已交出的答案為準，此裝置上未送達的修改不會計入。如有疑問，請聯絡教師。';

  @override
  String get appearanceToLight => '切換為淺色';

  @override
  String get appearanceToDark => '切換為深色';

  @override
  String get examEntryIntro => '開始作答前，請確認你的個人資料與考試資訊。';

  @override
  String get examEntryName => '姓名';

  @override
  String get examEntryStudentNo => '學號';

  @override
  String get examEntryStudentNoNone => '未設定';

  @override
  String get examEntryAccount => '帳號';

  @override
  String get examEntryQuestions => '題數';

  @override
  String get examEntryEnds => '截止時間';

  @override
  String get examEntryNoLimit => '不限時';

  @override
  String get examEntryClock => '停留在此頁時，作答時間仍會繼續倒數。';

  @override
  String get examEntryStart => '開始作答';

  @override
  String get examEntryLeave => '不是你本人？離開考試';

  @override
  String get examPageSize => '每頁題數';

  @override
  String get examPageSizeAll => '全部同一頁';

  @override
  String get examPageSizeOwn => '自訂題數';

  @override
  String get examPageSizeOwnLabel => '自訂每頁題數（1 至 50）';

  @override
  String get examSetTiming => '計時方式';

  @override
  String get examSetTimingPersonal => '各自計時';

  @override
  String get examSetTimingClass => '全班同時結束';

  @override
  String get examSetTimingPersonalHint => '從每位學生按下「開始作答」起算，晚開始的學生也有完整的作答時間。';

  @override
  String get examSetTimingClassHint => '從開放作答起算，全班在同一時間結束，晚開始的學生時間較少。';

  @override
  String get examSetTimingPersonalNoLimit => '未限制作答時間：不倒數，學生可作答到最晚結束時間，或教師結束考試為止。';

  @override
  String get examSetTimingClassNoLimit => '未限制作答時間：不倒數，學生可作答到教師結束考試為止。';

  @override
  String get examSetLatestEnd => '最晚結束時間（選填）';

  @override
  String get examSetLatestEndNone => '未設定';

  @override
  String get examSetLatestEndHint => '考試將於此時間結束，較晚開始的學生僅能使用剩餘時間。未設定時，考試將進行至教師結束為止。以台北時間（UTC+8）計。';

  @override
  String get examSetLatestEndPast => '最晚結束時間必須晚於現在';

  @override
  String get examSetReview => '考試後學生可查看的內容';

  @override
  String get examSetReviewFull => '題目、作答、正確答案與詳解';

  @override
  String get examSetReviewPaper => '題目與自己的作答';

  @override
  String get examSetReviewScore => '僅總分';

  @override
  String get examSetReviewFullHint => '交卷後可查看題目與自己的作答；公布結果後，另可查看得分、正確答案與詳解。';

  @override
  String get examSetReviewPaperHint => '交卷後可查看題目與自己的作答；公布結果後，另可查看總分與各題得分。不提供正確答案與詳解。';

  @override
  String get examSetReviewScoreHint => '交卷後無法查看題目與自己的作答；公布結果後，僅可查看總分。';

  @override
  String get examSetScoreOnSubmit => '交卷後立即顯示分數';

  @override
  String get examSetScoreOnSubmitHint => '僅計入自動批改的題目，並註明待教師批改的題數。公布結果前不會顯示正確答案。';

  @override
  String get examTeachClassEndTitle => '最晚結束時間已過';

  @override
  String get examTeachClassEndBody => '請設定新的最晚結束時間；留空時，考試會進行到教師結束為止。';

  @override
  String get examTeachReopenNote => '已經開始的學生仍從原本的開始時間起算，不會重新計時。';

  @override
  String get examTeachScheduleWhole => '整場開放時間（到時全班結束）';

  @override
  String examTeachScheduleEach(String length) {
    return '每位學生的作答時間仍是 $length，從各自開始起算。';
  }

  @override
  String get examTeachScheduleEarlier => '與最晚結束時間不同時，以較早的為準。';

  @override
  String get examTeachScheduleEndPast => '最晚結束時間必須晚於開放時間';

  @override
  String examTeachMinutes(int n) {
    return '$n 分鐘';
  }

  @override
  String examTeachEach(String length) {
    return '每人 $length';
  }

  @override
  String examTeachLatestEnd(String time) {
    return '最晚 $time 結束';
  }

  @override
  String get examTeachOwnTimeNote => '從各自開始作答起算，每位學生的結束時間不同。';

  @override
  String examTeachExtend(int n) {
    return '每人加 $n 秒';
  }

  @override
  String get examTeachExtendNote => '加時會延長每位學生的作答時間；若設有最晚結束時間，也會一併延後。已交卷或已收卷的考卷不會重新開放。';

  @override
  String get examTeachStopConfirm => '結束後，作答中的學生將立即停止作答（含作答時間尚未結束者），目前的答案會自動交卷，尚未開始的學生也無法作答。確定要結束嗎？';

  @override
  String get examTeachStopExtended => '其他學生將立即停止作答，包括作答時間尚未結束者。以下學生有延長時間，可繼續作答至：';

  @override
  String get examTeachStopKeepExtra => '結束，保留延長時間';

  @override
  String get examTeachRevealRunning => '部分學生的作答時間、延時或補考尚未結束，結束後才能公布結果。';

  @override
  String get examTeachTimeUp => '時間到，未交卷';

  @override
  String get examTeachExtraHint => '延長時間會加至該學生的作答時間；若設有最晚結束時間，也會一併延後。';

  @override
  String get examTeachMakeupHint => '自學生開始作答起算，可使用完整的作答時間，但不得超過補考時段。如需讓學生較晚開始，請將補考時段設定為長於作答時間。';

  @override
  String get examTeachMakeupHintNoLimit => '學生可作答到補考時段結束。';

  @override
  String get examTeachMakeupLength => '補考時段長度（分鐘，最多 180）';

  @override
  String get examTeachMakeupOpenHint => '補考進行中：延長時間會加到學生的作答時間，但不會超過補考時段結束。';

  @override
  String get examPagePrev => '上一頁';

  @override
  String get examPageNext => '下一頁';

  @override
  String examPageOf(int n, int total) {
    return '第 $n 頁，共 $total 頁';
  }

  @override
  String get examQuestionList => '題目一覽';

  @override
  String get examQuestionListHide => '收合題目一覽';

  @override
  String examQuestionListCount(int answered, int total) {
    return '題目一覽 $answered/$total';
  }

  @override
  String get examMark => '標記';

  @override
  String get examMarked => '已標記';

  @override
  String get examListAnswered => '已作答';

  @override
  String get examListUnanswered => '未作答';

  @override
  String get examReview => '檢查並交卷';

  @override
  String get examReviewTitle => '檢查作答';

  @override
  String examReviewMarked(int n) {
    return '已標記 $n 題';
  }

  @override
  String get examReviewClear => '所有題目皆已作答，沒有標記的題目。';

  @override
  String get examReviewHint => '點選題號可回到該題。';

  @override
  String get examReviewBack => '回到題目';

  @override
  String get examReceiptResults => '教師公布後可查看得分與詳解。';

  @override
  String get examReceiptSubmittedAt => '交卷時間';

  @override
  String get examReceiptAnswered => '已作答';

  @override
  String get examReceiptTotalPoints => '滿分';

  @override
  String get examReceiptEarlyScore => '目前得分';

  @override
  String get examReceiptMyAnswers => '我的作答';

  @override
  String get examMyDuration => '作答時間';

  @override
  String examMyDurationMinutes(int minutes) {
    return '$minutes 分鐘';
  }

  @override
  String examMyDurationSeconds(int minutes, int seconds) {
    return '$minutes 分 $seconds 秒';
  }

  @override
  String get examMyLatestEnd => '最晚結束時間';

  @override
  String get examMyClock => '開始作答後才會計時，停留在此頁不會扣除作答時間。';

  @override
  String examMyShort(int minutes) {
    return '距離最晚結束時間約剩 $minutes 分鐘。現在開始作答，作答時間將少於原定長度。';
  }

  @override
  String get examMyShortLast => '距離最晚結束時間不到 1 分鐘。';

  @override
  String get examMyResultsScore => '教師公布後可查看得分。';

  @override
  String get examMyResultsTotal => '教師公布後可查看總分。';

  @override
  String get examMyNoQuestions => '這份考試在作答結束後不顯示題目與作答內容。';

  @override
  String examMyEarlyPending(int n) {
    return '仍有 $n 題等待教師批改，得分可能變動。';
  }

  @override
  String examReviewUploading(int n) {
    return '$n 張圖片尚未上傳完成，現在交卷將不包含這些圖片';
  }

  @override
  String get examPictureLate => '此圖片於交卷後才上傳完成，未包含在已送出的考卷中。若交卷未成功，將自動加入答案。';

  @override
  String get examPictureLateAdd => '加入圖片（須再次交卷）';

  @override
  String get examReceiptPictureLeftOut => '交卷時尚未上傳完成的圖片未包含在內。';

  @override
  String get examListOnPage => '在本頁';

  @override
  String get examTimeHide => '隱藏時間';

  @override
  String get examTimeShow => '顯示時間';

  @override
  String get v_exam_validation_pageSize => '每頁題數須為 1 至 50 的整數';

  @override
  String get v_exam_validation_review => '請選擇學生考後可查看的內容';

  @override
  String get v_exam_validation_timing => '請選擇計時方式';

  @override
  String get v_exam_validation_latestEndAt => '最晚結束時間須晚於現在與開放時間，且只適用於各自計時的考試';

  @override
  String get v_exam_validation_scoreOnSubmit => '交卷後顯示分數的設定不正確';

  @override
  String get v_exam_validation_extendNoLimit => '這場考試沒有設定作答時間或最晚結束時間，無法延長';

  @override
  String get actSaveAndNew => '儲存並新增下一題';

  @override
  String get actSavedNext => '已儲存，可以繼續新增下一題';

  @override
  String get hwGradeOpenFile => '開啟檔案';

  @override
  String get hwGradeNothingToOpen => '此作業沒有附加檔案或連結';

  @override
  String get liveProjectorNewWindow => '在新視窗投影';

  @override
  String get liveProjectorNewWindowBlocked => '瀏覽器已封鎖新視窗。請允許本站開啟彈出式視窗，再試一次。';

  @override
  String get actNewExam => '新增考卷';

  @override
  String get bankQuestions => '題目';

  @override
  String get bankExams => '考卷';

  @override
  String get bankNoExams => '尚無考卷';

  @override
  String get bankPickExam => '選擇左側考卷，或新增一份';

  @override
  String get liveProjectShort => '投影';

  @override
  String get hubGroupStudents => '學生';

  @override
  String get hubGroupResults => '成績與統計';

  @override
  String get liveShowKey => '顯示正確答案';

  @override
  String get liveHideKey => '隱藏正確答案';

  @override
  String get qsetOptionsSingleHint => '勾選方框標記正確答案（可不設正確答案）';

  @override
  String get tatGateHow => '開啟後螢幕會先鎖定，考試再顯示於鎖定畫面上方。如果只看到鎖定畫面，請重新登入電腦，並依 Take a Test 視窗中的說明操作。';

  @override
  String get tatUnlockedWaiting => '正在等候 Take a Test 鎖定電腦…';

  @override
  String get tatUnlockedTitle => 'Take a Test 未鎖定電腦';

  @override
  String get tatUnlockedBody => '無法在此視窗開始考試。可能原因：電腦的管理設定限制鎖定，或正在使用遠端電腦。';

  @override
  String get tatUnlockedRetry => '重新鎖定';

  @override
  String get tatUnlockedRetryHint => '鎖定後將自動進入考試。';

  @override
  String get tatUnlockedRetryFailed => '鎖定失敗，請再試一次。';

  @override
  String get tatUnlockedRetryRefused => 'Take a Test 回報已鎖定，但考試環境驗證失敗，請稍後再試。';

  @override
  String get tatUnlockedElse => '若持續無法鎖定，請關閉此視窗，改用其他 Windows 電腦，並通知教師。';

  @override
  String get tatUnlockedElseSeb => '若持續無法鎖定，請關閉此視窗，改用其他 Windows 電腦或以 Safe Exam Browser 開啟考試，並通知教師。';

  @override
  String get tatUnlockedIt => '給資訊人員';

  @override
  String get tatUnlockedItPolicies => '任一鎖定步驟失敗時，Take a Test 不會套用任何鎖定。依 Microsoft 文件，請勿設定下列群組原則：';

  @override
  String get tatUnlockedItUac => 'User Account Control: Run all administrators in Admin Approval Mode（不可停用）';

  @override
  String get tatUnlockedItLog => '記錄檔位置（請先啟用記錄）：事件檢視器 > 應用程式及服務記錄檔 > Microsoft > Windows > Management-SecureAssessment > Operational';

  @override
  String get deletedTitle => '最近刪除';

  @override
  String get deletedEmpty => '30 天內沒有刪除任何東西';

  @override
  String get deletedToast => '已刪除';

  @override
  String get deletedUndo => '復原';

  @override
  String get deletedRestore => '復原';

  @override
  String get deletedRestored => '已復原';

  @override
  String get deletedKindReply => '回覆';

  @override
  String deletedRestoreItem(String title) {
    return '復原「$title」';
  }

  @override
  String deletedDaysLeft(int n) {
    return '剩 $n 天';
  }

  @override
  String get mcpConnections => 'AI 工具連線';

  @override
  String mcpConnectedAt(String time) {
    return '$time 連接';
  }

  @override
  String mcpLastUsed(String time) {
    return '最後使用 $time';
  }

  @override
  String get mcpDisconnect => '中斷連線';

  @override
  String mcpDisconnectItem(String name) {
    return '中斷「$name」的連線';
  }

  @override
  String mcpDisconnectConfirm(String name) {
    return '「$name」之後無法再使用你的帳號。';
  }

  @override
  String get mcpDisconnected => '已中斷連線';

  @override
  String get corrVersions => '公布版本';

  @override
  String corrVersionLine(int no, String reason, int count) {
    return '第 $no 版 · $reason · $count 份有變動';
  }

  @override
  String corrVersionFirst(int no, String reason) {
    return '第 $no 版 · $reason';
  }

  @override
  String get corrVersionPublished => '公布';

  @override
  String get corrVersionCorrected => '更正';

  @override
  String get scoreByKey => '依正解批改';

  @override
  String get scoreByPerson => '人工批改';

  @override
  String scoreChanged(String from, String to) {
    return '分數 $from → $to';
  }

  @override
  String get appealAsk => '申訴';

  @override
  String get appealCategory => '類別';

  @override
  String get appealCategoryKey => '正解有誤';

  @override
  String get appealCategoryGrading => '我的作答批改有誤';

  @override
  String get appealCategoryOther => '其他';

  @override
  String get appealText => '說明（至少 10 字）';

  @override
  String get appealSend => '送出';

  @override
  String get appealOpen => '申訴待回覆';

  @override
  String get appealAccepted => '申訴成立';

  @override
  String get appealRejected => '申訴不成立';

  @override
  String get appealsTitle => '申訴';

  @override
  String appealsOpenCount(int count) {
    return '申訴（$count）';
  }

  @override
  String get appealsEnabled => '開放學生申訴';

  @override
  String get appealsEmpty => '目前沒有申訴';

  @override
  String appealQuestion(int n) {
    return '第 $n 題';
  }

  @override
  String get appealAccept => '成立';

  @override
  String get appealReject => '不成立';

  @override
  String get appealAnswer => '回覆';

  @override
  String get err_exam_errAppealPending => '這一題已有申訴待回覆';

  @override
  String get err_exam_errAppealUnavailable => '這一題目前無法申訴';

  @override
  String get err_exam_errAppealAnswered => '這則申訴已經有人回覆';

  @override
  String get v_exam_validation_appealReason => '不成立時請填寫原因';

  @override
  String get v_exports_validation_versionMissing => '沒有這個版本';

  @override
  String get guestTitle => '作答';

  @override
  String get guestCode => '代碼';

  @override
  String get guestNickname => '暱稱';

  @override
  String get guestJoin => '進入';

  @override
  String get guestWaiting => '等待老師開放下一題';

  @override
  String get guestRight => '答對了';

  @override
  String get guestWrong => '答錯了';

  @override
  String get guestSignInToKeep => '登入以保留作答';

  @override
  String get guestClaimNotice => '這台裝置上有訪客作答';

  @override
  String get guestClaimMove => '併入我的帳號';

  @override
  String get guestClaimDismiss => '不是我的';

  @override
  String get guestClaimed => '已併入你的帳號';

  @override
  String get guestClaimLater => '作答結束後才能併入';

  @override
  String get guestAllow => '開放訪客作答';

  @override
  String guestCount(int n) {
    return '訪客 $n 人';
  }

  @override
  String guestQrLabel(String code) {
    return '訪客作答的 QR code，代碼 $code';
  }

  @override
  String get guestScan => '掃描 QR code 作答';

  @override
  String get guestLinkCopy => '複製訪客連結';

  @override
  String get v_public_validation_nicknameChars => '暱稱含有不能使用的字元';
}

/// The translations for Chinese, as used in Taiwan (`zh_TW`).
class AppLocalizationsZhTw extends AppLocalizationsZh {
  AppLocalizationsZhTw() : super('zh_TW');
}
