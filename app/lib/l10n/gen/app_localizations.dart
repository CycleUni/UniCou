import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'gen/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale) : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate = _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates = <LocalizationsDelegate<dynamic>>[
    delegate,
    ...GlobalMaterialLocalizations.delegates,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('en'), Locale('zh'), Locale('zh', 'TW')];

  /// Alternative text for an uploaded image without a more specific label
  ///
  /// In zh, this message translates to:
  /// **'圖片'**
  String get mediaImageLabel;

  /// Opens a picture over the whole window
  ///
  /// In zh, this message translates to:
  /// **'放大圖片'**
  String get mediaZoom;

  /// No description provided for @mediaZoomIn.
  ///
  /// In zh, this message translates to:
  /// **'放大'**
  String get mediaZoomIn;

  /// No description provided for @mediaZoomOut.
  ///
  /// In zh, this message translates to:
  /// **'縮小'**
  String get mediaZoomOut;

  /// No description provided for @groupAnswering.
  ///
  /// In zh, this message translates to:
  /// **'作答'**
  String get groupAnswering;

  /// No description provided for @groupAnalysis.
  ///
  /// In zh, this message translates to:
  /// **'分析'**
  String get groupAnalysis;

  /// No description provided for @groupManage.
  ///
  /// In zh, this message translates to:
  /// **'管理'**
  String get groupManage;

  /// No description provided for @groupDisplay.
  ///
  /// In zh, this message translates to:
  /// **'顯示'**
  String get groupDisplay;

  /// No description provided for @groupTools.
  ///
  /// In zh, this message translates to:
  /// **'工具'**
  String get groupTools;

  /// No description provided for @groupExam.
  ///
  /// In zh, this message translates to:
  /// **'考試'**
  String get groupExam;

  /// No description provided for @groupFile.
  ///
  /// In zh, this message translates to:
  /// **'檔案'**
  String get groupFile;

  /// No description provided for @exportMenu.
  ///
  /// In zh, this message translates to:
  /// **'匯出'**
  String get exportMenu;

  /// Button in place of a picture that did not load
  ///
  /// In zh, this message translates to:
  /// **'重新載入圖片'**
  String get mediaReload;

  /// No description provided for @retry.
  ///
  /// In zh, this message translates to:
  /// **'重試'**
  String get retry;

  /// No description provided for @loading.
  ///
  /// In zh, this message translates to:
  /// **'載入中…'**
  String get loading;

  /// No description provided for @empty.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有資料'**
  String get empty;

  /// No description provided for @errorGeneric.
  ///
  /// In zh, this message translates to:
  /// **'發生錯誤，請稍後再試'**
  String get errorGeneric;

  /// No description provided for @copied.
  ///
  /// In zh, this message translates to:
  /// **'已複製'**
  String get copied;

  /// No description provided for @err_admin_errImportRunExists.
  ///
  /// In zh, this message translates to:
  /// **'此學校已有一筆尚未完成的匯入，請先套用或取消'**
  String get err_admin_errImportRunExists;

  /// No description provided for @err_admin_errImportState.
  ///
  /// In zh, this message translates to:
  /// **'這筆匯入目前的狀態無法執行此操作'**
  String get err_admin_errImportState;

  /// No description provided for @err_admin_errImportHeld.
  ///
  /// In zh, this message translates to:
  /// **'這筆匯入因安全檢查暫停，請確認原因後再套用'**
  String get err_admin_errImportHeld;

  /// No description provided for @err_admin_errImportIncomplete.
  ///
  /// In zh, this message translates to:
  /// **'檔案尚未完整上傳，請重新匯入'**
  String get err_admin_errImportIncomplete;

  /// No description provided for @err_admin_errImportPlatformOnly.
  ///
  /// In zh, this message translates to:
  /// **'這筆匯入需由平台管理員套用'**
  String get err_admin_errImportPlatformOnly;

  /// No description provided for @err_admin_errTermExists.
  ///
  /// In zh, this message translates to:
  /// **'已有相同代碼的學期。'**
  String get err_admin_errTermExists;

  /// No description provided for @err_admin_errTermOverlap.
  ///
  /// In zh, this message translates to:
  /// **'日期與另一個學期重疊。'**
  String get err_admin_errTermOverlap;

  /// No description provided for @err_admin_errForbiddenTarget.
  ///
  /// In zh, this message translates to:
  /// **'校方帳號無法修改管理員帳號，亦無法授予管理員身分'**
  String get err_admin_errForbiddenTarget;

  /// No description provided for @err_admin_errNoSchool.
  ///
  /// In zh, this message translates to:
  /// **'你的帳號尚未指派學校，沒有可管理的內容'**
  String get err_admin_errNoSchool;

  /// No description provided for @err_admin_errRolesInUniauth.
  ///
  /// In zh, this message translates to:
  /// **'校方身分改在 CycleUni 後台指派'**
  String get err_admin_errRolesInUniauth;

  /// No description provided for @err_admin_errSchoolRequired.
  ///
  /// In zh, this message translates to:
  /// **'請指定要操作的學校'**
  String get err_admin_errSchoolRequired;

  /// No description provided for @err_admin_errApplicationClosed.
  ///
  /// In zh, this message translates to:
  /// **'這筆教師申請已處理或已撤回'**
  String get err_admin_errApplicationClosed;

  /// No description provided for @err_admin_errSchoolInUse.
  ///
  /// In zh, this message translates to:
  /// **'此學校仍有成員，無法刪除'**
  String get err_admin_errSchoolInUse;

  /// No description provided for @err_admin_errSchoolNameTaken.
  ///
  /// In zh, this message translates to:
  /// **'已有同名學校，請使用其他名稱'**
  String get err_admin_errSchoolNameTaken;

  /// No description provided for @err_admin_errSelfModify.
  ///
  /// In zh, this message translates to:
  /// **'無法修改自己的帳號權限'**
  String get err_admin_errSelfModify;

  /// No description provided for @err_attendance_errAnotherOpen.
  ///
  /// In zh, this message translates to:
  /// **'已有進行中的點名。請先結束該點名，再開始新的點名。'**
  String get err_attendance_errAnotherOpen;

  /// No description provided for @err_attendance_errClosed.
  ///
  /// In zh, this message translates to:
  /// **'點名已結束'**
  String get err_attendance_errClosed;

  /// No description provided for @err_attendance_errCodeInvalid.
  ///
  /// In zh, this message translates to:
  /// **'點名碼錯誤或已過期'**
  String get err_attendance_errCodeInvalid;

  /// No description provided for @err_attendance_errCodeNotEnabled.
  ///
  /// In zh, this message translates to:
  /// **'這張點名單沒有啟用點名碼'**
  String get err_attendance_errCodeNotEnabled;

  /// No description provided for @err_attendance_errLocationRequired.
  ///
  /// In zh, this message translates to:
  /// **'需要定位才能簽到，請允許定位權限'**
  String get err_attendance_errLocationRequired;

  /// No description provided for @err_attendance_errNotEditable.
  ///
  /// In zh, this message translates to:
  /// **'點名已開始，無法修改設定'**
  String get err_attendance_errNotEditable;

  /// No description provided for @err_attendance_errNotOpenable.
  ///
  /// In zh, this message translates to:
  /// **'這張點名單無法開放'**
  String get err_attendance_errNotOpenable;

  /// No description provided for @err_attendance_errNotStarted.
  ///
  /// In zh, this message translates to:
  /// **'點名尚未開始'**
  String get err_attendance_errNotStarted;

  /// No description provided for @err_attendance_errRadiusRange.
  ///
  /// In zh, this message translates to:
  /// **'範圍半徑需介於 50 到 500 公尺'**
  String get err_attendance_errRadiusRange;

  /// No description provided for @err_attendance_errSettling.
  ///
  /// In zh, this message translates to:
  /// **'點名正在結算，請稍候再試'**
  String get err_attendance_errSettling;

  /// No description provided for @err_auth_errAccountDisabled.
  ///
  /// In zh, this message translates to:
  /// **'帳號已停用，請聯絡管理員'**
  String get err_auth_errAccountDisabled;

  /// No description provided for @err_auth_errClientMismatch.
  ///
  /// In zh, this message translates to:
  /// **'登入方式不符，請重新整理頁面後再試'**
  String get err_auth_errClientMismatch;

  /// No description provided for @err_auth_errExamSessionScope.
  ///
  /// In zh, this message translates to:
  /// **'此登入僅供本次考試作答使用'**
  String get err_auth_errExamSessionScope;

  /// No description provided for @err_auth_errExamSessionEnded.
  ///
  /// In zh, this message translates to:
  /// **'考試已結束，考試專用的登入已失效'**
  String get err_auth_errExamSessionEnded;

  /// No description provided for @err_auth_errDuplicateRefreshCookie.
  ///
  /// In zh, this message translates to:
  /// **'登入狀態異常，請重新登入'**
  String get err_auth_errDuplicateRefreshCookie;

  /// No description provided for @err_auth_errInvalidCredentials.
  ///
  /// In zh, this message translates to:
  /// **'帳號或密碼錯誤'**
  String get err_auth_errInvalidCredentials;

  /// No description provided for @err_auth_errRecentSignInRequired.
  ///
  /// In zh, this message translates to:
  /// **'為了安全，請重新登入以確認身分後再試'**
  String get err_auth_errRecentSignInRequired;

  /// No description provided for @err_auth_errPasskeyChallenge.
  ///
  /// In zh, this message translates to:
  /// **'通行密鑰驗證已逾時，請再試一次'**
  String get err_auth_errPasskeyChallenge;

  /// No description provided for @err_auth_errPasskeyInvalid.
  ///
  /// In zh, this message translates to:
  /// **'通行密鑰驗證失敗，請再試一次'**
  String get err_auth_errPasskeyInvalid;

  /// No description provided for @err_auth_errPasskeyLast.
  ///
  /// In zh, this message translates to:
  /// **'管理員至少要保留一種密碼以外的登入方式。請先連結 Google 或 Apple，再移除最後一把通行密鑰。'**
  String get err_auth_errPasskeyLast;

  /// No description provided for @err_auth_errPasskeyLimit.
  ///
  /// In zh, this message translates to:
  /// **'已達通行密鑰數量上限。請先刪除未使用的通行密鑰。'**
  String get err_auth_errPasskeyLimit;

  /// No description provided for @err_auth_errSecondFactorRequired.
  ///
  /// In zh, this message translates to:
  /// **'此帳號需要兩步驟驗證。請改用 Google、Apple 或學校帳號登入；如需使用通行密鑰，請在網頁版選擇「使用 CycleUni 帳號登入」。'**
  String get err_auth_errSecondFactorRequired;

  /// No description provided for @err_auth_errSecondFactorEnrolRequired.
  ///
  /// In zh, this message translates to:
  /// **'此帳號需要兩步驟驗證。請新增通行密鑰，或改用 Google、Apple 或學校帳號登入。'**
  String get err_auth_errSecondFactorEnrolRequired;

  /// No description provided for @err_auth_errSessionExpired.
  ///
  /// In zh, this message translates to:
  /// **'登入已逾時，請重新登入'**
  String get err_auth_errSessionExpired;

  /// No description provided for @err_auth_errSessionRevoked.
  ///
  /// In zh, this message translates to:
  /// **'已在其他裝置登出或工作階段失效，請重新登入'**
  String get err_auth_errSessionRevoked;

  /// No description provided for @err_auth_errTokenExpired.
  ///
  /// In zh, this message translates to:
  /// **'登入已逾時，請重新登入'**
  String get err_auth_errTokenExpired;

  /// No description provided for @err_client_errNetwork.
  ///
  /// In zh, this message translates to:
  /// **'目前處於離線狀態，或網路連線不穩定。請檢查網路連線後再試。'**
  String get err_client_errNetwork;

  /// No description provided for @err_client_errUnknown.
  ///
  /// In zh, this message translates to:
  /// **'發生未知錯誤，請稍後再試'**
  String get err_client_errUnknown;

  /// No description provided for @err_client_errDemoReadOnly.
  ///
  /// In zh, this message translates to:
  /// **'示範模式無法執行此操作，也不會儲存資料。登入 UniCou 後即可使用。'**
  String get err_client_errDemoReadOnly;

  /// No description provided for @err_client_errDemoNoData.
  ///
  /// In zh, this message translates to:
  /// **'示範模式未提供此資料。登入 UniCou 後即可使用。'**
  String get err_client_errDemoNoData;

  /// No description provided for @err_common_errConflict.
  ///
  /// In zh, this message translates to:
  /// **'資料已被其他人修改，請重新載入'**
  String get err_common_errConflict;

  /// No description provided for @err_common_errForbidden.
  ///
  /// In zh, this message translates to:
  /// **'沒有權限執行此操作'**
  String get err_common_errForbidden;

  /// No description provided for @err_common_errForbiddenOrigin.
  ///
  /// In zh, this message translates to:
  /// **'請求來源不被允許'**
  String get err_common_errForbiddenOrigin;

  /// No description provided for @err_common_errIdempotencyMismatch.
  ///
  /// In zh, this message translates to:
  /// **'重送的內容與原本不同'**
  String get err_common_errIdempotencyMismatch;

  /// No description provided for @err_common_errIdempotencyRequired.
  ///
  /// In zh, this message translates to:
  /// **'請求缺少必要的識別碼'**
  String get err_common_errIdempotencyRequired;

  /// No description provided for @err_common_errInternal.
  ///
  /// In zh, this message translates to:
  /// **'系統發生錯誤，請稍後再試'**
  String get err_common_errInternal;

  /// No description provided for @err_common_errLimitReached.
  ///
  /// In zh, this message translates to:
  /// **'數量已達上限，無法再新增'**
  String get err_common_errLimitReached;

  /// No description provided for @err_common_errNotFound.
  ///
  /// In zh, this message translates to:
  /// **'找不到此資料。請重新整理頁面後再試。'**
  String get err_common_errNotFound;

  /// No description provided for @err_common_errPayloadTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'資料過大，無法上傳'**
  String get err_common_errPayloadTooLarge;

  /// No description provided for @err_common_errThrottled.
  ///
  /// In zh, this message translates to:
  /// **'操作過於頻繁，請稍後再試'**
  String get err_common_errThrottled;

  /// No description provided for @err_common_errUnauthorized.
  ///
  /// In zh, this message translates to:
  /// **'請先登入'**
  String get err_common_errUnauthorized;

  /// No description provided for @err_common_errUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'服務暫時無法使用，請稍後再試'**
  String get err_common_errUnavailable;

  /// No description provided for @err_common_errUnsupportedMediaType.
  ///
  /// In zh, this message translates to:
  /// **'不支援的資料格式'**
  String get err_common_errUnsupportedMediaType;

  /// No description provided for @err_common_errValidation.
  ///
  /// In zh, this message translates to:
  /// **'輸入內容有誤，請檢查欄位'**
  String get err_common_errValidation;

  /// No description provided for @err_courses_errJoinCodeInvalid.
  ///
  /// In zh, this message translates to:
  /// **'加課碼錯誤或已停用'**
  String get err_courses_errJoinCodeInvalid;

  /// No description provided for @err_courses_errClaimInvitation.
  ///
  /// In zh, this message translates to:
  /// **'此學號在名單中已有一份尚未認領的邀請。請先確認學號；若學號正確，請改用學校信箱登入。'**
  String get err_courses_errClaimInvitation;

  /// No description provided for @err_roster_errInviteNotPending.
  ///
  /// In zh, this message translates to:
  /// **'此成員沒有待認領的邀請，不需要續期'**
  String get err_roster_errInviteNotPending;

  /// No description provided for @err_courses_errNotStudentAccount.
  ///
  /// In zh, this message translates to:
  /// **'這個帳號無法以學生身分加入課程'**
  String get err_courses_errNotStudentAccount;

  /// No description provided for @err_courses_errRosterFull.
  ///
  /// In zh, this message translates to:
  /// **'課程人數已達上限'**
  String get err_courses_errRosterFull;

  /// No description provided for @err_courses_errStaffLimit.
  ///
  /// In zh, this message translates to:
  /// **'這門課的教師與助教人數已達上限（含尚未接受的邀請）'**
  String get err_courses_errStaffLimit;

  /// No description provided for @err_courses_errTermCourseLimit.
  ///
  /// In zh, this message translates to:
  /// **'這段期間可建立的課程數已達上限'**
  String get err_courses_errTermCourseLimit;

  /// No description provided for @err_export_errExpired.
  ///
  /// In zh, this message translates to:
  /// **'匯出檔已過期，請重新匯出'**
  String get err_export_errExpired;

  /// No description provided for @err_export_errNotReady.
  ///
  /// In zh, this message translates to:
  /// **'匯出檔尚未產生完成，請稍候再試'**
  String get err_export_errNotReady;

  /// No description provided for @err_hw_errFileInvalid.
  ///
  /// In zh, this message translates to:
  /// **'檔案無效，請重新上傳'**
  String get err_hw_errFileInvalid;

  /// No description provided for @err_hw_errNotPublished.
  ///
  /// In zh, this message translates to:
  /// **'作業尚未發布'**
  String get err_hw_errNotPublished;

  /// No description provided for @err_hw_errPastDue.
  ///
  /// In zh, this message translates to:
  /// **'已超過繳交期限'**
  String get err_hw_errPastDue;

  /// No description provided for @err_hw_errNoMaxScore.
  ///
  /// In zh, this message translates to:
  /// **'此作業未設定滿分，無法評分'**
  String get err_hw_errNoMaxScore;

  /// No description provided for @err_hw_errNotSubmitted.
  ///
  /// In zh, this message translates to:
  /// **'學生尚未繳交，無法批改'**
  String get err_hw_errNotSubmitted;

  /// No description provided for @err_hw_errRevealClosed.
  ///
  /// In zh, this message translates to:
  /// **'回應期限已過，分數已自動顯示，重新整理即可看到'**
  String get err_hw_errRevealClosed;

  /// No description provided for @err_hw_errRevealLocked.
  ///
  /// In zh, this message translates to:
  /// **'此作業已開啟回饋先行，無法重新繳交'**
  String get err_hw_errRevealLocked;

  /// No description provided for @err_hw_errRevealNoResponse.
  ///
  /// In zh, this message translates to:
  /// **'學生尚未回應，沒有可確認的內容'**
  String get err_hw_errRevealNoResponse;

  /// No description provided for @err_hw_errRevealNoRevision.
  ///
  /// In zh, this message translates to:
  /// **'此作業不接受修訂版繳交'**
  String get err_hw_errRevealNoRevision;

  /// No description provided for @err_hw_errRevealNotGraded.
  ///
  /// In zh, this message translates to:
  /// **'教師尚未完成批改'**
  String get err_hw_errRevealNotGraded;

  /// No description provided for @err_hw_errRevealOff.
  ///
  /// In zh, this message translates to:
  /// **'這份作業沒有開啟回饋先行'**
  String get err_hw_errRevealOff;

  /// No description provided for @err_hw_errRevealReleased.
  ///
  /// In zh, this message translates to:
  /// **'成績已公布，不需要回饋先行'**
  String get err_hw_errRevealReleased;

  /// No description provided for @err_hw_errRevealRemindedRecently.
  ///
  /// In zh, this message translates to:
  /// **'已傳送提醒，6 小時內僅能提醒一次'**
  String get err_hw_errRevealRemindedRecently;

  /// No description provided for @err_hw_errRevealResponded.
  ///
  /// In zh, this message translates to:
  /// **'已完成回應。每份作業僅能回應一次。'**
  String get err_hw_errRevealResponded;

  /// No description provided for @err_hw_errRevealStillOpen.
  ///
  /// In zh, this message translates to:
  /// **'作業仍在收件中，截止或關閉後才能開啟回饋先行'**
  String get err_hw_errRevealStillOpen;

  /// No description provided for @err_hw_errRevealUngraded.
  ///
  /// In zh, this message translates to:
  /// **'仍有已繳交的作業沒有分數或文字評語，全部批改完成後才能開啟回饋先行'**
  String get err_hw_errRevealUngraded;

  /// No description provided for @err_live_errAlreadyAnswered.
  ///
  /// In zh, this message translates to:
  /// **'已作答，此題不開放修改答案'**
  String get err_live_errAlreadyAnswered;

  /// No description provided for @err_live_errBadMessage.
  ///
  /// In zh, this message translates to:
  /// **'即時連線訊息格式錯誤'**
  String get err_live_errBadMessage;

  /// No description provided for @err_live_errClosed.
  ///
  /// In zh, this message translates to:
  /// **'題目已結束作答'**
  String get err_live_errClosed;

  /// No description provided for @err_live_errExtendBeyondCap.
  ///
  /// In zh, this message translates to:
  /// **'延長後會超過最長開放時間'**
  String get err_live_errExtendBeyondCap;

  /// No description provided for @err_live_errInvalidAnswer.
  ///
  /// In zh, this message translates to:
  /// **'答案格式不正確'**
  String get err_live_errInvalidAnswer;

  /// No description provided for @err_live_errNotEditable.
  ///
  /// In zh, this message translates to:
  /// **'此題目已開放作答，無法修改內容'**
  String get err_live_errNotEditable;

  /// No description provided for @err_live_errNotOpenable.
  ///
  /// In zh, this message translates to:
  /// **'題目尚未完成，無法開放作答。請完成題目內容後再試。'**
  String get err_live_errNotOpenable;

  /// No description provided for @err_live_errNotRevealed.
  ///
  /// In zh, this message translates to:
  /// **'教師尚未公布結果'**
  String get err_live_errNotRevealed;

  /// No description provided for @err_live_errSettling.
  ///
  /// In zh, this message translates to:
  /// **'題目正在結算，請稍候再試'**
  String get err_live_errSettling;

  /// No description provided for @err_live_errStillOpen.
  ///
  /// In zh, this message translates to:
  /// **'題目仍在進行中，請先停止'**
  String get err_live_errStillOpen;

  /// No description provided for @err_live_errTicketInvalid.
  ///
  /// In zh, this message translates to:
  /// **'即時連線驗證失敗，正在重新連線'**
  String get err_live_errTicketInvalid;

  /// No description provided for @err_live_errTimeUp.
  ///
  /// In zh, this message translates to:
  /// **'未於時限內送出'**
  String get err_live_errTimeUp;

  /// No description provided for @err_roster_errCannotRemoveStaff.
  ///
  /// In zh, this message translates to:
  /// **'無法在此移除教師或助教。請至「教師與助教」進行管理。'**
  String get err_roster_errCannotRemoveStaff;

  /// No description provided for @err_roster_errImportConflict.
  ///
  /// In zh, this message translates to:
  /// **'匯入期間名單有變動，請重新預覽'**
  String get err_roster_errImportConflict;

  /// No description provided for @err_roster_errImportInProgress.
  ///
  /// In zh, this message translates to:
  /// **'另一份名單正在匯入，請稍候'**
  String get err_roster_errImportInProgress;

  /// No description provided for @err_roster_errImportNotPending.
  ///
  /// In zh, this message translates to:
  /// **'這份匯入預覽已使用或已過期'**
  String get err_roster_errImportNotPending;

  /// No description provided for @err_roster_errNotStudentAccount.
  ///
  /// In zh, this message translates to:
  /// **'這個帳號不是學生帳號'**
  String get err_roster_errNotStudentAccount;

  /// No description provided for @err_upload_errAlreadyUploaded.
  ///
  /// In zh, this message translates to:
  /// **'檔案已上傳'**
  String get err_upload_errAlreadyUploaded;

  /// No description provided for @err_upload_errContentMismatch.
  ///
  /// In zh, this message translates to:
  /// **'檔案內容與格式不符'**
  String get err_upload_errContentMismatch;

  /// No description provided for @err_upload_errLengthRequired.
  ///
  /// In zh, this message translates to:
  /// **'無法判斷檔案大小，請重新選擇檔案'**
  String get err_upload_errLengthRequired;

  /// No description provided for @err_upload_errNotAvailable.
  ///
  /// In zh, this message translates to:
  /// **'檔案不存在或無權存取'**
  String get err_upload_errNotAvailable;

  /// No description provided for @err_upload_errTokenInvalid.
  ///
  /// In zh, this message translates to:
  /// **'上傳連結已失效，請重新上傳'**
  String get err_upload_errTokenInvalid;

  /// No description provided for @err_upload_errTypeNotAllowed.
  ///
  /// In zh, this message translates to:
  /// **'不支援這種檔案格式'**
  String get err_upload_errTypeNotAllowed;

  /// No description provided for @v_activities_validation_durationTooLong.
  ///
  /// In zh, this message translates to:
  /// **'作答時間過長'**
  String get v_activities_validation_durationTooLong;

  /// No description provided for @v_activities_validation_folderNotFound.
  ///
  /// In zh, this message translates to:
  /// **'找不到這個章節'**
  String get v_activities_validation_folderNotFound;

  /// No description provided for @v_activities_validation_itemType.
  ///
  /// In zh, this message translates to:
  /// **'題型不正確'**
  String get v_activities_validation_itemType;

  /// No description provided for @v_activities_validation_needTwoOptions.
  ///
  /// In zh, this message translates to:
  /// **'至少需要兩個選項'**
  String get v_activities_validation_needTwoOptions;

  /// No description provided for @v_activities_validation_optionLabelRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入選項內容'**
  String get v_activities_validation_optionLabelRequired;

  /// No description provided for @v_activities_validation_optionLabelTooLong.
  ///
  /// In zh, this message translates to:
  /// **'選項內容過長'**
  String get v_activities_validation_optionLabelTooLong;

  /// No description provided for @v_activities_validation_promptRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入題目'**
  String get v_activities_validation_promptRequired;

  /// No description provided for @v_activities_validation_promptTooLong.
  ///
  /// In zh, this message translates to:
  /// **'題目過長'**
  String get v_activities_validation_promptTooLong;

  /// No description provided for @v_activities_validation_questionNeedsOneItem.
  ///
  /// In zh, this message translates to:
  /// **'至少需要一個小題'**
  String get v_activities_validation_questionNeedsOneItem;

  /// No description provided for @v_activities_validation_singleOneCorrect.
  ///
  /// In zh, this message translates to:
  /// **'單選題僅能有一個正確答案'**
  String get v_activities_validation_singleOneCorrect;

  /// No description provided for @v_activities_validation_textHasNoOptions.
  ///
  /// In zh, this message translates to:
  /// **'問答題不可包含選項'**
  String get v_activities_validation_textHasNoOptions;

  /// No description provided for @v_activities_validation_tooManyOptions.
  ///
  /// In zh, this message translates to:
  /// **'選項數量超過上限'**
  String get v_activities_validation_tooManyOptions;

  /// No description provided for @v_attendance_validation_centerRequired.
  ///
  /// In zh, this message translates to:
  /// **'需要設定定位中心點'**
  String get v_attendance_validation_centerRequired;

  /// No description provided for @v_attendance_validation_codeFormat.
  ///
  /// In zh, this message translates to:
  /// **'點名碼格式不正確'**
  String get v_attendance_validation_codeFormat;

  /// No description provided for @v_attendance_validation_leaveTypeOnlyForLeave.
  ///
  /// In zh, this message translates to:
  /// **'僅請假狀態可設定假別'**
  String get v_attendance_validation_leaveTypeOnlyForLeave;

  /// No description provided for @v_attendance_validation_windowRange.
  ///
  /// In zh, this message translates to:
  /// **'時間區間不正確'**
  String get v_attendance_validation_windowRange;

  /// No description provided for @v_auth_validation_displayNameRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入姓名'**
  String get v_auth_validation_displayNameRequired;

  /// No description provided for @v_auth_validation_displayNameTooLong.
  ///
  /// In zh, this message translates to:
  /// **'姓名最多 50 個字'**
  String get v_auth_validation_displayNameTooLong;

  /// No description provided for @v_auth_validation_invalidClient.
  ///
  /// In zh, this message translates to:
  /// **'用戶端類型不正確'**
  String get v_auth_validation_invalidClient;

  /// No description provided for @v_auth_validation_invalidToken.
  ///
  /// In zh, this message translates to:
  /// **'連結無效或已過期'**
  String get v_auth_validation_invalidToken;

  /// No description provided for @v_common_validation_emailTooLong.
  ///
  /// In zh, this message translates to:
  /// **'Email 過長'**
  String get v_common_validation_emailTooLong;

  /// No description provided for @v_common_validation_idempotencyKeyFormat.
  ///
  /// In zh, this message translates to:
  /// **'請求識別碼格式不正確'**
  String get v_common_validation_idempotencyKeyFormat;

  /// No description provided for @v_common_validation_invalidCursor.
  ///
  /// In zh, this message translates to:
  /// **'分頁參數不正確'**
  String get v_common_validation_invalidCursor;

  /// No description provided for @v_common_validation_invalidEmail.
  ///
  /// In zh, this message translates to:
  /// **'Email 格式不正確'**
  String get v_common_validation_invalidEmail;

  /// No description provided for @v_common_validation_invalidId.
  ///
  /// In zh, this message translates to:
  /// **'識別碼格式不正確'**
  String get v_common_validation_invalidId;

  /// No description provided for @v_common_validation_invalidJson.
  ///
  /// In zh, this message translates to:
  /// **'資料格式不正確'**
  String get v_common_validation_invalidJson;

  /// No description provided for @v_common_validation_invalidLimit.
  ///
  /// In zh, this message translates to:
  /// **'數量參數不正確'**
  String get v_common_validation_invalidLimit;

  /// No description provided for @v_common_validation_nothingToUpdate.
  ///
  /// In zh, this message translates to:
  /// **'沒有任何變更'**
  String get v_common_validation_nothingToUpdate;

  /// No description provided for @v_common_validation_unexpectedBody.
  ///
  /// In zh, this message translates to:
  /// **'這個請求不接受內容'**
  String get v_common_validation_unexpectedBody;

  /// No description provided for @v_common_validation_invalid_type.
  ///
  /// In zh, this message translates to:
  /// **'格式不正確'**
  String get v_common_validation_invalid_type;

  /// No description provided for @v_common_validation_too_small.
  ///
  /// In zh, this message translates to:
  /// **'內容過短或數值過小'**
  String get v_common_validation_too_small;

  /// No description provided for @v_common_validation_too_big.
  ///
  /// In zh, this message translates to:
  /// **'內容過長或數值過大'**
  String get v_common_validation_too_big;

  /// No description provided for @v_common_validation_invalid_format.
  ///
  /// In zh, this message translates to:
  /// **'格式不正確'**
  String get v_common_validation_invalid_format;

  /// No description provided for @v_common_validation_invalid_value.
  ///
  /// In zh, this message translates to:
  /// **'數值不在允許範圍'**
  String get v_common_validation_invalid_value;

  /// No description provided for @v_common_validation_not_multiple_of.
  ///
  /// In zh, this message translates to:
  /// **'數值不正確'**
  String get v_common_validation_not_multiple_of;

  /// No description provided for @v_common_validation_unrecognized_keys.
  ///
  /// In zh, this message translates to:
  /// **'包含不支援的欄位'**
  String get v_common_validation_unrecognized_keys;

  /// No description provided for @v_common_validation_invalid_union.
  ///
  /// In zh, this message translates to:
  /// **'格式不正確'**
  String get v_common_validation_invalid_union;

  /// No description provided for @v_common_validation_invalid_key.
  ///
  /// In zh, this message translates to:
  /// **'格式不正確'**
  String get v_common_validation_invalid_key;

  /// No description provided for @v_common_validation_invalid_element.
  ///
  /// In zh, this message translates to:
  /// **'格式不正確'**
  String get v_common_validation_invalid_element;

  /// No description provided for @v_common_validation_custom.
  ///
  /// In zh, this message translates to:
  /// **'內容不正確'**
  String get v_common_validation_custom;

  /// No description provided for @v_courses_validation_descriptionTooLong.
  ///
  /// In zh, this message translates to:
  /// **'課程說明最多 2000 字'**
  String get v_courses_validation_descriptionTooLong;

  /// No description provided for @v_courses_validation_joinCodeFormat.
  ///
  /// In zh, this message translates to:
  /// **'加課碼為 6 碼英數字'**
  String get v_courses_validation_joinCodeFormat;

  /// No description provided for @v_courses_validation_studentNoRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入學號'**
  String get v_courses_validation_studentNoRequired;

  /// No description provided for @v_courses_validation_titleRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入課程名稱'**
  String get v_courses_validation_titleRequired;

  /// No description provided for @v_courses_validation_titleTooLong.
  ///
  /// In zh, this message translates to:
  /// **'課程名稱最多 100 字'**
  String get v_courses_validation_titleTooLong;

  /// No description provided for @v_exports_validation_activityRequired.
  ///
  /// In zh, this message translates to:
  /// **'請選擇題目'**
  String get v_exports_validation_activityRequired;

  /// No description provided for @v_folders_validation_nameRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入章節名稱'**
  String get v_folders_validation_nameRequired;

  /// No description provided for @v_folders_validation_nameTooLong.
  ///
  /// In zh, this message translates to:
  /// **'章節名稱最多 50 字'**
  String get v_folders_validation_nameTooLong;

  /// No description provided for @v_courses_validation_semesterInvalid.
  ///
  /// In zh, this message translates to:
  /// **'學期格式不正確'**
  String get v_courses_validation_semesterInvalid;

  /// No description provided for @v_courses_validation_semesterNotSelectable.
  ///
  /// In zh, this message translates to:
  /// **'僅能選擇本學期或下學期'**
  String get v_courses_validation_semesterNotSelectable;

  /// No description provided for @v_courses_validation_regionInvalid.
  ///
  /// In zh, this message translates to:
  /// **'學期制不正確'**
  String get v_courses_validation_regionInvalid;

  /// No description provided for @v_courses_validation_dateModeInvalid.
  ///
  /// In zh, this message translates to:
  /// **'請重新選擇課程期間'**
  String get v_courses_validation_dateModeInvalid;

  /// No description provided for @v_courses_validation_dateModeManaged.
  ///
  /// In zh, this message translates to:
  /// **'學校管理的課程僅能依學期設定'**
  String get v_courses_validation_dateModeManaged;

  /// No description provided for @v_courses_validation_dateNotForMode.
  ///
  /// In zh, this message translates to:
  /// **'此課程期間類型不需要此欄位'**
  String get v_courses_validation_dateNotForMode;

  /// No description provided for @v_courses_validation_dateInvalid.
  ///
  /// In zh, this message translates to:
  /// **'日期不正確'**
  String get v_courses_validation_dateInvalid;

  /// No description provided for @v_courses_validation_dateRequired.
  ///
  /// In zh, this message translates to:
  /// **'請選擇日期'**
  String get v_courses_validation_dateRequired;

  /// No description provided for @v_courses_validation_dateOrder.
  ///
  /// In zh, this message translates to:
  /// **'結束日期不可早於開始日期'**
  String get v_courses_validation_dateOrder;

  /// No description provided for @v_courses_validation_dateEnded.
  ///
  /// In zh, this message translates to:
  /// **'結束日期不可早於今天'**
  String get v_courses_validation_dateEnded;

  /// No description provided for @v_courses_validation_dateTooFar.
  ///
  /// In zh, this message translates to:
  /// **'日期須在今天前後 3 年以內'**
  String get v_courses_validation_dateTooFar;

  /// No description provided for @v_courses_validation_dateTooLong.
  ///
  /// In zh, this message translates to:
  /// **'課程期間最長 3 年'**
  String get v_courses_validation_dateTooLong;

  /// No description provided for @v_hw_validation_titleRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入作業名稱'**
  String get v_hw_validation_titleRequired;

  /// No description provided for @v_hw_validation_tooManyAttachments.
  ///
  /// In zh, this message translates to:
  /// **'附件數量超過上限'**
  String get v_hw_validation_tooManyAttachments;

  /// No description provided for @v_hw_validation_maxScoreRange.
  ///
  /// In zh, this message translates to:
  /// **'滿分需大於 0、最多 1000，最多兩位小數'**
  String get v_hw_validation_maxScoreRange;

  /// No description provided for @v_hw_validation_revealUntil.
  ///
  /// In zh, this message translates to:
  /// **'回應期限須晚於目前時間，且在 60 天以內'**
  String get v_hw_validation_revealUntil;

  /// No description provided for @v_hw_validation_revealPoint.
  ///
  /// In zh, this message translates to:
  /// **'請從評語中選擇一項重點'**
  String get v_hw_validation_revealPoint;

  /// No description provided for @v_hw_validation_revealNote.
  ///
  /// In zh, this message translates to:
  /// **'說明須為 20 到 200 字；上傳修訂版時可免填'**
  String get v_hw_validation_revealNote;

  /// No description provided for @v_hw_validation_scoreRange.
  ///
  /// In zh, this message translates to:
  /// **'分數需介於 0 與滿分之間'**
  String get v_hw_validation_scoreRange;

  /// No description provided for @v_hw_validation_maxBelowScores.
  ///
  /// In zh, this message translates to:
  /// **'已有分數高於此滿分，請先調低該分數'**
  String get v_hw_validation_maxBelowScores;

  /// No description provided for @v_live_validation_invalidAnswer.
  ///
  /// In zh, this message translates to:
  /// **'答案格式不正確'**
  String get v_live_validation_invalidAnswer;

  /// No description provided for @v_live_validation_upgradeRequired.
  ///
  /// In zh, this message translates to:
  /// **'請更新 App 後再試'**
  String get v_live_validation_upgradeRequired;

  /// No description provided for @v_roster_validation_csvEmpty.
  ///
  /// In zh, this message translates to:
  /// **'檔案沒有資料列'**
  String get v_roster_validation_csvEmpty;

  /// No description provided for @v_roster_validation_csvMissingEmailColumn.
  ///
  /// In zh, this message translates to:
  /// **'缺少 Email 欄位'**
  String get v_roster_validation_csvMissingEmailColumn;

  /// No description provided for @v_roster_validation_csvTooManyRows.
  ///
  /// In zh, this message translates to:
  /// **'資料列超過上限'**
  String get v_roster_validation_csvTooManyRows;

  /// No description provided for @v_roster_validation_duplicateEmail.
  ///
  /// In zh, this message translates to:
  /// **'Email 重複'**
  String get v_roster_validation_duplicateEmail;

  /// No description provided for @v_roster_validation_duplicateStudentNo.
  ///
  /// In zh, this message translates to:
  /// **'學號重複'**
  String get v_roster_validation_duplicateStudentNo;

  /// No description provided for @v_roster_validation_invalidEmail.
  ///
  /// In zh, this message translates to:
  /// **'Email 格式不正確'**
  String get v_roster_validation_invalidEmail;

  /// No description provided for @v_roster_validation_isStaff.
  ///
  /// In zh, this message translates to:
  /// **'此帳號是課程教師或助教'**
  String get v_roster_validation_isStaff;

  /// No description provided for @v_roster_validation_nameTooLong.
  ///
  /// In zh, this message translates to:
  /// **'姓名過長'**
  String get v_roster_validation_nameTooLong;

  /// No description provided for @v_roster_validation_notStudentAccount.
  ///
  /// In zh, this message translates to:
  /// **'此帳號不是學生帳號'**
  String get v_roster_validation_notStudentAccount;

  /// No description provided for @v_roster_validation_studentNoInvalid.
  ///
  /// In zh, this message translates to:
  /// **'學號格式不正確'**
  String get v_roster_validation_studentNoInvalid;

  /// No description provided for @v_roster_validation_studentNoTaken.
  ///
  /// In zh, this message translates to:
  /// **'學號已被使用'**
  String get v_roster_validation_studentNoTaken;

  /// No description provided for @v_upload_validation_contentType.
  ///
  /// In zh, this message translates to:
  /// **'檔案類型不支援'**
  String get v_upload_validation_contentType;

  /// No description provided for @v_upload_validation_lengthMismatch.
  ///
  /// In zh, this message translates to:
  /// **'檔案大小不符，請重新上傳'**
  String get v_upload_validation_lengthMismatch;

  /// No description provided for @validationGeneric.
  ///
  /// In zh, this message translates to:
  /// **'欄位內容不正確'**
  String get validationGeneric;

  /// No description provided for @retryInSeconds.
  ///
  /// In zh, this message translates to:
  /// **'請在 {n} 秒後再試'**
  String retryInSeconds(int n);

  /// No description provided for @loginTitle.
  ///
  /// In zh, this message translates to:
  /// **'登入'**
  String get loginTitle;

  /// No description provided for @loginAction.
  ///
  /// In zh, this message translates to:
  /// **'登入'**
  String get loginAction;

  /// No description provided for @signInCancelled.
  ///
  /// In zh, this message translates to:
  /// **'已取消登入，請重新選擇登入方式'**
  String get signInCancelled;

  /// No description provided for @signInInBrowser.
  ///
  /// In zh, this message translates to:
  /// **'請在開啟的瀏覽器頁面完成登入，完成後將自動返回。'**
  String get signInInBrowser;

  /// No description provided for @deleteAccountTitle.
  ///
  /// In zh, this message translates to:
  /// **'刪除帳號'**
  String get deleteAccountTitle;

  /// No description provided for @deleteAccountHint.
  ///
  /// In zh, this message translates to:
  /// **'永久刪除帳號與個人資料'**
  String get deleteAccountHint;

  /// No description provided for @deleteAccountMessage.
  ///
  /// In zh, this message translates to:
  /// **'刪除後無法復原：你的 Email、姓名、登入方式、好友與自訂課表都會清除，所有裝置會登出。課程中的作答與出缺席紀錄會保留給教師，但顯示為「已刪除的使用者」。'**
  String get deleteAccountMessage;

  /// No description provided for @deleteAccountWord.
  ///
  /// In zh, this message translates to:
  /// **'刪除'**
  String get deleteAccountWord;

  /// No description provided for @deleteAccountTypeToConfirm.
  ///
  /// In zh, this message translates to:
  /// **'請輸入「{word}」確認'**
  String deleteAccountTypeToConfirm(String word);

  /// No description provided for @err_auth_errDeleteOwnsCourses.
  ///
  /// In zh, this message translates to:
  /// **'你仍是課程的主授教師，請先刪除課程或改由其他教師主授'**
  String get err_auth_errDeleteOwnsCourses;

  /// No description provided for @err_auth_errAppleNotConfigured.
  ///
  /// In zh, this message translates to:
  /// **'Apple 登入尚未開放'**
  String get err_auth_errAppleNotConfigured;

  /// No description provided for @err_auth_errAppleTokenInvalid.
  ///
  /// In zh, this message translates to:
  /// **'Apple 登入驗證失敗，請再試一次'**
  String get err_auth_errAppleTokenInvalid;

  /// No description provided for @err_auth_errAppleAccountMismatch.
  ///
  /// In zh, this message translates to:
  /// **'這個 Email 的帳號已連結另一個 Apple 帳號'**
  String get err_auth_errAppleAccountMismatch;

  /// No description provided for @err_auth_errIdentityTaken.
  ///
  /// In zh, this message translates to:
  /// **'此登入方式已綁定另一個帳號。請改用該帳號登入，或進行帳號合併。'**
  String get err_auth_errIdentityTaken;

  /// No description provided for @err_auth_errLastSignInMethod.
  ///
  /// In zh, this message translates to:
  /// **'帳號至少需要保留一種登入方式'**
  String get err_auth_errLastSignInMethod;

  /// No description provided for @err_auth_errMergeRoleConflict.
  ///
  /// In zh, this message translates to:
  /// **'兩個帳號在同一課程中分別為教師或助教與學生，無法合併'**
  String get err_auth_errMergeRoleConflict;

  /// No description provided for @err_auth_errMergeBusy.
  ///
  /// In zh, this message translates to:
  /// **'另一個帳號的課程正在點名或作答，或還有未結束的考試時段，請結束後再合併'**
  String get err_auth_errMergeBusy;

  /// No description provided for @err_auth_errMergeSuspended.
  ///
  /// In zh, this message translates to:
  /// **'另一個帳號已被停權或停用，無法合併；請先由管理員處理'**
  String get err_auth_errMergeSuspended;

  /// No description provided for @err_auth_errMergeTokenInvalid.
  ///
  /// In zh, this message translates to:
  /// **'合併確認已過期，請重新連結一次'**
  String get err_auth_errMergeTokenInvalid;

  /// No description provided for @ssoFormTitle.
  ///
  /// In zh, this message translates to:
  /// **'帳號密碼登入'**
  String get ssoFormTitle;

  /// No description provided for @sessionEnded.
  ///
  /// In zh, this message translates to:
  /// **'已在其他裝置登出或工作階段失效，請重新登入'**
  String get sessionEnded;

  /// No description provided for @signedOutNotice.
  ///
  /// In zh, this message translates to:
  /// **'已登出'**
  String get signedOutNotice;

  /// No description provided for @signOutOwedNotice.
  ///
  /// In zh, this message translates to:
  /// **'已在此登出，但尚未通知伺服器。恢復連線後會自動完成登出。'**
  String get signOutOwedNotice;

  /// No description provided for @fieldEmail.
  ///
  /// In zh, this message translates to:
  /// **'Email'**
  String get fieldEmail;

  /// No description provided for @fieldPassword.
  ///
  /// In zh, this message translates to:
  /// **'密碼'**
  String get fieldPassword;

  /// No description provided for @fieldDisplayName.
  ///
  /// In zh, this message translates to:
  /// **'姓名'**
  String get fieldDisplayName;

  /// No description provided for @fieldDate.
  ///
  /// In zh, this message translates to:
  /// **'日期'**
  String get fieldDate;

  /// No description provided for @fieldTime.
  ///
  /// In zh, this message translates to:
  /// **'時間'**
  String get fieldTime;

  /// No description provided for @accountTitle.
  ///
  /// In zh, this message translates to:
  /// **'帳號'**
  String get accountTitle;

  /// No description provided for @accountGroupAccount.
  ///
  /// In zh, this message translates to:
  /// **'我的'**
  String get accountGroupAccount;

  /// No description provided for @accountGroupClasses.
  ///
  /// In zh, this message translates to:
  /// **'上課'**
  String get accountGroupClasses;

  /// No description provided for @accountGroupPrefs.
  ///
  /// In zh, this message translates to:
  /// **'偏好'**
  String get accountGroupPrefs;

  /// No description provided for @securityTitle.
  ///
  /// In zh, this message translates to:
  /// **'登入與安全'**
  String get securityTitle;

  /// No description provided for @roleStudent.
  ///
  /// In zh, this message translates to:
  /// **'學生'**
  String get roleStudent;

  /// No description provided for @roleTa.
  ///
  /// In zh, this message translates to:
  /// **'助教'**
  String get roleTa;

  /// No description provided for @roleTeacher.
  ///
  /// In zh, this message translates to:
  /// **'教師'**
  String get roleTeacher;

  /// No description provided for @roleAdmin.
  ///
  /// In zh, this message translates to:
  /// **'管理員'**
  String get roleAdmin;

  /// No description provided for @emailNotVerified.
  ///
  /// In zh, this message translates to:
  /// **'Email 尚未驗證'**
  String get emailNotVerified;

  /// No description provided for @signInAgain.
  ///
  /// In zh, this message translates to:
  /// **'重新登入'**
  String get signInAgain;

  /// No description provided for @logout.
  ///
  /// In zh, this message translates to:
  /// **'登出'**
  String get logout;

  /// No description provided for @demoStartOver.
  ///
  /// In zh, this message translates to:
  /// **'清除示範資料並重新開始'**
  String get demoStartOver;

  /// No description provided for @examTryAsStudent.
  ///
  /// In zh, this message translates to:
  /// **'以學生身分試考'**
  String get examTryAsStudent;

  /// No description provided for @logoutAll.
  ///
  /// In zh, this message translates to:
  /// **'登出所有裝置'**
  String get logoutAll;

  /// No description provided for @cancel.
  ///
  /// In zh, this message translates to:
  /// **'取消'**
  String get cancel;

  /// No description provided for @confirm.
  ///
  /// In zh, this message translates to:
  /// **'確定'**
  String get confirm;

  /// No description provided for @labelColon.
  ///
  /// In zh, this message translates to:
  /// **'{label}：{value}'**
  String labelColon(String label, String value);

  /// No description provided for @labelWithNote.
  ///
  /// In zh, this message translates to:
  /// **'{label}（{note}）'**
  String labelWithNote(String label, String note);

  /// No description provided for @save.
  ///
  /// In zh, this message translates to:
  /// **'儲存'**
  String get save;

  /// No description provided for @delete.
  ///
  /// In zh, this message translates to:
  /// **'刪除'**
  String get delete;

  /// No description provided for @rename.
  ///
  /// In zh, this message translates to:
  /// **'重新命名'**
  String get rename;

  /// No description provided for @reload.
  ///
  /// In zh, this message translates to:
  /// **'重新載入'**
  String get reload;

  /// No description provided for @copy.
  ///
  /// In zh, this message translates to:
  /// **'複製'**
  String get copy;

  /// No description provided for @moveUp.
  ///
  /// In zh, this message translates to:
  /// **'上移'**
  String get moveUp;

  /// No description provided for @moveDown.
  ///
  /// In zh, this message translates to:
  /// **'下移'**
  String get moveDown;

  /// No description provided for @coursesTitle.
  ///
  /// In zh, this message translates to:
  /// **'我的課程'**
  String get coursesTitle;

  /// No description provided for @courseCreate.
  ///
  /// In zh, this message translates to:
  /// **'建立課程'**
  String get courseCreate;

  /// No description provided for @courseCreateFirst.
  ///
  /// In zh, this message translates to:
  /// **'建立第一門課'**
  String get courseCreateFirst;

  /// No description provided for @courseEdit.
  ///
  /// In zh, this message translates to:
  /// **'編輯課程'**
  String get courseEdit;

  /// No description provided for @courseInfo.
  ///
  /// In zh, this message translates to:
  /// **'課程資訊'**
  String get courseInfo;

  /// No description provided for @courseFieldTitle.
  ///
  /// In zh, this message translates to:
  /// **'課程名稱'**
  String get courseFieldTitle;

  /// No description provided for @courseFieldSemester.
  ///
  /// In zh, this message translates to:
  /// **'學期'**
  String get courseFieldSemester;

  /// No description provided for @courseTermCurrent.
  ///
  /// In zh, this message translates to:
  /// **'{term}（本學期）'**
  String courseTermCurrent(String term);

  /// No description provided for @courseTermNext.
  ///
  /// In zh, this message translates to:
  /// **'{term}（下學期）'**
  String courseTermNext(String term);

  /// No description provided for @courseTermNextHint.
  ///
  /// In zh, this message translates to:
  /// **'學期開始前，可在課表切換到下學期查看'**
  String get courseTermNextHint;

  /// No description provided for @courseTermNone.
  ///
  /// In zh, this message translates to:
  /// **'未分學期'**
  String get courseTermNone;

  /// No description provided for @courseDateMode.
  ///
  /// In zh, this message translates to:
  /// **'課程期間'**
  String get courseDateMode;

  /// No description provided for @courseDateModeTerm.
  ///
  /// In zh, this message translates to:
  /// **'學期'**
  String get courseDateModeTerm;

  /// No description provided for @courseDateModeRange.
  ///
  /// In zh, this message translates to:
  /// **'自訂日期'**
  String get courseDateModeRange;

  /// No description provided for @courseDateModeOpen.
  ///
  /// In zh, this message translates to:
  /// **'無限期'**
  String get courseDateModeOpen;

  /// No description provided for @courseStartDate.
  ///
  /// In zh, this message translates to:
  /// **'開始日期'**
  String get courseStartDate;

  /// No description provided for @courseStartDateOptional.
  ///
  /// In zh, this message translates to:
  /// **'開始日期（選填）'**
  String get courseStartDateOptional;

  /// No description provided for @courseEndDate.
  ///
  /// In zh, this message translates to:
  /// **'結束日期'**
  String get courseEndDate;

  /// No description provided for @courseEndDateHint.
  ///
  /// In zh, this message translates to:
  /// **'含結束當天'**
  String get courseEndDateHint;

  /// No description provided for @courseOpenHintYear.
  ///
  /// In zh, this message translates to:
  /// **'一年沒有活動會自動封存'**
  String get courseOpenHintYear;

  /// No description provided for @courseOpenHint.
  ///
  /// In zh, this message translates to:
  /// **'{days} 天沒有活動會自動封存'**
  String courseOpenHint(int days);

  /// No description provided for @courseDatesFrom.
  ///
  /// In zh, this message translates to:
  /// **'{date} 起，無限期'**
  String courseDatesFrom(String date);

  /// No description provided for @courseRegionDateHint.
  ///
  /// In zh, this message translates to:
  /// **'日期以這個地區的時間計算'**
  String get courseRegionDateHint;

  /// No description provided for @courseFieldRegion.
  ///
  /// In zh, this message translates to:
  /// **'學期制'**
  String get courseFieldRegion;

  /// A term calendar in the region picker, with the current term written its way.
  ///
  /// In zh, this message translates to:
  /// **'{name}（{code}）'**
  String courseRegionOption(String name, String code);

  /// No description provided for @courseRegionTw.
  ///
  /// In zh, this message translates to:
  /// **'台灣'**
  String get courseRegionTw;

  /// No description provided for @courseRegionHk.
  ///
  /// In zh, this message translates to:
  /// **'香港'**
  String get courseRegionHk;

  /// No description provided for @courseRegionCn.
  ///
  /// In zh, this message translates to:
  /// **'中國大陸'**
  String get courseRegionCn;

  /// No description provided for @courseRegionJp.
  ///
  /// In zh, this message translates to:
  /// **'日本'**
  String get courseRegionJp;

  /// No description provided for @courseRegionKr.
  ///
  /// In zh, this message translates to:
  /// **'韓國'**
  String get courseRegionKr;

  /// No description provided for @courseRegionUs.
  ///
  /// In zh, this message translates to:
  /// **'美國'**
  String get courseRegionUs;

  /// No description provided for @courseRegionAu.
  ///
  /// In zh, this message translates to:
  /// **'澳洲'**
  String get courseRegionAu;

  /// No description provided for @courseRegionUk.
  ///
  /// In zh, this message translates to:
  /// **'英國'**
  String get courseRegionUk;

  /// No description provided for @courseFieldDescription.
  ///
  /// In zh, this message translates to:
  /// **'課程說明'**
  String get courseFieldDescription;

  /// No description provided for @courseRoleOwner.
  ///
  /// In zh, this message translates to:
  /// **'教師'**
  String get courseRoleOwner;

  /// No description provided for @courseRoleTa.
  ///
  /// In zh, this message translates to:
  /// **'助教'**
  String get courseRoleTa;

  /// No description provided for @courseRoleStudent.
  ///
  /// In zh, this message translates to:
  /// **'學生'**
  String get courseRoleStudent;

  /// No description provided for @coursesEmptyTeacher.
  ///
  /// In zh, this message translates to:
  /// **'尚無課程，請建立第一門課程'**
  String get coursesEmptyTeacher;

  /// No description provided for @coursesEmptyStudent.
  ///
  /// In zh, this message translates to:
  /// **'尚未加入課程，請輸入教師提供的加課碼'**
  String get coursesEmptyStudent;

  /// No description provided for @coursesEmptyOther.
  ///
  /// In zh, this message translates to:
  /// **'尚未加入任何課程'**
  String get coursesEmptyOther;

  /// No description provided for @courseJoin.
  ///
  /// In zh, this message translates to:
  /// **'加入課程'**
  String get courseJoin;

  /// No description provided for @courseJoinIntro.
  ///
  /// In zh, this message translates to:
  /// **'請輸入教師提供的 6 碼加課碼。'**
  String get courseJoinIntro;

  /// No description provided for @courseJoinCode.
  ///
  /// In zh, this message translates to:
  /// **'加課碼'**
  String get courseJoinCode;

  /// No description provided for @courseJoinAction.
  ///
  /// In zh, this message translates to:
  /// **'加入'**
  String get courseJoinAction;

  /// No description provided for @joinCodeDisabled.
  ///
  /// In zh, this message translates to:
  /// **'加課碼已停用，學生無法自行加入'**
  String get joinCodeDisabled;

  /// No description provided for @joinCodeHint.
  ///
  /// In zh, this message translates to:
  /// **'學生在「加入課程」輸入此碼即可加入。重設後舊碼立即失效。'**
  String get joinCodeHint;

  /// No description provided for @joinCodeReset.
  ///
  /// In zh, this message translates to:
  /// **'重設加課碼'**
  String get joinCodeReset;

  /// No description provided for @joinCodeResetConfirm.
  ///
  /// In zh, this message translates to:
  /// **'重設後，原加課碼將立即失效。確定要重設嗎？'**
  String get joinCodeResetConfirm;

  /// No description provided for @joinCodeEnable.
  ///
  /// In zh, this message translates to:
  /// **'啟用加課碼'**
  String get joinCodeEnable;

  /// No description provided for @joinCodeDisable.
  ///
  /// In zh, this message translates to:
  /// **'停用加課碼'**
  String get joinCodeDisable;

  /// No description provided for @joinCodeDisableConfirm.
  ///
  /// In zh, this message translates to:
  /// **'停用後，學生將無法使用目前的加課碼加入課程。已加入課程的學生不受影響。確定要停用嗎？'**
  String get joinCodeDisableConfirm;

  /// No description provided for @joinCodeEnableConfirm.
  ///
  /// In zh, this message translates to:
  /// **'重新啟用後，系統將產生新的加課碼。停用前的加課碼將無法使用，學生須使用新碼加入課程。確定要重新啟用嗎？'**
  String get joinCodeEnableConfirm;

  /// No description provided for @courseSetupTitle.
  ///
  /// In zh, this message translates to:
  /// **'設定新課程'**
  String get courseSetupTitle;

  /// No description provided for @courseSetupSkip.
  ///
  /// In zh, this message translates to:
  /// **'稍後設定'**
  String get courseSetupSkip;

  /// No description provided for @courseSetupIntro.
  ///
  /// In zh, this message translates to:
  /// **'課程已建立。完成以下兩個步驟後，學生即可加入並在課表中看到本課程；之後皆可在「設定」修改。'**
  String get courseSetupIntro;

  /// No description provided for @courseSetupStepTimes.
  ///
  /// In zh, this message translates to:
  /// **'選擇上課時間'**
  String get courseSetupStepTimes;

  /// No description provided for @courseSetupPeriodsOptional.
  ///
  /// In zh, this message translates to:
  /// **'學校節次時間不同時，可自訂本課程的節次表（選填）'**
  String get courseSetupPeriodsOptional;

  /// No description provided for @courseSetupStepJoin.
  ///
  /// In zh, this message translates to:
  /// **'開放學生加入'**
  String get courseSetupStepJoin;

  /// No description provided for @courseSetupStepJoinHint.
  ///
  /// In zh, this message translates to:
  /// **'將加課碼提供給學生，或以全螢幕顯示'**
  String get courseSetupStepJoinHint;

  /// No description provided for @courseSetupDone.
  ///
  /// In zh, this message translates to:
  /// **'完成，進入課程'**
  String get courseSetupDone;

  /// No description provided for @joinCodePresent.
  ///
  /// In zh, this message translates to:
  /// **'全螢幕顯示'**
  String get joinCodePresent;

  /// No description provided for @joinCodeFullScreenHint.
  ///
  /// In zh, this message translates to:
  /// **'開啟 UniCou →「加入課程」，輸入加課碼'**
  String get joinCodeFullScreenHint;

  /// No description provided for @inviteStudents.
  ///
  /// In zh, this message translates to:
  /// **'邀請學生'**
  String get inviteStudents;

  /// No description provided for @inviteByRoster.
  ///
  /// In zh, this message translates to:
  /// **'手動新增或匯入名單'**
  String get inviteByRoster;

  /// No description provided for @inviteByRosterHint.
  ///
  /// In zh, this message translates to:
  /// **'用 Email 或學號新增，或上傳 CSV'**
  String get inviteByRosterHint;

  /// No description provided for @emptyCourseBanner.
  ///
  /// In zh, this message translates to:
  /// **'本課程尚無學生。請學生在「加入課程」輸入加課碼 {code}。'**
  String emptyCourseBanner(String code);

  /// No description provided for @emptyCourseBannerDisabled.
  ///
  /// In zh, this message translates to:
  /// **'本課程尚無學生，且加課碼未啟用。請點選「邀請學生」以新增學生。'**
  String get emptyCourseBannerDisabled;

  /// No description provided for @foldersTitle.
  ///
  /// In zh, this message translates to:
  /// **'章節'**
  String get foldersTitle;

  /// No description provided for @foldersEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無章節。章節可用於將題目分組。'**
  String get foldersEmpty;

  /// No description provided for @folderAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增章節'**
  String get folderAdd;

  /// No description provided for @folderName.
  ///
  /// In zh, this message translates to:
  /// **'章節名稱'**
  String get folderName;

  /// No description provided for @folderDelete.
  ///
  /// In zh, this message translates to:
  /// **'刪除章節'**
  String get folderDelete;

  /// No description provided for @folderDeleteConfirm.
  ///
  /// In zh, this message translates to:
  /// **'章節內的題目不會被刪除。確定要刪除「{name}」嗎？'**
  String folderDeleteConfirm(String name);

  /// No description provided for @tabLive.
  ///
  /// In zh, this message translates to:
  /// **'即時'**
  String get tabLive;

  /// No description provided for @tabActivities.
  ///
  /// In zh, this message translates to:
  /// **'題目'**
  String get tabActivities;

  /// No description provided for @tabActivitiesStaff.
  ///
  /// In zh, this message translates to:
  /// **'題庫'**
  String get tabActivitiesStaff;

  /// No description provided for @tabAttendance.
  ///
  /// In zh, this message translates to:
  /// **'點名'**
  String get tabAttendance;

  /// No description provided for @tabStats.
  ///
  /// In zh, this message translates to:
  /// **'統計'**
  String get tabStats;

  /// No description provided for @tabSettings.
  ///
  /// In zh, this message translates to:
  /// **'設定'**
  String get tabSettings;

  /// No description provided for @tabHubStudent.
  ///
  /// In zh, this message translates to:
  /// **'紀錄'**
  String get tabHubStudent;

  /// No description provided for @groupTeach.
  ///
  /// In zh, this message translates to:
  /// **'上課'**
  String get groupTeach;

  /// No description provided for @groupWork.
  ///
  /// In zh, this message translates to:
  /// **'評量'**
  String get groupWork;

  /// No description provided for @groupNews.
  ///
  /// In zh, this message translates to:
  /// **'公告'**
  String get groupNews;

  /// No description provided for @groupStudents.
  ///
  /// In zh, this message translates to:
  /// **'學生與成績'**
  String get groupStudents;

  /// No description provided for @tabLiveStaff.
  ///
  /// In zh, this message translates to:
  /// **'課堂互動'**
  String get tabLiveStaff;

  /// No description provided for @hubActivityResults.
  ///
  /// In zh, this message translates to:
  /// **'作答結果'**
  String get hubActivityResults;

  /// No description provided for @hubMyAttendance.
  ///
  /// In zh, this message translates to:
  /// **'我的出席紀錄'**
  String get hubMyAttendance;

  /// No description provided for @hubRoster.
  ///
  /// In zh, this message translates to:
  /// **'學生名單'**
  String get hubRoster;

  /// No description provided for @hubStats.
  ///
  /// In zh, this message translates to:
  /// **'作答統計'**
  String get hubStats;

  /// No description provided for @hubSettings.
  ///
  /// In zh, this message translates to:
  /// **'設定'**
  String get hubSettings;

  /// No description provided for @hubRosterHint.
  ///
  /// In zh, this message translates to:
  /// **'新增、匯入學生及管理助教'**
  String get hubRosterHint;

  /// No description provided for @hubGroupsHint.
  ///
  /// In zh, this message translates to:
  /// **'用於分組作答與同儕互評'**
  String get hubGroupsHint;

  /// No description provided for @hubAttendanceHint.
  ///
  /// In zh, this message translates to:
  /// **'各學生出席、遲到與缺席次數'**
  String get hubAttendanceHint;

  /// No description provided for @hubGradesHint.
  ///
  /// In zh, this message translates to:
  /// **'權重設定與總分'**
  String get hubGradesHint;

  /// No description provided for @hubStatsHint.
  ///
  /// In zh, this message translates to:
  /// **'答題率、答對率與課後報告'**
  String get hubStatsHint;

  /// No description provided for @hubAlertsHint.
  ///
  /// In zh, this message translates to:
  /// **'達預警條件的學生'**
  String get hubAlertsHint;

  /// No description provided for @hubExports.
  ///
  /// In zh, this message translates to:
  /// **'匯出'**
  String get hubExports;

  /// No description provided for @hubExportsHint.
  ///
  /// In zh, this message translates to:
  /// **'下載 CSV 或 Excel'**
  String get hubExportsHint;

  /// No description provided for @backToCourses.
  ///
  /// In zh, this message translates to:
  /// **'回到我的課程'**
  String get backToCourses;

  /// No description provided for @staffOnly.
  ///
  /// In zh, this message translates to:
  /// **'僅教師與助教可使用此頁面'**
  String get staffOnly;

  /// No description provided for @optional.
  ///
  /// In zh, this message translates to:
  /// **'選填'**
  String get optional;

  /// No description provided for @fieldStudentNo.
  ///
  /// In zh, this message translates to:
  /// **'學號'**
  String get fieldStudentNo;

  /// No description provided for @rosterStudents.
  ///
  /// In zh, this message translates to:
  /// **'學生'**
  String get rosterStudents;

  /// No description provided for @rosterStaff.
  ///
  /// In zh, this message translates to:
  /// **'教師與助教'**
  String get rosterStaff;

  /// No description provided for @rosterSearchHint.
  ///
  /// In zh, this message translates to:
  /// **'搜尋姓名、學號或 Email'**
  String get rosterSearchHint;

  /// No description provided for @rosterNoMatch.
  ///
  /// In zh, this message translates to:
  /// **'找不到符合的成員'**
  String get rosterNoMatch;

  /// No description provided for @rosterEmpty.
  ///
  /// In zh, this message translates to:
  /// **'名單中尚無學生，可匯入名單或單筆加入學生'**
  String get rosterEmpty;

  /// No description provided for @rosterImport.
  ///
  /// In zh, this message translates to:
  /// **'匯入名單'**
  String get rosterImport;

  /// No description provided for @memberAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增學生'**
  String get memberAdd;

  /// No description provided for @memberAddAction.
  ///
  /// In zh, this message translates to:
  /// **'新增'**
  String get memberAddAction;

  /// No description provided for @memberAdded.
  ///
  /// In zh, this message translates to:
  /// **'已加入課程'**
  String get memberAdded;

  /// No description provided for @memberAddedNewAccount.
  ///
  /// In zh, this message translates to:
  /// **'已建立邀請，系統不會寄信，請自行通知。對方以相同 Email 的 Google 或 Apple 帳號登入後即可加入，邀請 90 天內有效，可在名單續期。'**
  String get memberAddedNewAccount;

  /// No description provided for @memberAlreadyIn.
  ///
  /// In zh, this message translates to:
  /// **'這位學生已在課程中'**
  String get memberAlreadyIn;

  /// No description provided for @memberRemove.
  ///
  /// In zh, this message translates to:
  /// **'退選'**
  String get memberRemove;

  /// No description provided for @memberRemoveConfirm.
  ///
  /// In zh, this message translates to:
  /// **'退選後，作答與出缺席紀錄仍會保留。確定要將「{name}」退選嗎？'**
  String memberRemoveConfirm(String name);

  /// No description provided for @memberNotActivated.
  ///
  /// In zh, this message translates to:
  /// **'邀請中'**
  String get memberNotActivated;

  /// No description provided for @importIntro.
  ///
  /// In zh, this message translates to:
  /// **'請選擇 Excel、CSV 或學校系統匯出的名單。一般表格須包含「學號」（或 student_no）或「Email」欄位，也可僅含學號一欄。'**
  String get importIntro;

  /// No description provided for @importTemplatesTitle.
  ///
  /// In zh, this message translates to:
  /// **'範本'**
  String get importTemplatesTitle;

  /// No description provided for @importTemplatesNote.
  ///
  /// In zh, this message translates to:
  /// **'名單含 Email 時，才會新增或邀請學生。僅含學號時不會加入任何人，僅與以加課碼加入的學生比對；名單也可保留，供之後加入的學生比對。'**
  String get importTemplatesNote;

  /// No description provided for @importTemplateFullTitle.
  ///
  /// In zh, this message translates to:
  /// **'完整名單（學號、姓名、Email、組別）'**
  String get importTemplateFullTitle;

  /// No description provided for @importTemplateNumbersTitle.
  ///
  /// In zh, this message translates to:
  /// **'只有學號'**
  String get importTemplateNumbersTitle;

  /// No description provided for @importTemplateXlsx.
  ///
  /// In zh, this message translates to:
  /// **'下載 Excel'**
  String get importTemplateXlsx;

  /// No description provided for @importTemplateCsv.
  ///
  /// In zh, this message translates to:
  /// **'下載 CSV'**
  String get importTemplateCsv;

  /// No description provided for @importPick.
  ///
  /// In zh, this message translates to:
  /// **'選擇名單檔案'**
  String get importPick;

  /// No description provided for @importParsing.
  ///
  /// In zh, this message translates to:
  /// **'解析中…'**
  String get importParsing;

  /// No description provided for @importTotal.
  ///
  /// In zh, this message translates to:
  /// **'共 {n} 列'**
  String importTotal(int n);

  /// No description provided for @importNew.
  ///
  /// In zh, this message translates to:
  /// **'新帳號 {n}'**
  String importNew(int n);

  /// No description provided for @importExisting.
  ///
  /// In zh, this message translates to:
  /// **'既有帳號 {n}'**
  String importExisting(int n);

  /// No description provided for @importAlready.
  ///
  /// In zh, this message translates to:
  /// **'已在課程 {n}'**
  String importAlready(int n);

  /// No description provided for @importErrors.
  ///
  /// In zh, this message translates to:
  /// **'錯誤 {n}'**
  String importErrors(int n);

  /// No description provided for @importErrorsSkipped.
  ///
  /// In zh, this message translates to:
  /// **'錯誤列不會匯入；可修正檔案後重新選擇。'**
  String get importErrorsSkipped;

  /// No description provided for @importStatusNew.
  ///
  /// In zh, this message translates to:
  /// **'尚無帳號，將建立邀請'**
  String get importStatusNew;

  /// No description provided for @importStatusExisting.
  ///
  /// In zh, this message translates to:
  /// **'既有帳號，將加入課程'**
  String get importStatusExisting;

  /// No description provided for @importStatusAlready.
  ///
  /// In zh, this message translates to:
  /// **'已在課程中，略過'**
  String get importStatusAlready;

  /// No description provided for @importChooseAnother.
  ///
  /// In zh, this message translates to:
  /// **'重新選擇檔案'**
  String get importChooseAnother;

  /// No description provided for @importNotYetBanner.
  ///
  /// In zh, this message translates to:
  /// **'尚未匯入：目前僅為預覽。點選「確認匯入」後，名單中的學生才會加入課程。'**
  String get importNotYetBanner;

  /// No description provided for @importConfirm.
  ///
  /// In zh, this message translates to:
  /// **'確認匯入 {n} 位'**
  String importConfirm(int n);

  /// No description provided for @importDone.
  ///
  /// In zh, this message translates to:
  /// **'已加入 {n} 位學生，其中新建 {created} 個帳號'**
  String importDone(int n, int created);

  /// No description provided for @importPendingInvitations.
  ///
  /// In zh, this message translates to:
  /// **'其中 {n} 位尚無帳號，已建立邀請，系統不會寄信，請自行通知。對方以相同 Email 的 Google 或 Apple 帳號登入後即可加入，邀請 90 天內有效，可在名單續期。'**
  String importPendingInvitations(int n);

  /// No description provided for @importBackToRoster.
  ///
  /// In zh, this message translates to:
  /// **'回到名單'**
  String get importBackToRoster;

  /// No description provided for @languageTitle.
  ///
  /// In zh, this message translates to:
  /// **'語言'**
  String get languageTitle;

  /// No description provided for @languageSystem.
  ///
  /// In zh, this message translates to:
  /// **'跟隨系統'**
  String get languageSystem;

  /// No description provided for @languageZhTw.
  ///
  /// In zh, this message translates to:
  /// **'繁體中文'**
  String get languageZhTw;

  /// No description provided for @languageEn.
  ///
  /// In zh, this message translates to:
  /// **'English'**
  String get languageEn;

  /// No description provided for @attOnTime.
  ///
  /// In zh, this message translates to:
  /// **'準時'**
  String get attOnTime;

  /// No description provided for @attLate.
  ///
  /// In zh, this message translates to:
  /// **'遲到'**
  String get attLate;

  /// No description provided for @attLeave.
  ///
  /// In zh, this message translates to:
  /// **'請假'**
  String get attLeave;

  /// No description provided for @attAbsent.
  ///
  /// In zh, this message translates to:
  /// **'未到'**
  String get attAbsent;

  /// No description provided for @attModeQuick.
  ///
  /// In zh, this message translates to:
  /// **'快速點名'**
  String get attModeQuick;

  /// No description provided for @attModeGps.
  ///
  /// In zh, this message translates to:
  /// **'GPS 點名'**
  String get attModeGps;

  /// No description provided for @attModeManual.
  ///
  /// In zh, this message translates to:
  /// **'人工點名'**
  String get attModeManual;

  /// No description provided for @attModeQuickHint.
  ///
  /// In zh, this message translates to:
  /// **'學生須於時限內點選「簽到」。'**
  String get attModeQuickHint;

  /// No description provided for @attModeGpsHint.
  ///
  /// In zh, this message translates to:
  /// **'以你目前的位置為中心，超出範圍的簽到會標示為疑似場外，由你確認。'**
  String get attModeGpsHint;

  /// No description provided for @attModeManualHint.
  ///
  /// In zh, this message translates to:
  /// **'學生無法自行簽到，須於名單中逐一標記出席狀態。'**
  String get attModeManualHint;

  /// No description provided for @attPhaseOpen.
  ///
  /// In zh, this message translates to:
  /// **'進行中'**
  String get attPhaseOpen;

  /// No description provided for @attPhaseSettling.
  ///
  /// In zh, this message translates to:
  /// **'結算中…'**
  String get attPhaseSettling;

  /// No description provided for @attPhaseScheduled.
  ///
  /// In zh, this message translates to:
  /// **'排程中'**
  String get attPhaseScheduled;

  /// No description provided for @attPhaseCancelled.
  ///
  /// In zh, this message translates to:
  /// **'已取消'**
  String get attPhaseCancelled;

  /// No description provided for @attPhaseClosed.
  ///
  /// In zh, this message translates to:
  /// **'已結束'**
  String get attPhaseClosed;

  /// No description provided for @gpsOutOfRange.
  ///
  /// In zh, this message translates to:
  /// **'疑似場外'**
  String get gpsOutOfRange;

  /// No description provided for @gpsLowAccuracy.
  ///
  /// In zh, this message translates to:
  /// **'定位精確度不足'**
  String get gpsLowAccuracy;

  /// No description provided for @gpsConfirmed.
  ///
  /// In zh, this message translates to:
  /// **'位置已確認'**
  String get gpsConfirmed;

  /// No description provided for @gpsConfirmAction.
  ///
  /// In zh, this message translates to:
  /// **'確認位置'**
  String get gpsConfirmAction;

  /// No description provided for @attLeaveType.
  ///
  /// In zh, this message translates to:
  /// **'假別'**
  String get attLeaveType;

  /// No description provided for @attStart.
  ///
  /// In zh, this message translates to:
  /// **'開始點名'**
  String get attStart;

  /// No description provided for @attOnTimeMin.
  ///
  /// In zh, this message translates to:
  /// **'準時時間'**
  String get attOnTimeMin;

  /// No description provided for @attLateMin.
  ///
  /// In zh, this message translates to:
  /// **'遲到時間'**
  String get attLateMin;

  /// No description provided for @minutesUnit.
  ///
  /// In zh, this message translates to:
  /// **'分鐘'**
  String get minutesUnit;

  /// No description provided for @attRecordLate.
  ///
  /// In zh, this message translates to:
  /// **'記錄遲到（關閉時一律視為準時）'**
  String get attRecordLate;

  /// No description provided for @attCodeRequired.
  ///
  /// In zh, this message translates to:
  /// **'需要點名碼'**
  String get attCodeRequired;

  /// No description provided for @attCodeRequiredHint.
  ///
  /// In zh, this message translates to:
  /// **'學生須輸入投影上每 10 秒更新的 6 位數點名碼'**
  String get attCodeRequiredHint;

  /// No description provided for @attScanButton.
  ///
  /// In zh, this message translates to:
  /// **'掃描投影 QR code'**
  String get attScanButton;

  /// No description provided for @attScanOtherSheet.
  ///
  /// In zh, this message translates to:
  /// **'此 QR code 不屬於本次點名，請掃描投影畫面目前顯示的 QR code'**
  String get attScanOtherSheet;

  /// No description provided for @attScanNotCheckIn.
  ///
  /// In zh, this message translates to:
  /// **'此 QR code 不是 UniCou 的點名 QR code'**
  String get attScanNotCheckIn;

  /// No description provided for @scanTitle.
  ///
  /// In zh, this message translates to:
  /// **'掃描 QR code'**
  String get scanTitle;

  /// No description provided for @scanHint.
  ///
  /// In zh, this message translates to:
  /// **'對準點名、加入課程、好友或分享題目集的 QR code，會自動開啟對應的頁面。'**
  String get scanHint;

  /// No description provided for @scanOpening.
  ///
  /// In zh, this message translates to:
  /// **'正在開啟相機。系統詢問時請允許使用相機。'**
  String get scanOpening;

  /// No description provided for @scanUnknown.
  ///
  /// In zh, this message translates to:
  /// **'無法使用此 QR code。僅支援 UniCou 的點名、加入課程、好友與分享題目集 QR code。'**
  String get scanUnknown;

  /// No description provided for @scanDenied.
  ///
  /// In zh, this message translates to:
  /// **'未取得相機權限。請在系統或瀏覽器設定中允許使用相機後再試一次。'**
  String get scanDenied;

  /// No description provided for @scanBusy.
  ///
  /// In zh, this message translates to:
  /// **'相機正由其他 App 或分頁使用。請關閉後再試一次。'**
  String get scanBusy;

  /// No description provided for @scanUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'無法使用相機。'**
  String get scanUnavailable;

  /// No description provided for @attCameraLabel.
  ///
  /// In zh, this message translates to:
  /// **'相機畫面'**
  String get attCameraLabel;

  /// No description provided for @attCameraHint.
  ///
  /// In zh, this message translates to:
  /// **'將相機對準投影上的 QR code，也可直接在下方輸入點名碼'**
  String get attCameraHint;

  /// No description provided for @attCameraOpening.
  ///
  /// In zh, this message translates to:
  /// **'正在開啟相機。系統詢問時請允許使用相機，也可以直接在下方輸入點名碼。'**
  String get attCameraOpening;

  /// No description provided for @attCameraClose.
  ///
  /// In zh, this message translates to:
  /// **'關閉相機'**
  String get attCameraClose;

  /// No description provided for @attCameraDenied.
  ///
  /// In zh, this message translates to:
  /// **'未取得相機權限。請輸入點名碼，或在系統或瀏覽器設定中允許使用相機後再掃描。'**
  String get attCameraDenied;

  /// No description provided for @attCameraBusy.
  ///
  /// In zh, this message translates to:
  /// **'相機正由其他 App 或分頁使用。請輸入點名碼，或關閉後再掃描。'**
  String get attCameraBusy;

  /// No description provided for @attCameraUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'無法使用相機，請輸入點名碼。'**
  String get attCameraUnavailable;

  /// No description provided for @attProjectorClosed.
  ///
  /// In zh, this message translates to:
  /// **'點名已結束'**
  String get attProjectorClosed;

  /// No description provided for @attRadius.
  ///
  /// In zh, this message translates to:
  /// **'範圍半徑 {n} 公尺'**
  String attRadius(int n);

  /// No description provided for @attCreateManual.
  ///
  /// In zh, this message translates to:
  /// **'建立點名單'**
  String get attCreateManual;

  /// No description provided for @attOpenNow.
  ///
  /// In zh, this message translates to:
  /// **'開始'**
  String get attOpenNow;

  /// No description provided for @locServiceDisabled.
  ///
  /// In zh, this message translates to:
  /// **'裝置的定位服務已關閉，請開啟後再試。'**
  String get locServiceDisabled;

  /// No description provided for @locDenied.
  ///
  /// In zh, this message translates to:
  /// **'使用 GPS 點名需要定位權限。請允許權限後再試。'**
  String get locDenied;

  /// No description provided for @locDeniedForever.
  ///
  /// In zh, this message translates to:
  /// **'定位權限已被拒絕，請到設定中允許 UniCou 使用位置。'**
  String get locDeniedForever;

  /// No description provided for @locUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'暫時無法取得位置。請移至訊號較佳的位置後再試。'**
  String get locUnavailable;

  /// No description provided for @locOpenSettings.
  ///
  /// In zh, this message translates to:
  /// **'開啟設定'**
  String get locOpenSettings;

  /// No description provided for @locOpenBrowserSettings.
  ///
  /// In zh, this message translates to:
  /// **'請在瀏覽器網址列的網站設定中允許位置存取。'**
  String get locOpenBrowserSettings;

  /// No description provided for @attSummary.
  ///
  /// In zh, this message translates to:
  /// **'出缺席統計'**
  String get attSummary;

  /// No description provided for @attNoSheets.
  ///
  /// In zh, this message translates to:
  /// **'尚無出缺席紀錄'**
  String get attNoSheets;

  /// No description provided for @attRecordCount.
  ///
  /// In zh, this message translates to:
  /// **'{n} 筆'**
  String attRecordCount(int n);

  /// No description provided for @attClose.
  ///
  /// In zh, this message translates to:
  /// **'結束點名'**
  String get attClose;

  /// No description provided for @attCloseConfirm.
  ///
  /// In zh, this message translates to:
  /// **'結束後，學生將無法再簽到。確定要結束點名嗎？'**
  String get attCloseConfirm;

  /// No description provided for @attClosesIn.
  ///
  /// In zh, this message translates to:
  /// **'剩餘'**
  String get attClosesIn;

  /// No description provided for @attOnTimeUntil.
  ///
  /// In zh, this message translates to:
  /// **'準時截止 {time}'**
  String attOnTimeUntil(String time);

  /// No description provided for @attShowCode.
  ///
  /// In zh, this message translates to:
  /// **'投影點名碼'**
  String get attShowCode;

  /// No description provided for @liveDegraded.
  ///
  /// In zh, this message translates to:
  /// **'即時連線中斷'**
  String get liveDegraded;

  /// No description provided for @attNoneOpen.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有進行中的點名'**
  String get attNoneOpen;

  /// No description provided for @attCode.
  ///
  /// In zh, this message translates to:
  /// **'點名碼'**
  String get attCode;

  /// No description provided for @attGpsNotice.
  ///
  /// In zh, this message translates to:
  /// **'簽到時會讀取一次你的位置。'**
  String get attGpsNotice;

  /// No description provided for @offlineNotice.
  ///
  /// In zh, this message translates to:
  /// **'目前處於離線狀態。簽到紀錄將先儲存於此裝置，連線恢復後自動送出，並以伺服器接收時間判定。'**
  String get offlineNotice;

  /// No description provided for @attLocating.
  ///
  /// In zh, this message translates to:
  /// **'取得位置中…'**
  String get attLocating;

  /// No description provided for @attCheckIn.
  ///
  /// In zh, this message translates to:
  /// **'簽到'**
  String get attCheckIn;

  /// No description provided for @attLiveTag.
  ///
  /// In zh, this message translates to:
  /// **'點名中'**
  String get attLiveTag;

  /// No description provided for @attTimeLeft.
  ///
  /// In zh, this message translates to:
  /// **'距離點名結束'**
  String get attTimeLeft;

  /// No description provided for @attOnTimeLeft.
  ///
  /// In zh, this message translates to:
  /// **'準時簽到剩餘時間'**
  String get attOnTimeLeft;

  /// No description provided for @attLateTimeLeft.
  ///
  /// In zh, this message translates to:
  /// **'遲到簽到剩餘時間'**
  String get attLateTimeLeft;

  /// No description provided for @attCodeEnterHint.
  ///
  /// In zh, this message translates to:
  /// **'輸入教師投影的 {n} 位數字'**
  String attCodeEnterHint(int n);

  /// No description provided for @attStampChar.
  ///
  /// In zh, this message translates to:
  /// **'到'**
  String get attStampChar;

  /// No description provided for @attCheckedInAt.
  ///
  /// In zh, this message translates to:
  /// **'簽到時間 {time}'**
  String attCheckedInAt(String time);

  /// No description provided for @attSubmittedTeacherWillCheck.
  ///
  /// In zh, this message translates to:
  /// **'已送出，教師將確認你的位置'**
  String get attSubmittedTeacherWillCheck;

  /// No description provided for @attDelete.
  ///
  /// In zh, this message translates to:
  /// **'刪除點名單'**
  String get attDelete;

  /// No description provided for @attDeleteConfirm.
  ///
  /// In zh, this message translates to:
  /// **'刪除後，此點名單與紀錄將不再列入統計。確定要刪除嗎？'**
  String get attDeleteConfirm;

  /// No description provided for @attRecords.
  ///
  /// In zh, this message translates to:
  /// **'出缺席紀錄'**
  String get attRecords;

  /// No description provided for @exportCsv.
  ///
  /// In zh, this message translates to:
  /// **'匯出 CSV'**
  String get exportCsv;

  /// No description provided for @exportSaved.
  ///
  /// In zh, this message translates to:
  /// **'已匯出'**
  String get exportSaved;

  /// No description provided for @statsTabSummary.
  ///
  /// In zh, this message translates to:
  /// **'成績總表'**
  String get statsTabSummary;

  /// No description provided for @statsTabStudents.
  ///
  /// In zh, this message translates to:
  /// **'學生作答'**
  String get statsTabStudents;

  /// No description provided for @statsTabFolders.
  ///
  /// In zh, this message translates to:
  /// **'章節作答'**
  String get statsTabFolders;

  /// No description provided for @statsSeat.
  ///
  /// In zh, this message translates to:
  /// **'座號'**
  String get statsSeat;

  /// No description provided for @statsStudent.
  ///
  /// In zh, this message translates to:
  /// **'學生'**
  String get statsStudent;

  /// No description provided for @statsItems.
  ///
  /// In zh, this message translates to:
  /// **'題數'**
  String get statsItems;

  /// No description provided for @statsAnswered.
  ///
  /// In zh, this message translates to:
  /// **'作答數'**
  String get statsAnswered;

  /// No description provided for @statsAnswerRate.
  ///
  /// In zh, this message translates to:
  /// **'作答率'**
  String get statsAnswerRate;

  /// No description provided for @statsCorrect.
  ///
  /// In zh, this message translates to:
  /// **'答對數'**
  String get statsCorrect;

  /// No description provided for @statsCorrectRate.
  ///
  /// In zh, this message translates to:
  /// **'答對率'**
  String get statsCorrectRate;

  /// No description provided for @statsAttendanceRate.
  ///
  /// In zh, this message translates to:
  /// **'出席率'**
  String get statsAttendanceRate;

  /// No description provided for @statsFolder.
  ///
  /// In zh, this message translates to:
  /// **'章節'**
  String get statsFolder;

  /// No description provided for @statsActivities.
  ///
  /// In zh, this message translates to:
  /// **'題目數'**
  String get statsActivities;

  /// No description provided for @statsUnfiled.
  ///
  /// In zh, this message translates to:
  /// **'未分類'**
  String get statsUnfiled;

  /// No description provided for @statsAllFolders.
  ///
  /// In zh, this message translates to:
  /// **'全部章節'**
  String get statsAllFolders;

  /// No description provided for @statsClosedOnly.
  ///
  /// In zh, this message translates to:
  /// **'只計入已結束的題目與點名；進行中的題目與點名結束後計入'**
  String get statsClosedOnly;

  /// No description provided for @statsRoster.
  ///
  /// In zh, this message translates to:
  /// **'全班 {n} 人'**
  String statsRoster(int n);

  /// No description provided for @statsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無已結束的題目或點名'**
  String get statsEmpty;

  /// No description provided for @statsFolderEmpty.
  ///
  /// In zh, this message translates to:
  /// **'這個章節尚無已結束的題目'**
  String get statsFolderEmpty;

  /// No description provided for @statsComputing.
  ///
  /// In zh, this message translates to:
  /// **'課程資料量較大，統計計算中'**
  String get statsComputing;

  /// No description provided for @statsComputingRetry.
  ///
  /// In zh, this message translates to:
  /// **'{n} 秒後自動重新整理'**
  String statsComputingRetry(int n);

  /// No description provided for @statsRefreshNow.
  ///
  /// In zh, this message translates to:
  /// **'立即重新整理'**
  String get statsRefreshNow;

  /// No description provided for @exportTitle.
  ///
  /// In zh, this message translates to:
  /// **'匯出與下載紀錄'**
  String get exportTitle;

  /// No description provided for @exportKind.
  ///
  /// In zh, this message translates to:
  /// **'匯出類型'**
  String get exportKind;

  /// No description provided for @exportFormat.
  ///
  /// In zh, this message translates to:
  /// **'檔案格式'**
  String get exportFormat;

  /// No description provided for @exportKindGradeSummary.
  ///
  /// In zh, this message translates to:
  /// **'成績總表'**
  String get exportKindGradeSummary;

  /// No description provided for @exportKindAttendance.
  ///
  /// In zh, this message translates to:
  /// **'出缺席'**
  String get exportKindAttendance;

  /// No description provided for @exportKindActivityResult.
  ///
  /// In zh, this message translates to:
  /// **'作答結果'**
  String get exportKindActivityResult;

  /// No description provided for @exportFormatCsv.
  ///
  /// In zh, this message translates to:
  /// **'CSV'**
  String get exportFormatCsv;

  /// No description provided for @exportFormatXlsx.
  ///
  /// In zh, this message translates to:
  /// **'Excel（xlsx）'**
  String get exportFormatXlsx;

  /// No description provided for @exportCreate.
  ///
  /// In zh, this message translates to:
  /// **'建立匯出'**
  String get exportCreate;

  /// No description provided for @exportCreating.
  ///
  /// In zh, this message translates to:
  /// **'建立中'**
  String get exportCreating;

  /// No description provided for @exportCreated.
  ///
  /// In zh, this message translates to:
  /// **'已建立匯出。完成後將自動下載。'**
  String get exportCreated;

  /// No description provided for @exportHistory.
  ///
  /// In zh, this message translates to:
  /// **'下載紀錄'**
  String get exportHistory;

  /// No description provided for @exportRetention.
  ///
  /// In zh, this message translates to:
  /// **'匯出檔保留 {days} 天，過期請重新匯出'**
  String exportRetention(int days);

  /// No description provided for @exportEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無匯出紀錄'**
  String get exportEmpty;

  /// No description provided for @exportStatusQueued.
  ///
  /// In zh, this message translates to:
  /// **'排隊中'**
  String get exportStatusQueued;

  /// No description provided for @exportStatusRunning.
  ///
  /// In zh, this message translates to:
  /// **'產生中'**
  String get exportStatusRunning;

  /// No description provided for @exportStatusDone.
  ///
  /// In zh, this message translates to:
  /// **'已完成'**
  String get exportStatusDone;

  /// No description provided for @exportStatusFailed.
  ///
  /// In zh, this message translates to:
  /// **'失敗'**
  String get exportStatusFailed;

  /// No description provided for @exportStatusExpired.
  ///
  /// In zh, this message translates to:
  /// **'已過期'**
  String get exportStatusExpired;

  /// No description provided for @exportRows.
  ///
  /// In zh, this message translates to:
  /// **'{n} 列'**
  String exportRows(int n);

  /// No description provided for @exportExpiresAt.
  ///
  /// In zh, this message translates to:
  /// **'保留至 {time}'**
  String exportExpiresAt(String time);

  /// No description provided for @exportFailedReason.
  ///
  /// In zh, this message translates to:
  /// **'失敗原因：{reason}'**
  String exportFailedReason(String reason);

  /// No description provided for @exportDownload.
  ///
  /// In zh, this message translates to:
  /// **'下載'**
  String get exportDownload;

  /// No description provided for @exportDownloaded.
  ///
  /// In zh, this message translates to:
  /// **'已下載'**
  String get exportDownloaded;

  /// No description provided for @exportReadyDownloaded.
  ///
  /// In zh, this message translates to:
  /// **'匯出已完成，檔案已下載。'**
  String get exportReadyDownloaded;

  /// No description provided for @exportDownloadFailed.
  ///
  /// In zh, this message translates to:
  /// **'匯出已完成，但檔案下載失敗。請重試。'**
  String get exportDownloadFailed;

  /// No description provided for @toastErrorCode.
  ///
  /// In zh, this message translates to:
  /// **'錯誤碼：{code}'**
  String toastErrorCode(String code);

  /// No description provided for @attSummaryEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無已結束的點名'**
  String get attSummaryEmpty;

  /// No description provided for @attClosedSessions.
  ///
  /// In zh, this message translates to:
  /// **'共 {n} 次點名（只計已結束的點名單）'**
  String attClosedSessions(int n);

  /// No description provided for @attCodeRefreshIn.
  ///
  /// In zh, this message translates to:
  /// **'{n} 秒後更新'**
  String attCodeRefreshIn(int n);

  /// No description provided for @actTypeSingle.
  ///
  /// In zh, this message translates to:
  /// **'單選題'**
  String get actTypeSingle;

  /// No description provided for @actTypeMulti.
  ///
  /// In zh, this message translates to:
  /// **'多選題'**
  String get actTypeMulti;

  /// No description provided for @actTypeText.
  ///
  /// In zh, this message translates to:
  /// **'問答題'**
  String get actTypeText;

  /// No description provided for @actStatusDraft.
  ///
  /// In zh, this message translates to:
  /// **'草稿'**
  String get actStatusDraft;

  /// No description provided for @actStatusReady.
  ///
  /// In zh, this message translates to:
  /// **'可開放作答'**
  String get actStatusReady;

  /// No description provided for @actStatusOpen.
  ///
  /// In zh, this message translates to:
  /// **'作答中'**
  String get actStatusOpen;

  /// No description provided for @actStatusSettling.
  ///
  /// In zh, this message translates to:
  /// **'結算中…'**
  String get actStatusSettling;

  /// No description provided for @actStatusSettleFailed.
  ///
  /// In zh, this message translates to:
  /// **'結算失敗'**
  String get actStatusSettleFailed;

  /// No description provided for @actStatusClosed.
  ///
  /// In zh, this message translates to:
  /// **'已結束'**
  String get actStatusClosed;

  /// No description provided for @actNoLimit.
  ///
  /// In zh, this message translates to:
  /// **'不限時'**
  String get actNoLimit;

  /// No description provided for @actUnitSeconds.
  ///
  /// In zh, this message translates to:
  /// **'秒'**
  String get actUnitSeconds;

  /// No description provided for @actUnitMinutes.
  ///
  /// In zh, this message translates to:
  /// **'分鐘'**
  String get actUnitMinutes;

  /// No description provided for @actUnitHours.
  ///
  /// In zh, this message translates to:
  /// **'小時'**
  String get actUnitHours;

  /// No description provided for @actDurationInvalid.
  ///
  /// In zh, this message translates to:
  /// **'請輸入 1 以上的整數'**
  String get actDurationInvalid;

  /// No description provided for @actDurationTooLong.
  ///
  /// In zh, this message translates to:
  /// **'最長 3 小時'**
  String get actDurationTooLong;

  /// No description provided for @actDurationMore.
  ///
  /// In zh, this message translates to:
  /// **'增加'**
  String get actDurationMore;

  /// No description provided for @actDurationLess.
  ///
  /// In zh, this message translates to:
  /// **'減少'**
  String get actDurationLess;

  /// No description provided for @actNew.
  ///
  /// In zh, this message translates to:
  /// **'新增題目'**
  String get actNew;

  /// No description provided for @actEdit.
  ///
  /// In zh, this message translates to:
  /// **'編輯題目'**
  String get actEdit;

  /// No description provided for @actAllFolders.
  ///
  /// In zh, this message translates to:
  /// **'全部章節'**
  String get actAllFolders;

  /// No description provided for @actEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無題目'**
  String get actEmpty;

  /// No description provided for @actStudentEmpty.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有可查看的題目'**
  String get actStudentEmpty;

  /// No description provided for @actPickOne.
  ///
  /// In zh, this message translates to:
  /// **'選擇左側題目，或新增一題'**
  String get actPickOne;

  /// No description provided for @actAnonymousShort.
  ///
  /// In zh, this message translates to:
  /// **'匿名'**
  String get actAnonymousShort;

  /// No description provided for @actResponseCount.
  ///
  /// In zh, this message translates to:
  /// **'{n} 人作答'**
  String actResponseCount(int n);

  /// No description provided for @actPrompt.
  ///
  /// In zh, this message translates to:
  /// **'題目'**
  String get actPrompt;

  /// No description provided for @mathPreview.
  ///
  /// In zh, this message translates to:
  /// **'公式預覽'**
  String get mathPreview;

  /// No description provided for @mathSyntaxHint.
  ///
  /// In zh, this message translates to:
  /// **'支援公式與化學式：{examples}'**
  String mathSyntaxHint(String examples);

  /// No description provided for @actOption.
  ///
  /// In zh, this message translates to:
  /// **'選項 {letter}'**
  String actOption(String letter);

  /// No description provided for @actAddOption.
  ///
  /// In zh, this message translates to:
  /// **'新增選項'**
  String get actAddOption;

  /// No description provided for @actMarkCorrect.
  ///
  /// In zh, this message translates to:
  /// **'設為正確答案'**
  String get actMarkCorrect;

  /// No description provided for @actOptionsSingleHint.
  ///
  /// In zh, this message translates to:
  /// **'點選圓圈標記正確答案（可不設正確答案）'**
  String get actOptionsSingleHint;

  /// No description provided for @actOptionsMultiHint.
  ///
  /// In zh, this message translates to:
  /// **'勾選所有正確答案（可不設正確答案）'**
  String get actOptionsMultiHint;

  /// No description provided for @actAnonymous.
  ///
  /// In zh, this message translates to:
  /// **'匿名作答'**
  String get actAnonymous;

  /// No description provided for @actAnonymousHint.
  ///
  /// In zh, this message translates to:
  /// **'教師與助教無法查看作答者；開放作答後無法改為記名'**
  String get actAnonymousHint;

  /// No description provided for @actAllowRevise.
  ///
  /// In zh, this message translates to:
  /// **'開放修改答案'**
  String get actAllowRevise;

  /// No description provided for @actDuration.
  ///
  /// In zh, this message translates to:
  /// **'作答時間'**
  String get actDuration;

  /// No description provided for @examShortDurationTitle.
  ///
  /// In zh, this message translates to:
  /// **'作答時間過短'**
  String get examShortDurationTitle;

  /// No description provided for @examShortDurationMessage.
  ///
  /// In zh, this message translates to:
  /// **'作答時間為 5 分鐘以內，時間結束時將自動結束作答。確定要儲存嗎？'**
  String get examShortDurationMessage;

  /// No description provided for @actTitle.
  ///
  /// In zh, this message translates to:
  /// **'標題'**
  String get actTitle;

  /// No description provided for @actTitleHint.
  ///
  /// In zh, this message translates to:
  /// **'留空則以題目開頭作為標題'**
  String get actTitleHint;

  /// No description provided for @actTitleHintExam.
  ///
  /// In zh, this message translates to:
  /// **'考卷必須設定標題。學生在開考前即可看到標題，請勿包含題目內容。'**
  String get actTitleHintExam;

  /// No description provided for @sebNeedTitle.
  ///
  /// In zh, this message translates to:
  /// **'請先設定考卷標題。目前的標題取自題目內容，學生可在清單中看到。'**
  String get sebNeedTitle;

  /// No description provided for @actFolder.
  ///
  /// In zh, this message translates to:
  /// **'章節'**
  String get actFolder;

  /// No description provided for @actFolderAuto.
  ///
  /// In zh, this message translates to:
  /// **'依開放作答日期自動歸類'**
  String get actFolderAuto;

  /// No description provided for @actSaveDraft.
  ///
  /// In zh, this message translates to:
  /// **'儲存草稿'**
  String get actSaveDraft;

  /// No description provided for @actLockedNotice.
  ///
  /// In zh, this message translates to:
  /// **'此題目曾開放作答，僅能修改標題與章節。如需修改內容，請先複製題目。'**
  String get actLockedNotice;

  /// No description provided for @actLockedNoticeTags.
  ///
  /// In zh, this message translates to:
  /// **'此題目曾開放作答，題目內容已鎖定，仍可修改標題、章節與迷思概念標籤。如需修改內容，請先複製題目。'**
  String get actLockedNoticeTags;

  /// No description provided for @actConflictTitle.
  ///
  /// In zh, this message translates to:
  /// **'題目已被修改'**
  String get actConflictTitle;

  /// No description provided for @actConflictMessage.
  ///
  /// In zh, this message translates to:
  /// **'此題目已在其他地方修改。重新載入將捨棄你的修改；覆蓋則以你的版本取代最新內容。'**
  String get actConflictMessage;

  /// No description provided for @actConflictOverwrite.
  ///
  /// In zh, this message translates to:
  /// **'以目前版本覆蓋'**
  String get actConflictOverwrite;

  /// No description provided for @actPlay.
  ///
  /// In zh, this message translates to:
  /// **'開放作答'**
  String get actPlay;

  /// No description provided for @actReplay.
  ///
  /// In zh, this message translates to:
  /// **'再次開放'**
  String get actReplay;

  /// No description provided for @actStatusScheduled.
  ///
  /// In zh, this message translates to:
  /// **'已排程'**
  String get actStatusScheduled;

  /// No description provided for @actSchedule.
  ///
  /// In zh, this message translates to:
  /// **'排程開放作答'**
  String get actSchedule;

  /// No description provided for @actScheduleEdit.
  ///
  /// In zh, this message translates to:
  /// **'修改排程'**
  String get actScheduleEdit;

  /// No description provided for @actScheduleCancel.
  ///
  /// In zh, this message translates to:
  /// **'取消排程'**
  String get actScheduleCancel;

  /// No description provided for @actScheduleTitle.
  ///
  /// In zh, this message translates to:
  /// **'排程開放作答'**
  String get actScheduleTitle;

  /// No description provided for @actScheduleDuration.
  ///
  /// In zh, this message translates to:
  /// **'開放時間（到時自動結束）'**
  String get actScheduleDuration;

  /// No description provided for @actScheduledAt.
  ///
  /// In zh, this message translates to:
  /// **'將於 {at} 自動開放作答'**
  String actScheduledAt(String at);

  /// No description provided for @actOpenConsole.
  ///
  /// In zh, this message translates to:
  /// **'作答畫面'**
  String get actOpenConsole;

  /// No description provided for @actDuplicate.
  ///
  /// In zh, this message translates to:
  /// **'複製'**
  String get actDuplicate;

  /// No description provided for @actMore.
  ///
  /// In zh, this message translates to:
  /// **'更多'**
  String get actMore;

  /// No description provided for @helpLess.
  ///
  /// In zh, this message translates to:
  /// **'收合'**
  String get helpLess;

  /// No description provided for @actDelete.
  ///
  /// In zh, this message translates to:
  /// **'刪除題目'**
  String get actDelete;

  /// No description provided for @actDeleteConfirm.
  ///
  /// In zh, this message translates to:
  /// **'刪除後，此題與作答紀錄將不再列入統計。確定要刪除嗎？'**
  String get actDeleteConfirm;

  /// No description provided for @liveReadyToPlay.
  ///
  /// In zh, this message translates to:
  /// **'已備妥的題目'**
  String get liveReadyToPlay;

  /// No description provided for @liveDraftToPlay.
  ///
  /// In zh, this message translates to:
  /// **'草稿題目'**
  String get liveDraftToPlay;

  /// No description provided for @liveSaveAndPlay.
  ///
  /// In zh, this message translates to:
  /// **'儲存並開放作答'**
  String get liveSaveAndPlay;

  /// No description provided for @liveNoReady.
  ///
  /// In zh, this message translates to:
  /// **'尚無已備妥的題目，請先新增'**
  String get liveNoReady;

  /// No description provided for @liveNoReadyArchived.
  ///
  /// In zh, this message translates to:
  /// **'尚無已備妥的題目'**
  String get liveNoReadyArchived;

  /// No description provided for @classQaHint.
  ///
  /// In zh, this message translates to:
  /// **'學生匿名提問與按讚，可投影'**
  String get classQaHint;

  /// No description provided for @classQaOpen.
  ///
  /// In zh, this message translates to:
  /// **'開啟'**
  String get classQaOpen;

  /// No description provided for @classFeedbackHint.
  ///
  /// In zh, this message translates to:
  /// **'持續收集理解程度與教學速度'**
  String get classFeedbackHint;

  /// No description provided for @classFeedbackOpen.
  ///
  /// In zh, this message translates to:
  /// **'開啟'**
  String get classFeedbackOpen;

  /// No description provided for @classPulseHint.
  ///
  /// In zh, this message translates to:
  /// **'單次調查，限時 30 秒'**
  String get classPulseHint;

  /// No description provided for @classPulseStart.
  ///
  /// In zh, this message translates to:
  /// **'開始'**
  String get classPulseStart;

  /// No description provided for @classRemoteHint.
  ///
  /// In zh, this message translates to:
  /// **'以手機控制教室電腦的投影畫面'**
  String get classRemoteHint;

  /// No description provided for @classRemoteOpen.
  ///
  /// In zh, this message translates to:
  /// **'開啟'**
  String get classRemoteOpen;

  /// No description provided for @classSlidesHint.
  ///
  /// In zh, this message translates to:
  /// **'投影 PDF 講義，可於任一頁出題'**
  String get classSlidesHint;

  /// No description provided for @classSlidesOpen.
  ///
  /// In zh, this message translates to:
  /// **'選擇講義'**
  String get classSlidesOpen;

  /// No description provided for @classCheckedIn.
  ///
  /// In zh, this message translates to:
  /// **'{n}／{total}'**
  String classCheckedIn(int n, int total);

  /// No description provided for @classCheckedInSemantics.
  ///
  /// In zh, this message translates to:
  /// **'已簽到 {n} 人，共 {total} 人'**
  String classCheckedInSemantics(int n, int total);

  /// No description provided for @classSeeResults.
  ///
  /// In zh, this message translates to:
  /// **'查看結果'**
  String get classSeeResults;

  /// No description provided for @classOtherTools.
  ///
  /// In zh, this message translates to:
  /// **'其他課堂工具'**
  String get classOtherTools;

  /// No description provided for @classToolsHear.
  ///
  /// In zh, this message translates to:
  /// **'學生意見'**
  String get classToolsHear;

  /// No description provided for @classToolsScreen.
  ///
  /// In zh, this message translates to:
  /// **'投影'**
  String get classToolsScreen;

  /// No description provided for @toolOn.
  ///
  /// In zh, this message translates to:
  /// **'開啟中'**
  String get toolOn;

  /// No description provided for @feedbackLostCount.
  ///
  /// In zh, this message translates to:
  /// **'不理解 {n} 人'**
  String feedbackLostCount(int n);

  /// No description provided for @feedbackTrendOf.
  ///
  /// In zh, this message translates to:
  /// **'{choice}的比例變化'**
  String feedbackTrendOf(String choice);

  /// No description provided for @feedbackTrendChange.
  ///
  /// In zh, this message translates to:
  /// **'{from}% → {to}%'**
  String feedbackTrendChange(int from, int to);

  /// No description provided for @feedbackTrendNow.
  ///
  /// In zh, this message translates to:
  /// **'現在'**
  String get feedbackTrendNow;

  /// No description provided for @qaTurnOn.
  ///
  /// In zh, this message translates to:
  /// **'開啟提問牆'**
  String get qaTurnOn;

  /// No description provided for @attRecordsLink.
  ///
  /// In zh, this message translates to:
  /// **'點名紀錄'**
  String get attRecordsLink;

  /// No description provided for @attViewCurrent.
  ///
  /// In zh, this message translates to:
  /// **'進行中'**
  String get attViewCurrent;

  /// No description provided for @attViewHistory.
  ///
  /// In zh, this message translates to:
  /// **'過去紀錄'**
  String get attViewHistory;

  /// No description provided for @classReadyAll.
  ///
  /// In zh, this message translates to:
  /// **'查看全部'**
  String get classReadyAll;

  /// No description provided for @liveStop.
  ///
  /// In zh, this message translates to:
  /// **'停止作答'**
  String get liveStop;

  /// No description provided for @liveExtend.
  ///
  /// In zh, this message translates to:
  /// **'延長 {n} 秒'**
  String liveExtend(int n);

  /// No description provided for @liveReveal.
  ///
  /// In zh, this message translates to:
  /// **'公布正確答案'**
  String get liveReveal;

  /// No description provided for @liveQuickKeyTitle.
  ///
  /// In zh, this message translates to:
  /// **'設定正確答案'**
  String get liveQuickKeyTitle;

  /// No description provided for @liveQuickKeyHintMulti.
  ///
  /// In zh, this message translates to:
  /// **'可複選'**
  String get liveQuickKeyHintMulti;

  /// No description provided for @liveQuickKeySkip.
  ///
  /// In zh, this message translates to:
  /// **'稍後設定'**
  String get liveQuickKeySkip;

  /// No description provided for @liveQuickStart.
  ///
  /// In zh, this message translates to:
  /// **'開始作答'**
  String get liveQuickStart;

  /// No description provided for @liveRevealConfirm.
  ///
  /// In zh, this message translates to:
  /// **'公布'**
  String get liveRevealConfirm;

  /// No description provided for @liveChangeKey.
  ///
  /// In zh, this message translates to:
  /// **'修改正確答案'**
  String get liveChangeKey;

  /// No description provided for @liveShowNames.
  ///
  /// In zh, this message translates to:
  /// **'投影顯示姓名'**
  String get liveShowNames;

  /// No description provided for @liveShowNamesConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'確定要在投影畫面顯示姓名嗎？'**
  String get liveShowNamesConfirmTitle;

  /// No description provided for @liveShowNamesConfirmMessage.
  ///
  /// In zh, this message translates to:
  /// **'投影畫面將顯示作答學生的姓名，全班均可查看。確定要開啟嗎？'**
  String get liveShowNamesConfirmMessage;

  /// No description provided for @liveProjector.
  ///
  /// In zh, this message translates to:
  /// **'投影模式'**
  String get liveProjector;

  /// No description provided for @liveAnsweredCount.
  ///
  /// In zh, this message translates to:
  /// **'已作答 {n} 人'**
  String liveAnsweredCount(int n);

  /// No description provided for @liveAnsweredOf.
  ///
  /// In zh, this message translates to:
  /// **'已作答 {n} / {total}'**
  String liveAnsweredOf(int n, int total);

  /// No description provided for @liveTextAnswers.
  ///
  /// In zh, this message translates to:
  /// **'共 {n} 則回答'**
  String liveTextAnswers(int n);

  /// No description provided for @liveCorrectRate.
  ///
  /// In zh, this message translates to:
  /// **'答對 {n} 人（{pct}%）'**
  String liveCorrectRate(int n, int pct);

  /// No description provided for @liveResponses.
  ///
  /// In zh, this message translates to:
  /// **'作答名單（{n}）'**
  String liveResponses(int n);

  /// No description provided for @liveNoResponses.
  ///
  /// In zh, this message translates to:
  /// **'尚無人作答'**
  String get liveNoResponses;

  /// No description provided for @liveAnonymousRespondent.
  ///
  /// In zh, this message translates to:
  /// **'匿名'**
  String get liveAnonymousRespondent;

  /// No description provided for @liveVotes.
  ///
  /// In zh, this message translates to:
  /// **'{n} 票 · {pct}%'**
  String liveVotes(int n, int pct);

  /// No description provided for @liveCorrectAnswer.
  ///
  /// In zh, this message translates to:
  /// **'正確答案'**
  String get liveCorrectAnswer;

  /// No description provided for @liveYourChoice.
  ///
  /// In zh, this message translates to:
  /// **'你的選擇'**
  String get liveYourChoice;

  /// No description provided for @liveCheckInPrompt.
  ///
  /// In zh, this message translates to:
  /// **'點名進行中，尚未簽到'**
  String get liveCheckInPrompt;

  /// No description provided for @liveGoCheckIn.
  ///
  /// In zh, this message translates to:
  /// **'前往簽到'**
  String get liveGoCheckIn;

  /// No description provided for @liveNoneOpen.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有作答中的題目'**
  String get liveNoneOpen;

  /// No description provided for @liveEnded.
  ///
  /// In zh, this message translates to:
  /// **'作答已結束'**
  String get liveEnded;

  /// No description provided for @liveEndedUnanswered.
  ///
  /// In zh, this message translates to:
  /// **'作答已結束，未送出答案'**
  String get liveEndedUnanswered;

  /// No description provided for @liveAnonymousNotice.
  ///
  /// In zh, this message translates to:
  /// **'匿名作答：教師無法查看你的姓名'**
  String get liveAnonymousNotice;

  /// No description provided for @liveTextHint.
  ///
  /// In zh, this message translates to:
  /// **'輸入回答'**
  String get liveTextHint;

  /// No description provided for @liveCorrect.
  ///
  /// In zh, this message translates to:
  /// **'答對'**
  String get liveCorrect;

  /// No description provided for @liveWrong.
  ///
  /// In zh, this message translates to:
  /// **'答錯'**
  String get liveWrong;

  /// No description provided for @liveAnswered.
  ///
  /// In zh, this message translates to:
  /// **'已作答'**
  String get liveAnswered;

  /// No description provided for @liveAnsweredAt.
  ///
  /// In zh, this message translates to:
  /// **'已作答 {time}'**
  String liveAnsweredAt(String time);

  /// No description provided for @liveOfflineNotice.
  ///
  /// In zh, this message translates to:
  /// **'目前處於離線狀態。答案將先儲存於此裝置，連線恢復後自動送出。'**
  String get liveOfflineNotice;

  /// No description provided for @liveSubmit.
  ///
  /// In zh, this message translates to:
  /// **'送出'**
  String get liveSubmit;

  /// No description provided for @liveSubmitRevision.
  ///
  /// In zh, this message translates to:
  /// **'送出修改'**
  String get liveSubmitRevision;

  /// No description provided for @liveRevise.
  ///
  /// In zh, this message translates to:
  /// **'修改答案'**
  String get liveRevise;

  /// No description provided for @liveDone.
  ///
  /// In zh, this message translates to:
  /// **'完成'**
  String get liveDone;

  /// No description provided for @tabAssignments.
  ///
  /// In zh, this message translates to:
  /// **'作業'**
  String get tabAssignments;

  /// No description provided for @uploadPickFile.
  ///
  /// In zh, this message translates to:
  /// **'選擇檔案'**
  String get uploadPickFile;

  /// No description provided for @uploadPickPhoto.
  ///
  /// In zh, this message translates to:
  /// **'從相簿選擇'**
  String get uploadPickPhoto;

  /// No description provided for @uploadTakePhoto.
  ///
  /// In zh, this message translates to:
  /// **'拍照'**
  String get uploadTakePhoto;

  /// No description provided for @uploadPreparing.
  ///
  /// In zh, this message translates to:
  /// **'準備上傳…'**
  String get uploadPreparing;

  /// No description provided for @uploadProgress.
  ///
  /// In zh, this message translates to:
  /// **'上傳中 {pct}%'**
  String uploadProgress(int pct);

  /// No description provided for @uploadDone.
  ///
  /// In zh, this message translates to:
  /// **'上傳完成'**
  String get uploadDone;

  /// No description provided for @uploadCancelled.
  ///
  /// In zh, this message translates to:
  /// **'已取消上傳'**
  String get uploadCancelled;

  /// No description provided for @uploadCancel.
  ///
  /// In zh, this message translates to:
  /// **'取消上傳'**
  String get uploadCancel;

  /// No description provided for @uploadRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除'**
  String get uploadRemove;

  /// No description provided for @uploadEmpty.
  ///
  /// In zh, this message translates to:
  /// **'檔案沒有內容'**
  String get uploadEmpty;

  /// No description provided for @uploadTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'檔案過大，單檔上限 {max}'**
  String uploadTooLarge(String max);

  /// No description provided for @uploadMaxSize.
  ///
  /// In zh, this message translates to:
  /// **'單檔上限 {max}'**
  String uploadMaxSize(String max);

  /// No description provided for @uploadDownload.
  ///
  /// In zh, this message translates to:
  /// **'下載'**
  String get uploadDownload;

  /// No description provided for @uploadPasteImage.
  ///
  /// In zh, this message translates to:
  /// **'貼上剪貼簿的圖片'**
  String get uploadPasteImage;

  /// No description provided for @uploadPasteNone.
  ///
  /// In zh, this message translates to:
  /// **'剪貼簿中沒有圖片'**
  String get uploadPasteNone;

  /// No description provided for @showInFinder.
  ///
  /// In zh, this message translates to:
  /// **'在 Finder 中顯示'**
  String get showInFinder;

  /// No description provided for @showInExplorer.
  ///
  /// In zh, this message translates to:
  /// **'在檔案總管中顯示'**
  String get showInExplorer;

  /// No description provided for @dropHint.
  ///
  /// In zh, this message translates to:
  /// **'也可將檔案拖曳至此視窗'**
  String get dropHint;

  /// No description provided for @dropWrongType.
  ///
  /// In zh, this message translates to:
  /// **'此處僅支援以下檔案：{types}'**
  String dropWrongType(String types);

  /// No description provided for @uploadSaved.
  ///
  /// In zh, this message translates to:
  /// **'已下載 {name}'**
  String uploadSaved(String name);

  /// No description provided for @hwNew.
  ///
  /// In zh, this message translates to:
  /// **'新增作業'**
  String get hwNew;

  /// No description provided for @hwEdit.
  ///
  /// In zh, this message translates to:
  /// **'編輯作業'**
  String get hwEdit;

  /// No description provided for @hwEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無作業。請點選「新增作業」以建立作業。'**
  String get hwEmpty;

  /// No description provided for @hwStudentEmpty.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有作業'**
  String get hwStudentEmpty;

  /// No description provided for @hwMissing.
  ///
  /// In zh, this message translates to:
  /// **'找不到這份作業，可能已被刪除'**
  String get hwMissing;

  /// No description provided for @hwTitle.
  ///
  /// In zh, this message translates to:
  /// **'作業名稱'**
  String get hwTitle;

  /// No description provided for @hwBody.
  ///
  /// In zh, this message translates to:
  /// **'說明'**
  String get hwBody;

  /// No description provided for @hwHasDue.
  ///
  /// In zh, this message translates to:
  /// **'設定截止時間'**
  String get hwHasDue;

  /// No description provided for @hwDue.
  ///
  /// In zh, this message translates to:
  /// **'截止時間'**
  String get hwDue;

  /// No description provided for @hwFilesExpireOn.
  ///
  /// In zh, this message translates to:
  /// **'繳交的檔案保存至 {date}，到期後會刪除檔案（成績與評語保留）'**
  String hwFilesExpireOn(String date);

  /// No description provided for @hwFilesExpired.
  ///
  /// In zh, this message translates to:
  /// **'繳交的檔案已超過保存期限而刪除（成績與評語保留）'**
  String get hwFilesExpired;

  /// No description provided for @hwMoreOptions.
  ///
  /// In zh, this message translates to:
  /// **'更多選項'**
  String get hwMoreOptions;

  /// No description provided for @actImagesExpireOn.
  ///
  /// In zh, this message translates to:
  /// **'學生拍照作答的圖片保存至 {date}，到期後會刪除圖片（文字與成績保留）'**
  String actImagesExpireOn(String date);

  /// No description provided for @actImagesExpired.
  ///
  /// In zh, this message translates to:
  /// **'學生拍照作答的圖片已超過保存期限而刪除（文字與成績保留）'**
  String get actImagesExpired;

  /// No description provided for @actKeepImages.
  ///
  /// In zh, this message translates to:
  /// **'圖片延長保存一年'**
  String get actKeepImages;

  /// No description provided for @mediaExpired.
  ///
  /// In zh, this message translates to:
  /// **'圖片已超過保存期限而刪除'**
  String get mediaExpired;

  /// No description provided for @err_live_errImagesExpired.
  ///
  /// In zh, this message translates to:
  /// **'拍照作答的圖片已超過保存期限而刪除，無法再延長'**
  String get err_live_errImagesExpired;

  /// No description provided for @err_live_errImagesKeepMax.
  ///
  /// In zh, this message translates to:
  /// **'拍照作答的圖片已延長到最長保存期限（結束後兩年），無法再延長'**
  String get err_live_errImagesKeepMax;

  /// No description provided for @hwKeepFiles.
  ///
  /// In zh, this message translates to:
  /// **'延長保存一年'**
  String get hwKeepFiles;

  /// No description provided for @err_hw_errFilesExpired.
  ///
  /// In zh, this message translates to:
  /// **'繳交的檔案已超過保存期限而刪除，無法再延長'**
  String get err_hw_errFilesExpired;

  /// No description provided for @err_hw_errKeepMax.
  ///
  /// In zh, this message translates to:
  /// **'繳交的檔案已延長到最長保存期限（截止後兩年），無法再延長'**
  String get err_hw_errKeepMax;

  /// No description provided for @hwDueAt.
  ///
  /// In zh, this message translates to:
  /// **'截止 {time}'**
  String hwDueAt(String time);

  /// No description provided for @hwNoDue.
  ///
  /// In zh, this message translates to:
  /// **'無期限'**
  String get hwNoDue;

  /// No description provided for @hwDueInPast.
  ///
  /// In zh, this message translates to:
  /// **'截止時間已過，學生將無法繳交'**
  String get hwDueInPast;

  /// No description provided for @hwAttachments.
  ///
  /// In zh, this message translates to:
  /// **'附件'**
  String get hwAttachments;

  /// No description provided for @hwAddAttachment.
  ///
  /// In zh, this message translates to:
  /// **'加入附件'**
  String get hwAddAttachment;

  /// No description provided for @hwAttachmentsHint.
  ///
  /// In zh, this message translates to:
  /// **'最多 {n} 個，任何格式'**
  String hwAttachmentsHint(int n);

  /// No description provided for @hwSaveDraft.
  ///
  /// In zh, this message translates to:
  /// **'儲存草稿'**
  String get hwSaveDraft;

  /// No description provided for @hwPublish.
  ///
  /// In zh, this message translates to:
  /// **'發布'**
  String get hwPublish;

  /// No description provided for @hwClose.
  ///
  /// In zh, this message translates to:
  /// **'關閉繳交'**
  String get hwClose;

  /// No description provided for @hwCloseConfirm.
  ///
  /// In zh, this message translates to:
  /// **'關閉後，學生將無法繳交。確定要關閉嗎？'**
  String get hwCloseConfirm;

  /// No description provided for @hwDeleteConfirm.
  ///
  /// In zh, this message translates to:
  /// **'刪除後，學生將無法查看此作業。確定要刪除嗎？'**
  String get hwDeleteConfirm;

  /// No description provided for @hwStatusDraft.
  ///
  /// In zh, this message translates to:
  /// **'草稿'**
  String get hwStatusDraft;

  /// No description provided for @hwStatusPublished.
  ///
  /// In zh, this message translates to:
  /// **'繳交中'**
  String get hwStatusPublished;

  /// No description provided for @hwStatusClosed.
  ///
  /// In zh, this message translates to:
  /// **'已截止'**
  String get hwStatusClosed;

  /// No description provided for @hwSubmissions.
  ///
  /// In zh, this message translates to:
  /// **'繳交狀況'**
  String get hwSubmissions;

  /// No description provided for @hwSubmittedCount.
  ///
  /// In zh, this message translates to:
  /// **'已繳 {n} / {total} 人'**
  String hwSubmittedCount(int n, int total);

  /// No description provided for @hwNoStudents.
  ///
  /// In zh, this message translates to:
  /// **'課程尚無學生'**
  String get hwNoStudents;

  /// No description provided for @hwNotSubmitted.
  ///
  /// In zh, this message translates to:
  /// **'未繳交'**
  String get hwNotSubmitted;

  /// No description provided for @hwSubmitted.
  ///
  /// In zh, this message translates to:
  /// **'已繳交'**
  String get hwSubmitted;

  /// No description provided for @hwMissed.
  ///
  /// In zh, this message translates to:
  /// **'逾期未繳'**
  String get hwMissed;

  /// No description provided for @hwSubmittedAt.
  ///
  /// In zh, this message translates to:
  /// **'{time} 繳交（第 {version} 版）'**
  String hwSubmittedAt(String time, int version);

  /// No description provided for @hwVersion.
  ///
  /// In zh, this message translates to:
  /// **'第 {version} 版'**
  String hwVersion(int version);

  /// No description provided for @hwMySubmission.
  ///
  /// In zh, this message translates to:
  /// **'我的繳交'**
  String get hwMySubmission;

  /// No description provided for @hwReuploadHint.
  ///
  /// In zh, this message translates to:
  /// **'重新繳交後，將以本次的全部檔案與連結取代前一次繳交的內容。'**
  String get hwReuploadHint;

  /// No description provided for @hwPastDue.
  ///
  /// In zh, this message translates to:
  /// **'已超過繳交期限，無法再上傳'**
  String get hwPastDue;

  /// No description provided for @hwSubmitDone.
  ///
  /// In zh, this message translates to:
  /// **'已繳交作業'**
  String get hwSubmitDone;

  /// No description provided for @hwFilesNotAdded.
  ///
  /// In zh, this message translates to:
  /// **'尚有 {count} 個檔案未加入，請確認後再新增'**
  String hwFilesNotAdded(int count);

  /// No description provided for @hwAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增'**
  String get hwAdd;

  /// No description provided for @zoneTaipei.
  ///
  /// In zh, this message translates to:
  /// **'台北'**
  String get zoneTaipei;

  /// No description provided for @zoneHongKong.
  ///
  /// In zh, this message translates to:
  /// **'香港'**
  String get zoneHongKong;

  /// No description provided for @zoneShanghai.
  ///
  /// In zh, this message translates to:
  /// **'上海'**
  String get zoneShanghai;

  /// No description provided for @zoneTokyo.
  ///
  /// In zh, this message translates to:
  /// **'東京'**
  String get zoneTokyo;

  /// No description provided for @zoneSeoul.
  ///
  /// In zh, this message translates to:
  /// **'首爾'**
  String get zoneSeoul;

  /// No description provided for @zoneNewYork.
  ///
  /// In zh, this message translates to:
  /// **'紐約'**
  String get zoneNewYork;

  /// No description provided for @zoneSydney.
  ///
  /// In zh, this message translates to:
  /// **'雪梨'**
  String get zoneSydney;

  /// No description provided for @zoneLondon.
  ///
  /// In zh, this message translates to:
  /// **'倫敦'**
  String get zoneLondon;

  /// No description provided for @zoneWithCourse.
  ///
  /// In zh, this message translates to:
  /// **'{time} · 課程時間 {course}'**
  String zoneWithCourse(String time, String course);

  /// No description provided for @zoneTimeIn.
  ///
  /// In zh, this message translates to:
  /// **'{time}（{city}）'**
  String zoneTimeIn(String time, String city);

  /// No description provided for @zoneCourseTime.
  ///
  /// In zh, this message translates to:
  /// **'課程時間 {time}'**
  String zoneCourseTime(Object time);

  /// No description provided for @zoneNote.
  ///
  /// In zh, this message translates to:
  /// **'以你的時間顯示，課程時間以{city}為準'**
  String zoneNote(Object city);

  /// No description provided for @hwAddFile.
  ///
  /// In zh, this message translates to:
  /// **'檔案'**
  String get hwAddFile;

  /// No description provided for @hwAddLinkItem.
  ///
  /// In zh, this message translates to:
  /// **'連結'**
  String get hwAddLinkItem;

  /// No description provided for @hwAddLink.
  ///
  /// In zh, this message translates to:
  /// **'新增連結'**
  String get hwAddLink;

  /// No description provided for @hwLinkLabel.
  ///
  /// In zh, this message translates to:
  /// **'連結網址'**
  String get hwLinkLabel;

  /// No description provided for @hwLinkHelp.
  ///
  /// In zh, this message translates to:
  /// **'例如雲端硬碟文件、影片或網站。請先確認教師有權限開啟。'**
  String get hwLinkHelp;

  /// No description provided for @hwLinkAdd.
  ///
  /// In zh, this message translates to:
  /// **'加入'**
  String get hwLinkAdd;

  /// No description provided for @hwLinkOpen.
  ///
  /// In zh, this message translates to:
  /// **'開啟連結'**
  String get hwLinkOpen;

  /// No description provided for @hwLinkOpenFailed.
  ///
  /// In zh, this message translates to:
  /// **'無法開啟連結'**
  String get hwLinkOpenFailed;

  /// No description provided for @hwLinkCount.
  ///
  /// In zh, this message translates to:
  /// **'{count} 個連結'**
  String hwLinkCount(int count);

  /// No description provided for @hwOpenSubmission.
  ///
  /// In zh, this message translates to:
  /// **'開啟繳交內容'**
  String get hwOpenSubmission;

  /// No description provided for @v_hw_validation_link.
  ///
  /// In zh, this message translates to:
  /// **'請輸入以 https:// 開頭的完整網址'**
  String get v_hw_validation_link;

  /// No description provided for @v_hw_validation_submissionCount.
  ///
  /// In zh, this message translates to:
  /// **'請附上 1 到 10 個檔案或連結'**
  String get v_hw_validation_submissionCount;

  /// No description provided for @hwSubmit.
  ///
  /// In zh, this message translates to:
  /// **'繳交作業'**
  String get hwSubmit;

  /// No description provided for @hwResubmit.
  ///
  /// In zh, this message translates to:
  /// **'重新繳交'**
  String get hwResubmit;

  /// No description provided for @hwRemoveFile.
  ///
  /// In zh, this message translates to:
  /// **'移除'**
  String get hwRemoveFile;

  /// No description provided for @hwStagedTag.
  ///
  /// In zh, this message translates to:
  /// **'尚未繳交'**
  String get hwStagedTag;

  /// No description provided for @hwStagedHint.
  ///
  /// In zh, this message translates to:
  /// **'以上內容尚未繳交。點選下方按鈕後才完成繳交。'**
  String get hwStagedHint;

  /// No description provided for @hwFilesLimit.
  ///
  /// In zh, this message translates to:
  /// **'檔案與連結合計最多 {max} 個。全部加入後，點選「繳交」一次送出。'**
  String hwFilesLimit(int max);

  /// No description provided for @hwFileCount.
  ///
  /// In zh, this message translates to:
  /// **'{count} 個檔案'**
  String hwFileCount(int count);

  /// No description provided for @hwScored.
  ///
  /// In zh, this message translates to:
  /// **'批改'**
  String get hwScored;

  /// No description provided for @hwScoredHint.
  ///
  /// In zh, this message translates to:
  /// **'設定滿分後可逐份評分；未設定時，平時成績僅計算是否繳交'**
  String get hwScoredHint;

  /// No description provided for @hwMaxScore.
  ///
  /// In zh, this message translates to:
  /// **'滿分'**
  String get hwMaxScore;

  /// No description provided for @hwScoreOf.
  ///
  /// In zh, this message translates to:
  /// **'{score} / {max} 分'**
  String hwScoreOf(String score, String max);

  /// No description provided for @hwFullMarksOf.
  ///
  /// In zh, this message translates to:
  /// **'滿分 {max} 分'**
  String hwFullMarksOf(String max);

  /// No description provided for @hwNotGraded.
  ///
  /// In zh, this message translates to:
  /// **'未批改'**
  String get hwNotGraded;

  /// No description provided for @hwGradedCount.
  ///
  /// In zh, this message translates to:
  /// **'已批改 {n} / {total} 份'**
  String hwGradedCount(int n, int total);

  /// No description provided for @hwGrade.
  ///
  /// In zh, this message translates to:
  /// **'批改'**
  String get hwGrade;

  /// No description provided for @hwGradeTitle.
  ///
  /// In zh, this message translates to:
  /// **'批改：{name}'**
  String hwGradeTitle(String name);

  /// No description provided for @hwScore.
  ///
  /// In zh, this message translates to:
  /// **'分數'**
  String get hwScore;

  /// No description provided for @hwFeedback.
  ///
  /// In zh, this message translates to:
  /// **'評語'**
  String get hwFeedback;

  /// No description provided for @hwFeedbackHint.
  ///
  /// In zh, this message translates to:
  /// **'給學生的評語（選填）'**
  String get hwFeedbackHint;

  /// No description provided for @hwGiveFullMarks.
  ///
  /// In zh, this message translates to:
  /// **'設定為滿分'**
  String get hwGiveFullMarks;

  /// No description provided for @hwGradeSaved.
  ///
  /// In zh, this message translates to:
  /// **'已儲存批改結果'**
  String get hwGradeSaved;

  /// No description provided for @hwRelease.
  ///
  /// In zh, this message translates to:
  /// **'公布成績'**
  String get hwRelease;

  /// No description provided for @hwUnrelease.
  ///
  /// In zh, this message translates to:
  /// **'取消公布'**
  String get hwUnrelease;

  /// No description provided for @hwReleaseConfirm.
  ///
  /// In zh, this message translates to:
  /// **'公布後，學生可查看自己的分數與評語，成績將計入平時成績。確定要公布嗎？'**
  String get hwReleaseConfirm;

  /// No description provided for @hwReleaseUngraded.
  ///
  /// In zh, this message translates to:
  /// **'仍有 {n} 份已繳交但未批改，公布後在平時成績以 0 分計算。'**
  String hwReleaseUngraded(int n);

  /// No description provided for @hwUnreleaseConfirm.
  ///
  /// In zh, this message translates to:
  /// **'取消公布後，學生將無法查看分數與評語，此作業也暫不計入平時成績。確定要取消公布嗎？'**
  String get hwUnreleaseConfirm;

  /// No description provided for @hwReleaseGradeHidden.
  ///
  /// In zh, this message translates to:
  /// **'學生目前無法查看平時成績總分。如需開放，請至「學生與成績」的「平時成績」，開啟「學生可查看」。'**
  String get hwReleaseGradeHidden;

  /// No description provided for @hwReleased.
  ///
  /// In zh, this message translates to:
  /// **'成績已公布'**
  String get hwReleased;

  /// No description provided for @hwNotReleased.
  ///
  /// In zh, this message translates to:
  /// **'成績尚未公布，學生無法查看'**
  String get hwNotReleased;

  /// No description provided for @hwResubmitted.
  ///
  /// In zh, this message translates to:
  /// **'學生於批改後重新繳交，待重新批改'**
  String get hwResubmitted;

  /// No description provided for @hwGradeHandedInAgain.
  ///
  /// In zh, this message translates to:
  /// **'學生已重新繳交，本次批改未儲存。請確認檔案後重新儲存。'**
  String get hwGradeHandedInAgain;

  /// No description provided for @hwUnscoreTitle.
  ///
  /// In zh, this message translates to:
  /// **'關閉批改？'**
  String get hwUnscoreTitle;

  /// No description provided for @hwUnscoreMessage.
  ///
  /// In zh, this message translates to:
  /// **'這份作業已有分數。關閉批改後，分數會被隱藏、不再計入平時成績；之後重新開啟批改，原本的分數會恢復。'**
  String get hwUnscoreMessage;

  /// No description provided for @hwUnscoreConfirm.
  ///
  /// In zh, this message translates to:
  /// **'關閉批改'**
  String get hwUnscoreConfirm;

  /// No description provided for @hwMyGrade.
  ///
  /// In zh, this message translates to:
  /// **'成績'**
  String get hwMyGrade;

  /// No description provided for @hwGradePending.
  ///
  /// In zh, this message translates to:
  /// **'教師公布成績後，此處將顯示分數與評語。'**
  String get hwGradePending;

  /// No description provided for @hwGradeForPrevious.
  ///
  /// In zh, this message translates to:
  /// **'此成績對應前一版繳交，教師尚未依新版本重新批改'**
  String get hwGradeForPrevious;

  /// No description provided for @hwFfTitle.
  ///
  /// In zh, this message translates to:
  /// **'回饋先行'**
  String get hwFfTitle;

  /// No description provided for @hwFfOnLabel.
  ///
  /// In zh, this message translates to:
  /// **'回饋先行進行中'**
  String get hwFfOnLabel;

  /// No description provided for @hwFfIntro.
  ///
  /// In zh, this message translates to:
  /// **'開啟後，學生須先閱讀評語，選擇一項後續修改重點（或上傳修訂版），才能查看分數。期限屆滿後，所有學生的分數將自動顯示；教師亦可隨時直接公布成績。平時成績仍於公布後才計入。'**
  String get hwFfIntro;

  /// No description provided for @hwFfOff.
  ///
  /// In zh, this message translates to:
  /// **'這份作業尚未開啟回饋先行'**
  String get hwFfOff;

  /// No description provided for @hwFfUngraded.
  ///
  /// In zh, this message translates to:
  /// **'仍有 {n} 份已繳交的作業沒有分數或文字評語，全部批改完成後才能開啟'**
  String hwFfUngraded(int n);

  /// No description provided for @hwFfEnable.
  ///
  /// In zh, this message translates to:
  /// **'開啟回饋先行'**
  String get hwFfEnable;

  /// No description provided for @hwFfEdit.
  ///
  /// In zh, this message translates to:
  /// **'調整期限'**
  String get hwFfEdit;

  /// No description provided for @hwFfDays.
  ///
  /// In zh, this message translates to:
  /// **'回應期限'**
  String get hwFfDays;

  /// No description provided for @hwFfDaysN.
  ///
  /// In zh, this message translates to:
  /// **'{n} 天'**
  String hwFfDaysN(int n);

  /// No description provided for @hwFfAllowRevision.
  ///
  /// In zh, this message translates to:
  /// **'允許上傳一次修訂版'**
  String get hwFfAllowRevision;

  /// No description provided for @hwFfAllowRevisionHint.
  ///
  /// In zh, this message translates to:
  /// **'原繳交內容會保留，修訂版另行儲存'**
  String get hwFfAllowRevisionHint;

  /// No description provided for @hwFfUntil.
  ///
  /// In zh, this message translates to:
  /// **'回應期限：{date}'**
  String hwFfUntil(String date);

  /// No description provided for @hwFfRevisionOn.
  ///
  /// In zh, this message translates to:
  /// **'接受修訂版'**
  String get hwFfRevisionOn;

  /// No description provided for @hwFfRevisionOff.
  ///
  /// In zh, this message translates to:
  /// **'不接受修訂版'**
  String get hwFfRevisionOff;

  /// No description provided for @hwFfCounts.
  ///
  /// In zh, this message translates to:
  /// **'共 {students} 人：未查看 {notOpened}、已查看未回應 {opened}、已回應 {responded}（待確認 {toReview}）'**
  String hwFfCounts(int students, int notOpened, int opened, int responded, int toReview);

  /// No description provided for @hwFfRemind.
  ///
  /// In zh, this message translates to:
  /// **'提醒未回應的學生'**
  String get hwFfRemind;

  /// No description provided for @hwFfReminded.
  ///
  /// In zh, this message translates to:
  /// **'已提醒 {n} 位學生'**
  String hwFfReminded(int n);

  /// No description provided for @hwFfRemindNone.
  ///
  /// In zh, this message translates to:
  /// **'所有人皆已回應，無須提醒'**
  String get hwFfRemindNone;

  /// No description provided for @hwFfTurnOff.
  ///
  /// In zh, this message translates to:
  /// **'關閉回饋先行'**
  String get hwFfTurnOff;

  /// No description provided for @hwFfTurnOffConfirm.
  ///
  /// In zh, this message translates to:
  /// **'關閉後將恢復一般的成績公布方式：尚未回應的學生無法查看分數，已回應的學生仍可查看，回應也會保留。確定要關閉嗎？'**
  String get hwFfTurnOffConfirm;

  /// No description provided for @hwFfStateNotOpened.
  ///
  /// In zh, this message translates to:
  /// **'尚未查看評語'**
  String get hwFfStateNotOpened;

  /// No description provided for @hwFfStateOpened.
  ///
  /// In zh, this message translates to:
  /// **'已查看評語，尚未回應'**
  String get hwFfStateOpened;

  /// No description provided for @hwFfStateResponded.
  ///
  /// In zh, this message translates to:
  /// **'已回應'**
  String get hwFfStateResponded;

  /// No description provided for @hwFfPoint.
  ///
  /// In zh, this message translates to:
  /// **'修改重點：{text}'**
  String hwFfPoint(String text);

  /// No description provided for @hwFfRevision.
  ///
  /// In zh, this message translates to:
  /// **'修訂版'**
  String get hwFfRevision;

  /// No description provided for @hwFfAccept.
  ///
  /// In zh, this message translates to:
  /// **'採納'**
  String get hwFfAccept;

  /// No description provided for @hwFfReject.
  ///
  /// In zh, this message translates to:
  /// **'不採納'**
  String get hwFfReject;

  /// No description provided for @hwFfAccepted.
  ///
  /// In zh, this message translates to:
  /// **'已採納'**
  String get hwFfAccepted;

  /// No description provided for @hwFfRejected.
  ///
  /// In zh, this message translates to:
  /// **'未採納'**
  String get hwFfRejected;

  /// No description provided for @hwFfLocked.
  ///
  /// In zh, this message translates to:
  /// **'教師已開啟回饋先行：請先閱讀評語並說明後續修改方式，即可查看分數。{date} 之後，分數將自動顯示。'**
  String hwFfLocked(String date);

  /// No description provided for @hwFfOpen.
  ///
  /// In zh, this message translates to:
  /// **'查看評語'**
  String get hwFfOpen;

  /// No description provided for @hwFfPick.
  ///
  /// In zh, this message translates to:
  /// **'請選擇一項後續修改重點。'**
  String get hwFfPick;

  /// No description provided for @hwFfNote.
  ///
  /// In zh, this message translates to:
  /// **'修改方式說明（20 至 200 字）'**
  String get hwFfNote;

  /// No description provided for @hwFfNoteOptional.
  ///
  /// In zh, this message translates to:
  /// **'修改方式說明（20 至 200 字；上傳修訂版時可免填）'**
  String get hwFfNoteOptional;

  /// No description provided for @hwFfRevise.
  ///
  /// In zh, this message translates to:
  /// **'上傳修訂版'**
  String get hwFfRevise;

  /// No description provided for @hwFfReviseHint.
  ///
  /// In zh, this message translates to:
  /// **'僅能上傳一次，原繳交內容會保留'**
  String get hwFfReviseHint;

  /// No description provided for @hwFfSubmit.
  ///
  /// In zh, this message translates to:
  /// **'送出回應'**
  String get hwFfSubmit;

  /// No description provided for @hwFfOnce.
  ///
  /// In zh, this message translates to:
  /// **'僅能回應一次，期限為 {date}'**
  String hwFfOnce(String date);

  /// No description provided for @hwFeedbackLine.
  ///
  /// In zh, this message translates to:
  /// **'評語：{text}'**
  String hwFeedbackLine(String text);

  /// No description provided for @gradeHwColumn.
  ///
  /// In zh, this message translates to:
  /// **'{title}（{marks}）'**
  String gradeHwColumn(String title, String marks);

  /// No description provided for @gradeHwUnreleased.
  ///
  /// In zh, this message translates to:
  /// **'{marks}，未公布'**
  String gradeHwUnreleased(String marks);

  /// No description provided for @err_tas_errIsOwner.
  ///
  /// In zh, this message translates to:
  /// **'主授教師無法同時擔任助教'**
  String get err_tas_errIsOwner;

  /// No description provided for @err_tas_errNotEligible.
  ///
  /// In zh, this message translates to:
  /// **'此帳號無法擔任助教（限助教或教師帳號）'**
  String get err_tas_errNotEligible;

  /// No description provided for @err_courses_errHistoryDisabled.
  ///
  /// In zh, this message translates to:
  /// **'教師已關閉本課程的歷史紀錄'**
  String get err_courses_errHistoryDisabled;

  /// No description provided for @err_group_errNameTaken.
  ///
  /// In zh, this message translates to:
  /// **'已有同名的組別'**
  String get err_group_errNameTaken;

  /// No description provided for @err_group_errTooMany.
  ///
  /// In zh, this message translates to:
  /// **'組別數量已達上限'**
  String get err_group_errTooMany;

  /// No description provided for @v_attendance_validation_dateFormat.
  ///
  /// In zh, this message translates to:
  /// **'日期格式不正確'**
  String get v_attendance_validation_dateFormat;

  /// No description provided for @v_attendance_validation_dateRange.
  ///
  /// In zh, this message translates to:
  /// **'結束日期不可早於開始日期'**
  String get v_attendance_validation_dateRange;

  /// No description provided for @v_attendance_validation_scheduleEmpty.
  ///
  /// In zh, this message translates to:
  /// **'這段期間沒有任何符合的點名時間'**
  String get v_attendance_validation_scheduleEmpty;

  /// No description provided for @v_attendance_validation_scheduleTooMany.
  ///
  /// In zh, this message translates to:
  /// **'排程的點名次數過多，請縮短期間'**
  String get v_attendance_validation_scheduleTooMany;

  /// No description provided for @v_attendance_validation_timeFormat.
  ///
  /// In zh, this message translates to:
  /// **'時間格式不正確（HH:mm）'**
  String get v_attendance_validation_timeFormat;

  /// No description provided for @v_attendance_validation_timezone.
  ///
  /// In zh, this message translates to:
  /// **'時區不正確'**
  String get v_attendance_validation_timezone;

  /// No description provided for @v_attendance_validation_weekdays.
  ///
  /// In zh, this message translates to:
  /// **'請至少選擇一個星期'**
  String get v_attendance_validation_weekdays;

  /// No description provided for @v_auth_validation_invalidLocale.
  ///
  /// In zh, this message translates to:
  /// **'不支援的語言'**
  String get v_auth_validation_invalidLocale;

  /// No description provided for @v_common_validation_duplicateIds.
  ///
  /// In zh, this message translates to:
  /// **'清單中有重複的項目'**
  String get v_common_validation_duplicateIds;

  /// No description provided for @v_courses_validation_copyActivityNotFound.
  ///
  /// In zh, this message translates to:
  /// **'有題目已不存在，請重新選擇'**
  String get v_courses_validation_copyActivityNotFound;

  /// No description provided for @v_courses_validation_copyDuplicateIds.
  ///
  /// In zh, this message translates to:
  /// **'重複選擇了相同的題目'**
  String get v_courses_validation_copyDuplicateIds;

  /// No description provided for @v_courses_validation_copyNothingSelected.
  ///
  /// In zh, this message translates to:
  /// **'請至少選擇一題'**
  String get v_courses_validation_copyNothingSelected;

  /// No description provided for @v_courses_validation_copyTooMany.
  ///
  /// In zh, this message translates to:
  /// **'一次複製的題目過多'**
  String get v_courses_validation_copyTooMany;

  /// No description provided for @v_group_validation_countRange.
  ///
  /// In zh, this message translates to:
  /// **'組數超出允許範圍'**
  String get v_group_validation_countRange;

  /// No description provided for @v_group_validation_countTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'組數不可多於學生人數'**
  String get v_group_validation_countTooLarge;

  /// No description provided for @v_group_validation_nameRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入組名'**
  String get v_group_validation_nameRequired;

  /// No description provided for @v_group_validation_nameTooLong.
  ///
  /// In zh, this message translates to:
  /// **'組名最多 30 個字'**
  String get v_group_validation_nameTooLong;

  /// No description provided for @v_group_validation_notStudent.
  ///
  /// In zh, this message translates to:
  /// **'僅能將學生分組'**
  String get v_group_validation_notStudent;

  /// No description provided for @v_group_validation_tooMany.
  ///
  /// In zh, this message translates to:
  /// **'組別數量超過上限'**
  String get v_group_validation_tooMany;

  /// No description provided for @v_group_validation_tooManyMembers.
  ///
  /// In zh, this message translates to:
  /// **'人數超過上限'**
  String get v_group_validation_tooManyMembers;

  /// No description provided for @v_roster_validation_groupNameTooLong.
  ///
  /// In zh, this message translates to:
  /// **'組名最多 30 個字'**
  String get v_roster_validation_groupNameTooLong;

  /// No description provided for @v_roster_validation_notMember.
  ///
  /// In zh, this message translates to:
  /// **'此使用者不是本課程的學生'**
  String get v_roster_validation_notMember;

  /// No description provided for @v_roster_validation_pasteEmpty.
  ///
  /// In zh, this message translates to:
  /// **'請貼上名單內容'**
  String get v_roster_validation_pasteEmpty;

  /// No description provided for @v_roster_validation_reorderMismatch.
  ///
  /// In zh, this message translates to:
  /// **'名單已變動，請重新整理後再排序'**
  String get v_roster_validation_reorderMismatch;

  /// No description provided for @v_schools_validation_nameRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入學校名稱'**
  String get v_schools_validation_nameRequired;

  /// No description provided for @v_schools_validation_nameTooLong.
  ///
  /// In zh, this message translates to:
  /// **'學校名稱最多 60 個字'**
  String get v_schools_validation_nameTooLong;

  /// No description provided for @v_schools_validation_unknown.
  ///
  /// In zh, this message translates to:
  /// **'找不到這間學校'**
  String get v_schools_validation_unknown;

  /// No description provided for @v_schools_validation_termDates.
  ///
  /// In zh, this message translates to:
  /// **'請輸入正確的起訖日，結束日不可早於開始日。'**
  String get v_schools_validation_termDates;

  /// No description provided for @v_schools_validation_termName.
  ///
  /// In zh, this message translates to:
  /// **'請輸入 40 字以內的學期名稱。'**
  String get v_schools_validation_termName;

  /// No description provided for @err_live_errKindMismatch.
  ///
  /// In zh, this message translates to:
  /// **'這個操作不適用於此題型'**
  String get err_live_errKindMismatch;

  /// No description provided for @err_live_errNotClosed.
  ///
  /// In zh, this message translates to:
  /// **'請先結束作答再重設'**
  String get err_live_errNotClosed;

  /// No description provided for @err_live_errNotSchedulable.
  ///
  /// In zh, this message translates to:
  /// **'題目目前的狀態無法排程或取消排程'**
  String get err_live_errNotSchedulable;

  /// No description provided for @err_public_errCodeInvalid.
  ///
  /// In zh, this message translates to:
  /// **'代碼無效或題目未開放公開作答'**
  String get err_public_errCodeInvalid;

  /// No description provided for @err_public_errGuestInvalid.
  ///
  /// In zh, this message translates to:
  /// **'訪客身分已失效，請重新輸入代碼'**
  String get err_public_errGuestInvalid;

  /// No description provided for @err_public_errNotAllowed.
  ///
  /// In zh, this message translates to:
  /// **'這個題目無法開放公開作答'**
  String get err_public_errNotAllowed;

  /// No description provided for @v_activities_validation_duplicateLabel.
  ///
  /// In zh, this message translates to:
  /// **'正確答案重複'**
  String get v_activities_validation_duplicateLabel;

  /// No description provided for @v_activities_validation_itemsRequired.
  ///
  /// In zh, this message translates to:
  /// **'題組至少要有一題'**
  String get v_activities_validation_itemsRequired;

  /// No description provided for @v_activities_validation_kind.
  ///
  /// In zh, this message translates to:
  /// **'題目類型不正確'**
  String get v_activities_validation_kind;

  /// No description provided for @v_activities_validation_quickLabel.
  ///
  /// In zh, this message translates to:
  /// **'快問快答的選項不正確'**
  String get v_activities_validation_quickLabel;

  /// No description provided for @v_activities_validation_tooManyItems.
  ///
  /// In zh, this message translates to:
  /// **'題組的題數超過上限'**
  String get v_activities_validation_tooManyItems;

  /// No description provided for @v_live_validation_answersRequired.
  ///
  /// In zh, this message translates to:
  /// **'請至少作答一題'**
  String get v_live_validation_answersRequired;

  /// No description provided for @v_live_validation_duplicateItem.
  ///
  /// In zh, this message translates to:
  /// **'同一題作答了兩次'**
  String get v_live_validation_duplicateItem;

  /// No description provided for @err_announce_errFileInvalid.
  ///
  /// In zh, this message translates to:
  /// **'附件無效或不屬於這門課，請重新上傳'**
  String get err_announce_errFileInvalid;

  /// No description provided for @err_draw_errAnonymous.
  ///
  /// In zh, this message translates to:
  /// **'匿名題目無法抽選已作答的學生'**
  String get err_draw_errAnonymous;

  /// No description provided for @err_draw_errEmptyPool.
  ///
  /// In zh, this message translates to:
  /// **'沒有可抽籤的學生'**
  String get err_draw_errEmptyPool;

  /// No description provided for @v_announce_validation_bodyTooLong.
  ///
  /// In zh, this message translates to:
  /// **'公告內容最多 10000 個字'**
  String get v_announce_validation_bodyTooLong;

  /// No description provided for @v_announce_validation_titleRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入公告標題'**
  String get v_announce_validation_titleRequired;

  /// No description provided for @v_announce_validation_titleTooLong.
  ///
  /// In zh, this message translates to:
  /// **'公告標題最多 100 個字'**
  String get v_announce_validation_titleTooLong;

  /// No description provided for @v_announce_validation_tooManyAttachments.
  ///
  /// In zh, this message translates to:
  /// **'附件最多 5 個'**
  String get v_announce_validation_tooManyAttachments;

  /// No description provided for @v_draw_validation_activityNotAllowed.
  ///
  /// In zh, this message translates to:
  /// **'只有「已作答者」範圍需要指定題目'**
  String get v_draw_validation_activityNotAllowed;

  /// No description provided for @v_draw_validation_activityRequired.
  ///
  /// In zh, this message translates to:
  /// **'請選擇抽籤範圍所屬的題目'**
  String get v_draw_validation_activityRequired;

  /// No description provided for @v_draw_validation_countRange.
  ///
  /// In zh, this message translates to:
  /// **'抽取人數需為 1 到 10 人'**
  String get v_draw_validation_countRange;

  /// No description provided for @v_draw_validation_scope.
  ///
  /// In zh, this message translates to:
  /// **'抽籤範圍不正確'**
  String get v_draw_validation_scope;

  /// No description provided for @v_push_validation_appVersionInvalid.
  ///
  /// In zh, this message translates to:
  /// **'App 版本格式不正確'**
  String get v_push_validation_appVersionInvalid;

  /// No description provided for @v_push_validation_platformInvalid.
  ///
  /// In zh, this message translates to:
  /// **'裝置平台不正確'**
  String get v_push_validation_platformInvalid;

  /// No description provided for @v_push_validation_tokenInvalid.
  ///
  /// In zh, this message translates to:
  /// **'推播憑證無效'**
  String get v_push_validation_tokenInvalid;

  /// No description provided for @profileTitle.
  ///
  /// In zh, this message translates to:
  /// **'個人資料'**
  String get profileTitle;

  /// No description provided for @fieldDefaultStudentNo.
  ///
  /// In zh, this message translates to:
  /// **'預設學號'**
  String get fieldDefaultStudentNo;

  /// No description provided for @defaultStudentNoHint.
  ///
  /// In zh, this message translates to:
  /// **'加入課程時預先帶入；可留空'**
  String get defaultStudentNoHint;

  /// No description provided for @profileSave.
  ///
  /// In zh, this message translates to:
  /// **'儲存個人資料'**
  String get profileSave;

  /// No description provided for @profileSaved.
  ///
  /// In zh, this message translates to:
  /// **'已儲存個人資料'**
  String get profileSaved;

  /// No description provided for @notifyTitle.
  ///
  /// In zh, this message translates to:
  /// **'推播通知'**
  String get notifyTitle;

  /// No description provided for @notifyAnnouncement.
  ///
  /// In zh, this message translates to:
  /// **'課程公告'**
  String get notifyAnnouncement;

  /// No description provided for @notifyActivityOpen.
  ///
  /// In zh, this message translates to:
  /// **'題目開放作答'**
  String get notifyActivityOpen;

  /// No description provided for @tasManage.
  ///
  /// In zh, this message translates to:
  /// **'管理教師與助教'**
  String get tasManage;

  /// No description provided for @staffTitle.
  ///
  /// In zh, this message translates to:
  /// **'教師與助教'**
  String get staffTitle;

  /// No description provided for @staffIntro.
  ///
  /// In zh, this message translates to:
  /// **'教師可以管理課程的所有內容；只有主授教師能刪除課程或移除其他教師。助教可以協助點名、出題與管理名單。'**
  String get staffIntro;

  /// No description provided for @staffAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增教師或助教'**
  String get staffAdd;

  /// No description provided for @staffRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除'**
  String get staffRemove;

  /// No description provided for @staffLevelPrimary.
  ///
  /// In zh, this message translates to:
  /// **'主授教師'**
  String get staffLevelPrimary;

  /// No description provided for @staffLevelTeacher.
  ///
  /// In zh, this message translates to:
  /// **'教師'**
  String get staffLevelTeacher;

  /// No description provided for @staffLevelTa.
  ///
  /// In zh, this message translates to:
  /// **'助教'**
  String get staffLevelTa;

  /// No description provided for @staffTeacherHint.
  ///
  /// In zh, this message translates to:
  /// **'輸入既有教師帳號的 Email。已是本課程助教的人會升為教師。'**
  String get staffTeacherHint;

  /// No description provided for @staffTaHint.
  ///
  /// In zh, this message translates to:
  /// **'沒有帳號的 Email 會建立助教邀請，對方以相同 Email 的 Google 或 Apple 帳號登入後即可加入。'**
  String get staffTaHint;

  /// No description provided for @teacherAdded.
  ///
  /// In zh, this message translates to:
  /// **'已加入教師'**
  String get teacherAdded;

  /// No description provided for @teacherAlreadyMember.
  ///
  /// In zh, this message translates to:
  /// **'此使用者已是本課程的教師'**
  String get teacherAlreadyMember;

  /// No description provided for @teacherRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除教師'**
  String get teacherRemove;

  /// No description provided for @teacherRemoveConfirm.
  ///
  /// In zh, this message translates to:
  /// **'移除後，該教師將無法管理本課程。確定要移除教師「{name}」嗎？'**
  String teacherRemoveConfirm(String name);

  /// No description provided for @teacherRemoved.
  ///
  /// In zh, this message translates to:
  /// **'已移除教師'**
  String get teacherRemoved;

  /// No description provided for @teacherLeave.
  ///
  /// In zh, this message translates to:
  /// **'離開課程'**
  String get teacherLeave;

  /// No description provided for @teacherLeaveConfirm.
  ///
  /// In zh, this message translates to:
  /// **'離開後，你將無法管理本課程。如需恢復，須由主授教師重新加入。確定要離開嗎？'**
  String get teacherLeaveConfirm;

  /// No description provided for @err_teachers_errNoAccount.
  ///
  /// In zh, this message translates to:
  /// **'找不到這個 Email 的帳號，請對方先登入並改為教師帳號'**
  String get err_teachers_errNoAccount;

  /// No description provided for @err_teachers_errNotTeacher.
  ///
  /// In zh, this message translates to:
  /// **'這個帳號不是教師帳號'**
  String get err_teachers_errNotTeacher;

  /// No description provided for @err_teachers_errPrimary.
  ///
  /// In zh, this message translates to:
  /// **'主授教師無法被移除'**
  String get err_teachers_errPrimary;

  /// No description provided for @err_courses_errPrimaryOnly.
  ///
  /// In zh, this message translates to:
  /// **'僅主授教師可執行此操作'**
  String get err_courses_errPrimaryOnly;

  /// No description provided for @taInvited.
  ///
  /// In zh, this message translates to:
  /// **'已加入助教'**
  String get taInvited;

  /// No description provided for @taInvitedNewAccount.
  ///
  /// In zh, this message translates to:
  /// **'已建立助教邀請，系統不會寄信，請自行通知。對方以相同 Email 的 Google 或 Apple 帳號登入後即可加入，邀請 90 天內有效，可在名單續期。'**
  String get taInvitedNewAccount;

  /// No description provided for @taAlreadyMember.
  ///
  /// In zh, this message translates to:
  /// **'此使用者已是本課程的助教'**
  String get taAlreadyMember;

  /// No description provided for @taRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除助教'**
  String get taRemove;

  /// No description provided for @taRemoveConfirm.
  ///
  /// In zh, this message translates to:
  /// **'移除後，該助教將無法管理本課程。確定要移除助教「{name}」嗎？'**
  String taRemoveConfirm(String name);

  /// No description provided for @taRemoved.
  ///
  /// In zh, this message translates to:
  /// **'已移除助教'**
  String get taRemoved;

  /// No description provided for @attSchedules.
  ///
  /// In zh, this message translates to:
  /// **'排程點名'**
  String get attSchedules;

  /// No description provided for @attSchedulesEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無排程點名'**
  String get attSchedulesEmpty;

  /// No description provided for @attSchedulesHint.
  ///
  /// In zh, this message translates to:
  /// **'依每週固定時間建立點名單。'**
  String get attSchedulesHint;

  /// No description provided for @attScheduleUpcoming.
  ///
  /// In zh, this message translates to:
  /// **'尚未開放的點名單'**
  String get attScheduleUpcoming;

  /// No description provided for @attUpcomingMore.
  ///
  /// In zh, this message translates to:
  /// **'顯示更多'**
  String get attUpcomingMore;

  /// No description provided for @attScheduleAutoOpen.
  ///
  /// In zh, this message translates to:
  /// **'依排程自動開放'**
  String get attScheduleAutoOpen;

  /// No description provided for @attScheduleNew.
  ///
  /// In zh, this message translates to:
  /// **'新增排程'**
  String get attScheduleNew;

  /// No description provided for @attScheduleCreate.
  ///
  /// In zh, this message translates to:
  /// **'建立排程'**
  String get attScheduleCreate;

  /// No description provided for @attScheduleStartDate.
  ///
  /// In zh, this message translates to:
  /// **'開始日期'**
  String get attScheduleStartDate;

  /// No description provided for @attScheduleEndDate.
  ///
  /// In zh, this message translates to:
  /// **'結束日期'**
  String get attScheduleEndDate;

  /// No description provided for @attScheduleWeekdays.
  ///
  /// In zh, this message translates to:
  /// **'每週'**
  String get attScheduleWeekdays;

  /// No description provided for @attScheduleTime.
  ///
  /// In zh, this message translates to:
  /// **'開放時間'**
  String get attScheduleTime;

  /// No description provided for @attScheduleTimezoneNote.
  ///
  /// In zh, this message translates to:
  /// **'日期與時間以課程所在地（{city}）為準；已過去的時間不會建立點名單。'**
  String attScheduleTimezoneNote(Object city);

  /// No description provided for @attScheduleGpsHint.
  ///
  /// In zh, this message translates to:
  /// **'將以你目前的位置作為每次點名的中心點，請於上課地點建立。'**
  String get attScheduleGpsHint;

  /// No description provided for @attSchedulePreview.
  ///
  /// In zh, this message translates to:
  /// **'將建立 {n} 張點名單'**
  String attSchedulePreview(int n);

  /// No description provided for @attScheduleTooMany.
  ///
  /// In zh, this message translates to:
  /// **'一次最多 {max} 張，請縮短日期範圍或減少星期'**
  String attScheduleTooMany(int max);

  /// No description provided for @attScheduleNoDays.
  ///
  /// In zh, this message translates to:
  /// **'日期範圍內無符合所選星期的日期。請調整日期範圍或星期。'**
  String get attScheduleNoDays;

  /// No description provided for @attScheduleRangeTooLong.
  ///
  /// In zh, this message translates to:
  /// **'請將日期範圍縮短至 {days} 天以內'**
  String attScheduleRangeTooLong(int days);

  /// No description provided for @attScheduleCreated.
  ///
  /// In zh, this message translates to:
  /// **'已建立 {n} 張排程點名單'**
  String attScheduleCreated(int n);

  /// No description provided for @attScheduleWindow.
  ///
  /// In zh, this message translates to:
  /// **'準時 {onTime} 分鐘、遲到 {late} 分鐘'**
  String attScheduleWindow(int onTime, int late);

  /// No description provided for @attScheduleCounts.
  ///
  /// In zh, this message translates to:
  /// **'待開放 {scheduled} · 已開放 {started} · 已取消 {cancelled}'**
  String attScheduleCounts(int scheduled, int started, int cancelled);

  /// No description provided for @attScheduleNext.
  ///
  /// In zh, this message translates to:
  /// **'下次開放 {time}'**
  String attScheduleNext(String time);

  /// No description provided for @attScheduleDelete.
  ///
  /// In zh, this message translates to:
  /// **'刪除排程'**
  String get attScheduleDelete;

  /// No description provided for @attScheduleDeleteConfirm.
  ///
  /// In zh, this message translates to:
  /// **'尚未開放的點名單將一併取消；已開放或已結束者不受影響。確定要刪除此排程嗎？'**
  String get attScheduleDeleteConfirm;

  /// No description provided for @attScheduleDeleted.
  ///
  /// In zh, this message translates to:
  /// **'已刪除排程，取消 {n} 張未開放的點名單'**
  String attScheduleDeleted(int n);

  /// No description provided for @attScheduledFor.
  ///
  /// In zh, this message translates to:
  /// **'預定 {time} 開放'**
  String attScheduledFor(String time);

  /// No description provided for @attWeekday0.
  ///
  /// In zh, this message translates to:
  /// **'日'**
  String get attWeekday0;

  /// No description provided for @attWeekday1.
  ///
  /// In zh, this message translates to:
  /// **'一'**
  String get attWeekday1;

  /// No description provided for @attWeekday2.
  ///
  /// In zh, this message translates to:
  /// **'二'**
  String get attWeekday2;

  /// No description provided for @attWeekday3.
  ///
  /// In zh, this message translates to:
  /// **'三'**
  String get attWeekday3;

  /// No description provided for @attWeekday4.
  ///
  /// In zh, this message translates to:
  /// **'四'**
  String get attWeekday4;

  /// No description provided for @attWeekday5.
  ///
  /// In zh, this message translates to:
  /// **'五'**
  String get attWeekday5;

  /// No description provided for @attWeekday6.
  ///
  /// In zh, this message translates to:
  /// **'六'**
  String get attWeekday6;

  /// No description provided for @gpsMap.
  ///
  /// In zh, this message translates to:
  /// **'GPS 地圖核對'**
  String get gpsMap;

  /// No description provided for @gpsMapSummary.
  ///
  /// In zh, this message translates to:
  /// **'半徑 {radius} 公尺 · {n} 筆定位'**
  String gpsMapSummary(int radius, int n);

  /// No description provided for @gpsMapHint.
  ///
  /// In zh, this message translates to:
  /// **'地圖上方為北方，圓心為開放點名時教師的位置。點選圓點或下方清單以查看學生。'**
  String get gpsMapHint;

  /// No description provided for @gpsMapNoPins.
  ///
  /// In zh, this message translates to:
  /// **'尚無附定位的出缺席紀錄'**
  String get gpsMapNoPins;

  /// No description provided for @gpsMapPurged.
  ///
  /// In zh, this message translates to:
  /// **'定位資料已超過保留期限，已清除'**
  String get gpsMapPurged;

  /// No description provided for @gpsMapNoCenter.
  ///
  /// In zh, this message translates to:
  /// **'這張點名單沒有中心點，無法顯示地圖'**
  String get gpsMapNoCenter;

  /// No description provided for @gpsMapInside.
  ///
  /// In zh, this message translates to:
  /// **'範圍內'**
  String get gpsMapInside;

  /// No description provided for @gpsMapDistance.
  ///
  /// In zh, this message translates to:
  /// **'距中心 {n} 公尺'**
  String gpsMapDistance(int n);

  /// No description provided for @gpsMapAccuracy.
  ///
  /// In zh, this message translates to:
  /// **'精度 ±{n} 公尺'**
  String gpsMapAccuracy(int n);

  /// No description provided for @gpsMapMarkAbsent.
  ///
  /// In zh, this message translates to:
  /// **'改為未到'**
  String get gpsMapMarkAbsent;

  /// No description provided for @myAttendance.
  ///
  /// In zh, this message translates to:
  /// **'我的出缺席'**
  String get myAttendance;

  /// No description provided for @myAttendanceEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無已結束的點名'**
  String get myAttendanceEmpty;

  /// No description provided for @myAttendanceRate.
  ///
  /// In zh, this message translates to:
  /// **'出席率 {rate}'**
  String myAttendanceRate(String rate);

  /// No description provided for @myNotOnRoster.
  ///
  /// In zh, this message translates to:
  /// **'當時不在名單上'**
  String get myNotOnRoster;

  /// No description provided for @myHistoryDisabled.
  ///
  /// In zh, this message translates to:
  /// **'教師已關閉這門課的個人紀錄查詢'**
  String get myHistoryDisabled;

  /// No description provided for @myStats.
  ///
  /// In zh, this message translates to:
  /// **'我的統計'**
  String get myStats;

  /// No description provided for @myStatsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無已結束的點名或題目'**
  String get myStatsEmpty;

  /// No description provided for @myStatsAnsweredOf.
  ///
  /// In zh, this message translates to:
  /// **'已作答 {answered} / {total} 題'**
  String myStatsAnsweredOf(int answered, int total);

  /// No description provided for @myStatsCorrectOf.
  ///
  /// In zh, this message translates to:
  /// **'答對 {n} 題（有正確答案的題目）'**
  String myStatsCorrectOf(int n);

  /// No description provided for @myStatsAttendedOf.
  ///
  /// In zh, this message translates to:
  /// **'{n} 次點名中出席 {attended} 次'**
  String myStatsAttendedOf(int n, int attended);

  /// No description provided for @myStatsByFolder.
  ///
  /// In zh, this message translates to:
  /// **'各章節'**
  String get myStatsByFolder;

  /// No description provided for @courseStudentAccess.
  ///
  /// In zh, this message translates to:
  /// **'學生權限'**
  String get courseStudentAccess;

  /// No description provided for @courseVisibleToStudents.
  ///
  /// In zh, this message translates to:
  /// **'課程對學生顯示'**
  String get courseVisibleToStudents;

  /// No description provided for @courseVisibleToStudentsHint.
  ///
  /// In zh, this message translates to:
  /// **'關閉後，學生的課程列表將不顯示本課程，也無法進入'**
  String get courseVisibleToStudentsHint;

  /// No description provided for @courseHistoryEnabled.
  ///
  /// In zh, this message translates to:
  /// **'學生可查看歷史紀錄'**
  String get courseHistoryEnabled;

  /// No description provided for @courseHistoryEnabledHint.
  ///
  /// In zh, this message translates to:
  /// **'讓學生回顧自己過去的作答與出缺席'**
  String get courseHistoryEnabledHint;

  /// No description provided for @courseDelete.
  ///
  /// In zh, this message translates to:
  /// **'刪除課程'**
  String get courseDelete;

  /// No description provided for @courseDeleteHint.
  ///
  /// In zh, this message translates to:
  /// **'刪除後，學生與助教將無法進入課程，進行中的點名與題目也會結束。'**
  String get courseDeleteHint;

  /// No description provided for @courseDeleteOwnerOnly.
  ///
  /// In zh, this message translates to:
  /// **'僅主授教師可刪除課程'**
  String get courseDeleteOwnerOnly;

  /// No description provided for @courseDeleteConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'確定要刪除「{title}」嗎？'**
  String courseDeleteConfirmTitle(String title);

  /// No description provided for @courseDeleteTypeName.
  ///
  /// In zh, this message translates to:
  /// **'請輸入課程名稱以確認'**
  String get courseDeleteTypeName;

  /// No description provided for @courseDeleted.
  ///
  /// In zh, this message translates to:
  /// **'已刪除課程'**
  String get courseDeleted;

  /// No description provided for @copyActivities.
  ///
  /// In zh, this message translates to:
  /// **'從其他課程複製題目'**
  String get copyActivities;

  /// No description provided for @copyActivitiesHint.
  ///
  /// In zh, this message translates to:
  /// **'複製的題目會成為草稿，作答紀錄不會一起複製'**
  String get copyActivitiesHint;

  /// No description provided for @copySourceCourse.
  ///
  /// In zh, this message translates to:
  /// **'來源課程'**
  String get copySourceCourse;

  /// No description provided for @copyNoActivities.
  ///
  /// In zh, this message translates to:
  /// **'這門課沒有題目'**
  String get copyNoActivities;

  /// No description provided for @copyTargetFolder.
  ///
  /// In zh, this message translates to:
  /// **'放入章節'**
  String get copyTargetFolder;

  /// No description provided for @copyNoFolder.
  ///
  /// In zh, this message translates to:
  /// **'不分章節'**
  String get copyNoFolder;

  /// No description provided for @copySelected.
  ///
  /// In zh, this message translates to:
  /// **'已選 {n} 題（最多 {max} 題）'**
  String copySelected(int n, int max);

  /// No description provided for @copyAction.
  ///
  /// In zh, this message translates to:
  /// **'複製 {n} 題'**
  String copyAction(int n);

  /// No description provided for @copyDone.
  ///
  /// In zh, this message translates to:
  /// **'已複製 {n} 題'**
  String copyDone(int n);

  /// No description provided for @rosterReorder.
  ///
  /// In zh, this message translates to:
  /// **'調整座號'**
  String get rosterReorder;

  /// No description provided for @rosterReorderDone.
  ///
  /// In zh, this message translates to:
  /// **'完成'**
  String get rosterReorderDone;

  /// No description provided for @rosterReorderHint.
  ///
  /// In zh, this message translates to:
  /// **'拖曳或使用箭頭調整順序，座號會自動重新編排'**
  String get rosterReorderHint;

  /// No description provided for @seatMoveUp.
  ///
  /// In zh, this message translates to:
  /// **'上移'**
  String get seatMoveUp;

  /// No description provided for @seatMoveDown.
  ///
  /// In zh, this message translates to:
  /// **'下移'**
  String get seatMoveDown;

  /// No description provided for @rosterGroups.
  ///
  /// In zh, this message translates to:
  /// **'分組'**
  String get rosterGroups;

  /// No description provided for @importModeFile.
  ///
  /// In zh, this message translates to:
  /// **'檔案'**
  String get importModeFile;

  /// No description provided for @importModePaste.
  ///
  /// In zh, this message translates to:
  /// **'貼上名單'**
  String get importModePaste;

  /// No description provided for @importPasteIntro.
  ///
  /// In zh, this message translates to:
  /// **'從試算表複製「學號或 Email、姓名、組別（選填）」欄位後貼上，每列一位學生。'**
  String get importPasteIntro;

  /// No description provided for @importPasteLabel.
  ///
  /// In zh, this message translates to:
  /// **'名單內容'**
  String get importPasteLabel;

  /// No description provided for @importPastePreview.
  ///
  /// In zh, this message translates to:
  /// **'預覽'**
  String get importPastePreview;

  /// No description provided for @importGroupNote.
  ///
  /// In zh, this message translates to:
  /// **'可新增 group（或組別）欄，匯入時一併分組。'**
  String get importGroupNote;

  /// No description provided for @importGroupsTitle.
  ///
  /// In zh, this message translates to:
  /// **'組別'**
  String get importGroupsTitle;

  /// No description provided for @importGroupChip.
  ///
  /// In zh, this message translates to:
  /// **'{name}（{n} 人）'**
  String importGroupChip(String name, int n);

  /// No description provided for @importGroupNew.
  ///
  /// In zh, this message translates to:
  /// **'新組別'**
  String get importGroupNew;

  /// No description provided for @importGrouped.
  ///
  /// In zh, this message translates to:
  /// **'已將 {n} 位學生分組'**
  String importGrouped(int n);

  /// No description provided for @groupsTitle.
  ///
  /// In zh, this message translates to:
  /// **'分組'**
  String get groupsTitle;

  /// No description provided for @groupsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無分組'**
  String get groupsEmpty;

  /// No description provided for @groupAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增組別'**
  String get groupAdd;

  /// No description provided for @groupName.
  ///
  /// In zh, this message translates to:
  /// **'組別名稱'**
  String get groupName;

  /// No description provided for @groupNameHint.
  ///
  /// In zh, this message translates to:
  /// **'留空將自動命名'**
  String get groupNameHint;

  /// No description provided for @groupDelete.
  ///
  /// In zh, this message translates to:
  /// **'刪除組別'**
  String get groupDelete;

  /// No description provided for @groupDeleteConfirm.
  ///
  /// In zh, this message translates to:
  /// **'刪除後，組員將改為未分組。確定要刪除「{name}」嗎？'**
  String groupDeleteConfirm(String name);

  /// No description provided for @groupEditMembers.
  ///
  /// In zh, this message translates to:
  /// **'編輯組員'**
  String get groupEditMembers;

  /// No description provided for @groupMemberCount.
  ///
  /// In zh, this message translates to:
  /// **'{n} 人'**
  String groupMemberCount(int n);

  /// No description provided for @groupUngrouped.
  ///
  /// In zh, this message translates to:
  /// **'未分組'**
  String get groupUngrouped;

  /// No description provided for @groupInOther.
  ///
  /// In zh, this message translates to:
  /// **'目前在「{name}」'**
  String groupInOther(String name);

  /// No description provided for @groupNoMembers.
  ///
  /// In zh, this message translates to:
  /// **'尚無組員'**
  String get groupNoMembers;

  /// No description provided for @groupAuto.
  ///
  /// In zh, this message translates to:
  /// **'自動分組'**
  String get groupAuto;

  /// No description provided for @groupAutoCount.
  ///
  /// In zh, this message translates to:
  /// **'組數'**
  String get groupAutoCount;

  /// No description provided for @groupAutoHint.
  ///
  /// In zh, this message translates to:
  /// **'隨機平均分配 {n} 位學生，會取代現有的所有分組。'**
  String groupAutoHint(int n);

  /// No description provided for @groupAutoCountInvalid.
  ///
  /// In zh, this message translates to:
  /// **'請輸入 1～{max}'**
  String groupAutoCountInvalid(int max);

  /// No description provided for @groupAutoAction.
  ///
  /// In zh, this message translates to:
  /// **'開始分組'**
  String get groupAutoAction;

  /// No description provided for @groupDisband.
  ///
  /// In zh, this message translates to:
  /// **'解散全部'**
  String get groupDisband;

  /// No description provided for @groupDisbandConfirm.
  ///
  /// In zh, this message translates to:
  /// **'解散後，學生將改為未分組。確定要解散所有組別嗎？'**
  String get groupDisbandConfirm;

  /// No description provided for @myGroup.
  ///
  /// In zh, this message translates to:
  /// **'我的組別'**
  String get myGroup;

  /// No description provided for @myGroupNone.
  ///
  /// In zh, this message translates to:
  /// **'尚未加入任何組別'**
  String get myGroupNone;

  /// No description provided for @courseNoMeetings.
  ///
  /// In zh, this message translates to:
  /// **'尚未設定上課時間'**
  String get courseNoMeetings;

  /// No description provided for @courseHiddenFromStudents.
  ///
  /// In zh, this message translates to:
  /// **'對學生隱藏'**
  String get courseHiddenFromStudents;

  /// No description provided for @tabAnnouncements.
  ///
  /// In zh, this message translates to:
  /// **'公告'**
  String get tabAnnouncements;

  /// No description provided for @annTitle.
  ///
  /// In zh, this message translates to:
  /// **'公告'**
  String get annTitle;

  /// No description provided for @annNew.
  ///
  /// In zh, this message translates to:
  /// **'新增公告'**
  String get annNew;

  /// No description provided for @annEdit.
  ///
  /// In zh, this message translates to:
  /// **'編輯公告'**
  String get annEdit;

  /// No description provided for @annDelete.
  ///
  /// In zh, this message translates to:
  /// **'刪除公告'**
  String get annDelete;

  /// No description provided for @annDeleteConfirm.
  ///
  /// In zh, this message translates to:
  /// **'刪除後，學生將無法查看此公告，附件亦將一併移除。確定要刪除此公告嗎？'**
  String get annDeleteConfirm;

  /// No description provided for @annDeleted.
  ///
  /// In zh, this message translates to:
  /// **'已刪除公告'**
  String get annDeleted;

  /// No description provided for @annEditedAt.
  ///
  /// In zh, this message translates to:
  /// **'已編輯 {time}'**
  String annEditedAt(Object time);

  /// No description provided for @annAttachments.
  ///
  /// In zh, this message translates to:
  /// **'附件'**
  String get annAttachments;

  /// No description provided for @annAttachmentCount.
  ///
  /// In zh, this message translates to:
  /// **'{n} 個附件'**
  String annAttachmentCount(int n);

  /// No description provided for @annUnread.
  ///
  /// In zh, this message translates to:
  /// **'未讀'**
  String get annUnread;

  /// No description provided for @annMarkAllRead.
  ///
  /// In zh, this message translates to:
  /// **'全部標為已讀（{n}）'**
  String annMarkAllRead(Object n);

  /// No description provided for @annEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無公告'**
  String get annEmpty;

  /// No description provided for @liveNewAnnouncements.
  ///
  /// In zh, this message translates to:
  /// **'{count, plural, other{有 {count} 則新公告，點此顯示}}'**
  String liveNewAnnouncements(int count);

  /// No description provided for @liveNewTopics.
  ///
  /// In zh, this message translates to:
  /// **'{count, plural, other{有 {count} 個新討論，點此顯示}}'**
  String liveNewTopics(int count);

  /// No description provided for @liveNewReply.
  ///
  /// In zh, this message translates to:
  /// **'有新的留言'**
  String get liveNewReply;

  /// No description provided for @liveNewMessage.
  ///
  /// In zh, this message translates to:
  /// **'有新的私訊'**
  String get liveNewMessage;

  /// No description provided for @liveNewAssignments.
  ///
  /// In zh, this message translates to:
  /// **'{count, plural, other{有 {count} 份新作業，點此顯示}}'**
  String liveNewAssignments(int count);

  /// No description provided for @rosterLiveStale.
  ///
  /// In zh, this message translates to:
  /// **'名單有更新，點此重新載入'**
  String get rosterLiveStale;

  /// No description provided for @rosterLiveAdded.
  ///
  /// In zh, this message translates to:
  /// **'{count, plural, other{{count} 位新成員}}'**
  String rosterLiveAdded(int count);

  /// No description provided for @rosterLiveRemoved.
  ///
  /// In zh, this message translates to:
  /// **'{count, plural, other{{count} 位成員已離開}}'**
  String rosterLiveRemoved(int count);

  /// No description provided for @hwFilesStale.
  ///
  /// In zh, this message translates to:
  /// **'已重新繳交，重新載入以取得檔案'**
  String get hwFilesStale;

  /// No description provided for @hwEditedElsewhere.
  ///
  /// In zh, this message translates to:
  /// **'編輯期間，此作業已由其他人修改。儲存時將先提示衝突，再次儲存才會覆蓋對方的修改。'**
  String get hwEditedElsewhere;

  /// No description provided for @hwSaveOverwrites.
  ///
  /// In zh, this message translates to:
  /// **'尚未儲存。再次儲存將覆蓋對方的修改。'**
  String get hwSaveOverwrites;

  /// No description provided for @annPickOne.
  ///
  /// In zh, this message translates to:
  /// **'請選擇一則公告以查看內容'**
  String get annPickOne;

  /// No description provided for @hwPickOne.
  ///
  /// In zh, this message translates to:
  /// **'請選擇一份作業以查看內容'**
  String get hwPickOne;

  /// No description provided for @attPickOne.
  ///
  /// In zh, this message translates to:
  /// **'請選擇一場點名以查看紀錄'**
  String get attPickOne;

  /// No description provided for @annFieldTitle.
  ///
  /// In zh, this message translates to:
  /// **'標題'**
  String get annFieldTitle;

  /// No description provided for @annFieldBody.
  ///
  /// In zh, this message translates to:
  /// **'內容'**
  String get annFieldBody;

  /// No description provided for @annAddAttachment.
  ///
  /// In zh, this message translates to:
  /// **'加入附件'**
  String get annAddAttachment;

  /// No description provided for @annAttachmentsHint.
  ///
  /// In zh, this message translates to:
  /// **'最多 {n} 個，PDF 或圖片'**
  String annAttachmentsHint(Object n);

  /// No description provided for @annPost.
  ///
  /// In zh, this message translates to:
  /// **'發布'**
  String get annPost;

  /// No description provided for @annPosted.
  ///
  /// In zh, this message translates to:
  /// **'已發布公告'**
  String get annPosted;

  /// No description provided for @annSaved.
  ///
  /// In zh, this message translates to:
  /// **'已儲存公告'**
  String get annSaved;

  /// No description provided for @annConflictTitle.
  ///
  /// In zh, this message translates to:
  /// **'公告已被修改'**
  String get annConflictTitle;

  /// No description provided for @annConflictMessage.
  ///
  /// In zh, this message translates to:
  /// **'此公告已在其他地方修改。重新載入將捨棄你的修改；覆蓋則以你的版本取代最新內容。'**
  String get annConflictMessage;

  /// No description provided for @annConflictOverwrite.
  ///
  /// In zh, this message translates to:
  /// **'以目前版本覆蓋'**
  String get annConflictOverwrite;

  /// No description provided for @pushOpen.
  ///
  /// In zh, this message translates to:
  /// **'查看'**
  String get pushOpen;

  /// No description provided for @actTypeImage.
  ///
  /// In zh, this message translates to:
  /// **'圖片題'**
  String get actTypeImage;

  /// No description provided for @actKindQuestion.
  ///
  /// In zh, this message translates to:
  /// **'單題'**
  String get actKindQuestion;

  /// No description provided for @actKindSet.
  ///
  /// In zh, this message translates to:
  /// **'題組'**
  String get actKindSet;

  /// No description provided for @actSetCount.
  ///
  /// In zh, this message translates to:
  /// **'題組 · {n} 題'**
  String actSetCount(int n);

  /// No description provided for @actItemNo.
  ///
  /// In zh, this message translates to:
  /// **'第 {n} 題'**
  String actItemNo(int n);

  /// No description provided for @actAddItem.
  ///
  /// In zh, this message translates to:
  /// **'新增小題'**
  String get actAddItem;

  /// No description provided for @actRemoveItem.
  ///
  /// In zh, this message translates to:
  /// **'刪除小題'**
  String get actRemoveItem;

  /// No description provided for @sectionStart.
  ///
  /// In zh, this message translates to:
  /// **'自此題開始新的部分'**
  String get sectionStart;

  /// No description provided for @sectionTitleLabel.
  ///
  /// In zh, this message translates to:
  /// **'部分標題'**
  String get sectionTitleLabel;

  /// No description provided for @sectionTitleHint.
  ///
  /// In zh, this message translates to:
  /// **'例如「第一部分　基礎網路」。以下的題目皆屬於此部分，直到下一個標題。'**
  String get sectionTitleHint;

  /// No description provided for @sectionRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除這個部分標題'**
  String get sectionRemove;

  /// No description provided for @sectionTitleRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入部分標題，不需要時請移除'**
  String get sectionTitleRequired;

  /// No description provided for @sectionTitleSame.
  ///
  /// In zh, this message translates to:
  /// **'標題與前一部分相同，兩個部分將會合併。請使用不同的標題。'**
  String get sectionTitleSame;

  /// No description provided for @sectionContinued.
  ///
  /// In zh, this message translates to:
  /// **'{title}（續）'**
  String sectionContinued(String title);

  /// No description provided for @actQuickShort.
  ///
  /// In zh, this message translates to:
  /// **'快問快答'**
  String get actQuickShort;

  /// No description provided for @actGroupShort.
  ///
  /// In zh, this message translates to:
  /// **'分組'**
  String get actGroupShort;

  /// No description provided for @actGroupMode.
  ///
  /// In zh, this message translates to:
  /// **'分組作答'**
  String get actGroupMode;

  /// No description provided for @actGroupModeHint.
  ///
  /// In zh, this message translates to:
  /// **'每組一份答案，以開始作答當下的分組為準；組員皆可查看組內答案'**
  String get actGroupModeHint;

  /// No description provided for @actRequireImage.
  ///
  /// In zh, this message translates to:
  /// **'需上傳圖片'**
  String get actRequireImage;

  /// No description provided for @actRequireImageHint.
  ///
  /// In zh, this message translates to:
  /// **'學生以照片或圖片作答，可附文字說明'**
  String get actRequireImageHint;

  /// No description provided for @actImageAnswerHint.
  ///
  /// In zh, this message translates to:
  /// **'學生上傳一張圖片作答，可附文字說明'**
  String get actImageAnswerHint;

  /// No description provided for @actAddImage.
  ///
  /// In zh, this message translates to:
  /// **'加入圖片'**
  String get actAddImage;

  /// No description provided for @actPromptImage.
  ///
  /// In zh, this message translates to:
  /// **'題目圖片'**
  String get actPromptImage;

  /// No description provided for @actOptionImage.
  ///
  /// In zh, this message translates to:
  /// **'選項圖片'**
  String get actOptionImage;

  /// No description provided for @actRemoveImage.
  ///
  /// In zh, this message translates to:
  /// **'移除圖片'**
  String get actRemoveImage;

  /// No description provided for @liveQuickTitle.
  ///
  /// In zh, this message translates to:
  /// **'快問快答'**
  String get liveQuickTitle;

  /// No description provided for @liveQuickHint.
  ///
  /// In zh, this message translates to:
  /// **'選擇題型後立即開始作答，題目請口頭說明'**
  String get liveQuickHint;

  /// No description provided for @liveQuickChoice.
  ///
  /// In zh, this message translates to:
  /// **'{type}（A–D）'**
  String liveQuickChoice(String type);

  /// No description provided for @liveAnsweredGroups.
  ///
  /// In zh, this message translates to:
  /// **'已作答 {n} 組'**
  String liveAnsweredGroups(int n);

  /// No description provided for @liveAnsweredGroupsOf.
  ///
  /// In zh, this message translates to:
  /// **'已作答 {n} / {total} 組'**
  String liveAnsweredGroupsOf(int n, int total);

  /// No description provided for @liveNoGroupName.
  ///
  /// In zh, this message translates to:
  /// **'未分組'**
  String get liveNoGroupName;

  /// No description provided for @liveImageRequired.
  ///
  /// In zh, this message translates to:
  /// **'圖片作答'**
  String get liveImageRequired;

  /// No description provided for @liveUploadImage.
  ///
  /// In zh, this message translates to:
  /// **'上傳圖片作答'**
  String get liveUploadImage;

  /// No description provided for @liveImageNote.
  ///
  /// In zh, this message translates to:
  /// **'文字說明（選填）'**
  String get liveImageNote;

  /// No description provided for @liveSubmitSet.
  ///
  /// In zh, this message translates to:
  /// **'送出全部答案'**
  String get liveSubmitSet;

  /// No description provided for @liveMyGroup.
  ///
  /// In zh, this message translates to:
  /// **'你的組別：{name}'**
  String liveMyGroup(String name);

  /// No description provided for @liveGroupHint.
  ///
  /// In zh, this message translates to:
  /// **'組內任一人送出即代表全組作答'**
  String get liveGroupHint;

  /// No description provided for @liveAnsweredByGroup.
  ///
  /// In zh, this message translates to:
  /// **'已有組員代表全組送出答案'**
  String get liveAnsweredByGroup;

  /// No description provided for @liveReview.
  ///
  /// In zh, this message translates to:
  /// **'檢討'**
  String get liveReview;

  /// No description provided for @liveExport.
  ///
  /// In zh, this message translates to:
  /// **'匯出結果'**
  String get liveExport;

  /// No description provided for @liveExportDownload.
  ///
  /// In zh, this message translates to:
  /// **'下載'**
  String get liveExportDownload;

  /// No description provided for @liveReset.
  ///
  /// In zh, this message translates to:
  /// **'清除紀錄'**
  String get liveReset;

  /// No description provided for @liveResetConfirm.
  ///
  /// In zh, this message translates to:
  /// **'清除後，此題可再次啟用作答；先前紀錄仍可於檢討頁面查看。確定要清除紀錄嗎？'**
  String get liveResetConfirm;

  /// No description provided for @liveResetDone.
  ///
  /// In zh, this message translates to:
  /// **'已清除紀錄，此題可再次啟用'**
  String get liveResetDone;

  /// No description provided for @liveRunNo.
  ///
  /// In zh, this message translates to:
  /// **'第 {n} 輪'**
  String liveRunNo(int n);

  /// No description provided for @liveCloseDialog.
  ///
  /// In zh, this message translates to:
  /// **'關閉'**
  String get liveCloseDialog;

  /// No description provided for @reviewScoreDistribution.
  ///
  /// In zh, this message translates to:
  /// **'答對題數分布'**
  String get reviewScoreDistribution;

  /// No description provided for @reviewCorrectItems.
  ///
  /// In zh, this message translates to:
  /// **'答對 {n} / {total}'**
  String reviewCorrectItems(int n, int total);

  /// No description provided for @reviewAnsweredItems.
  ///
  /// In zh, this message translates to:
  /// **'作答 {n} / {total} 題'**
  String reviewAnsweredItems(int n, int total);

  /// No description provided for @reviewPeople.
  ///
  /// In zh, this message translates to:
  /// **'{n} 人'**
  String reviewPeople(int n);

  /// No description provided for @reviewGroups.
  ///
  /// In zh, this message translates to:
  /// **'{n} 組'**
  String reviewGroups(int n);

  /// No description provided for @reviewNotAnswered.
  ///
  /// In zh, this message translates to:
  /// **'未作答'**
  String get reviewNotAnswered;

  /// No description provided for @reviewByStudent.
  ///
  /// In zh, this message translates to:
  /// **'學生作答情形'**
  String get reviewByStudent;

  /// No description provided for @reviewByGroup.
  ///
  /// In zh, this message translates to:
  /// **'各組作答情形'**
  String get reviewByGroup;

  /// No description provided for @reviewAnonymous.
  ///
  /// In zh, this message translates to:
  /// **'匿名題目不列出作答者'**
  String get reviewAnonymous;

  /// No description provided for @drawTitle.
  ///
  /// In zh, this message translates to:
  /// **'抽籤'**
  String get drawTitle;

  /// No description provided for @drawScope.
  ///
  /// In zh, this message translates to:
  /// **'抽籤範圍'**
  String get drawScope;

  /// No description provided for @drawScopeAll.
  ///
  /// In zh, this message translates to:
  /// **'全班'**
  String get drawScopeAll;

  /// No description provided for @drawScopeGroup.
  ///
  /// In zh, this message translates to:
  /// **'組別'**
  String get drawScopeGroup;

  /// No description provided for @drawScopeAnswered.
  ///
  /// In zh, this message translates to:
  /// **'已作答者'**
  String get drawScopeAnswered;

  /// No description provided for @drawScopeOption.
  ///
  /// In zh, this message translates to:
  /// **'選擇特定選項的學生'**
  String get drawScopeOption;

  /// No description provided for @drawOptionLabel.
  ///
  /// In zh, this message translates to:
  /// **'選項'**
  String get drawOptionLabel;

  /// No description provided for @drawOtherOfItem.
  ///
  /// In zh, this message translates to:
  /// **'{item}：其他'**
  String drawOtherOfItem(String item);

  /// No description provided for @drawCountPeople.
  ///
  /// In zh, this message translates to:
  /// **'抽 {n} 人'**
  String drawCountPeople(int n);

  /// No description provided for @drawCountGroups.
  ///
  /// In zh, this message translates to:
  /// **'抽 {n} 組'**
  String drawCountGroups(int n);

  /// No description provided for @drawGo.
  ///
  /// In zh, this message translates to:
  /// **'開始抽籤'**
  String get drawGo;

  /// No description provided for @drawResultTitle.
  ///
  /// In zh, this message translates to:
  /// **'抽籤結果'**
  String get drawResultTitle;

  /// No description provided for @drawYou.
  ///
  /// In zh, this message translates to:
  /// **'你已被抽中'**
  String get drawYou;

  /// No description provided for @drawSeat.
  ///
  /// In zh, this message translates to:
  /// **'座號 {n}'**
  String drawSeat(int n);

  /// No description provided for @drawPool.
  ///
  /// In zh, this message translates to:
  /// **'從 {n} 個候選中抽出'**
  String drawPool(int n);

  /// No description provided for @err_live_errNoGroup.
  ///
  /// In zh, this message translates to:
  /// **'未加入此題的任何組別，無法作答。請聯絡教師確認分組。'**
  String get err_live_errNoGroup;

  /// No description provided for @v_activities_validation_answerMode.
  ///
  /// In zh, this message translates to:
  /// **'作答方式不正確'**
  String get v_activities_validation_answerMode;

  /// No description provided for @v_activities_validation_mediaNotUsable.
  ///
  /// In zh, this message translates to:
  /// **'圖片無法使用，請重新上傳'**
  String get v_activities_validation_mediaNotUsable;

  /// No description provided for @v_activities_validation_noGroups.
  ///
  /// In zh, this message translates to:
  /// **'課程尚未分組，無法分組作答'**
  String get v_activities_validation_noGroups;

  /// No description provided for @v_activities_validation_requireImage.
  ///
  /// In zh, this message translates to:
  /// **'「需上傳圖片」設定不正確'**
  String get v_activities_validation_requireImage;

  /// No description provided for @v_activities_validation_requireImageType.
  ///
  /// In zh, this message translates to:
  /// **'僅問答題可要求上傳圖片'**
  String get v_activities_validation_requireImageType;

  /// No description provided for @v_live_validation_answerShape.
  ///
  /// In zh, this message translates to:
  /// **'答案格式不正確'**
  String get v_live_validation_answerShape;

  /// No description provided for @v_live_validation_imageNotUsable.
  ///
  /// In zh, this message translates to:
  /// **'圖片無法使用，請重新上傳'**
  String get v_live_validation_imageNotUsable;

  /// No description provided for @v_live_validation_imageRequired.
  ///
  /// In zh, this message translates to:
  /// **'這題需要上傳圖片'**
  String get v_live_validation_imageRequired;

  /// No description provided for @actKindPeer.
  ///
  /// In zh, this message translates to:
  /// **'同儕互評'**
  String get actKindPeer;

  /// No description provided for @actKindQuestionHint.
  ///
  /// In zh, this message translates to:
  /// **'一次開放一題，適合課堂即時作答。'**
  String get actKindQuestionHint;

  /// No description provided for @actKindSetHint.
  ///
  /// In zh, this message translates to:
  /// **'多題組成一組，一併作答與繳交。'**
  String get actKindSetHint;

  /// No description provided for @actKindExamHint.
  ///
  /// In zh, this message translates to:
  /// **'計分考試，可設定配分與作答時間。'**
  String get actKindExamHint;

  /// No description provided for @actKindPeerHint.
  ///
  /// In zh, this message translates to:
  /// **'學生依評分項目互相評分。'**
  String get actKindPeerHint;

  /// No description provided for @actKindLockedHint.
  ///
  /// In zh, this message translates to:
  /// **'建立後無法變更類型。請確認類型後再儲存。'**
  String get actKindLockedHint;

  /// No description provided for @peerMode.
  ///
  /// In zh, this message translates to:
  /// **'互評方式'**
  String get peerMode;

  /// No description provided for @peerModeInter.
  ///
  /// In zh, this message translates to:
  /// **'組間互評'**
  String get peerModeInter;

  /// No description provided for @peerModeIntra.
  ///
  /// In zh, this message translates to:
  /// **'組內互評'**
  String get peerModeIntra;

  /// No description provided for @peerModeInterHint.
  ///
  /// In zh, this message translates to:
  /// **'各組為正在報告的組別評分，教師可隨時切換報告組別。'**
  String get peerModeInterHint;

  /// No description provided for @peerModeIntraHint.
  ///
  /// In zh, this message translates to:
  /// **'組員互相評分（不含自己）。'**
  String get peerModeIntraHint;

  /// No description provided for @peerNeedsGroups.
  ///
  /// In zh, this message translates to:
  /// **'開始前課程須已分組。'**
  String get peerNeedsGroups;

  /// No description provided for @peerCriteria.
  ///
  /// In zh, this message translates to:
  /// **'評分項目'**
  String get peerCriteria;

  /// No description provided for @peerCriterionNo.
  ///
  /// In zh, this message translates to:
  /// **'項目 {n}'**
  String peerCriterionNo(int n);

  /// No description provided for @peerCriterionName.
  ///
  /// In zh, this message translates to:
  /// **'項目名稱'**
  String get peerCriterionName;

  /// No description provided for @peerRatingEnabled.
  ///
  /// In zh, this message translates to:
  /// **'評分'**
  String get peerRatingEnabled;

  /// No description provided for @peerCommentEnabled.
  ///
  /// In zh, this message translates to:
  /// **'評語'**
  String get peerCommentEnabled;

  /// No description provided for @peerMaxScore.
  ///
  /// In zh, this message translates to:
  /// **'滿分'**
  String get peerMaxScore;

  /// No description provided for @peerDescriptions.
  ///
  /// In zh, this message translates to:
  /// **'分數說明（選填）'**
  String get peerDescriptions;

  /// No description provided for @peerDescriptionsHint.
  ///
  /// In zh, this message translates to:
  /// **'每行一個，第 1 行說明 1 分，依序往上'**
  String get peerDescriptionsHint;

  /// No description provided for @peerAddCriterion.
  ///
  /// In zh, this message translates to:
  /// **'新增項目'**
  String get peerAddCriterion;

  /// No description provided for @peerRemoveCriterion.
  ///
  /// In zh, this message translates to:
  /// **'刪除項目'**
  String get peerRemoveCriterion;

  /// No description provided for @peerAnonymousHint.
  ///
  /// In zh, this message translates to:
  /// **'結果不顯示評分者'**
  String get peerAnonymousHint;

  /// No description provided for @peerReviewerCount.
  ///
  /// In zh, this message translates to:
  /// **'已有 {n} 人評分'**
  String peerReviewerCount(int n);

  /// No description provided for @peerPresenting.
  ///
  /// In zh, this message translates to:
  /// **'報告組別'**
  String get peerPresenting;

  /// No description provided for @peerOpenGroupsIntra.
  ///
  /// In zh, this message translates to:
  /// **'開放互評的組別'**
  String get peerOpenGroupsIntra;

  /// No description provided for @peerTargetsHint.
  ///
  /// In zh, this message translates to:
  /// **'點選組別開放或關閉評分'**
  String get peerTargetsHint;

  /// No description provided for @peerNoTargets.
  ///
  /// In zh, this message translates to:
  /// **'尚未開放任何組別'**
  String get peerNoTargets;

  /// No description provided for @peerMultiTargets.
  ///
  /// In zh, this message translates to:
  /// **'同時多組'**
  String get peerMultiTargets;

  /// No description provided for @peerOpenAll.
  ///
  /// In zh, this message translates to:
  /// **'全部開放'**
  String get peerOpenAll;

  /// No description provided for @peerCloseAll.
  ///
  /// In zh, this message translates to:
  /// **'全部關閉'**
  String get peerCloseAll;

  /// No description provided for @peerHideReviewers.
  ///
  /// In zh, this message translates to:
  /// **'隱藏評分者'**
  String get peerHideReviewers;

  /// No description provided for @peerResults.
  ///
  /// In zh, this message translates to:
  /// **'互評結果'**
  String get peerResults;

  /// No description provided for @peerNoResults.
  ///
  /// In zh, this message translates to:
  /// **'尚無評分'**
  String get peerNoResults;

  /// No description provided for @peerTotalOf.
  ///
  /// In zh, this message translates to:
  /// **'{total} / {max}'**
  String peerTotalOf(String total, int max);

  /// No description provided for @peerUnrated.
  ///
  /// In zh, this message translates to:
  /// **'未獲評分'**
  String get peerUnrated;

  /// No description provided for @peerReviewers.
  ///
  /// In zh, this message translates to:
  /// **'{n} 人評分'**
  String peerReviewers(int n);

  /// No description provided for @peerCriterionAvg.
  ///
  /// In zh, this message translates to:
  /// **'{name}：平均 {avg} / {max}（{n} 人）'**
  String peerCriterionAvg(String name, String avg, int max, int n);

  /// No description provided for @peerComments.
  ///
  /// In zh, this message translates to:
  /// **'評語'**
  String get peerComments;

  /// No description provided for @peerNoComments.
  ///
  /// In zh, this message translates to:
  /// **'沒有評語'**
  String get peerNoComments;

  /// No description provided for @peerUnknownMember.
  ///
  /// In zh, this message translates to:
  /// **'組員'**
  String get peerUnknownMember;

  /// No description provided for @peerPresentingNow.
  ///
  /// In zh, this message translates to:
  /// **'報告中：{names}'**
  String peerPresentingNow(String names);

  /// No description provided for @peerRateGroups.
  ///
  /// In zh, this message translates to:
  /// **'選擇要評分的組別'**
  String get peerRateGroups;

  /// No description provided for @peerRateTeammates.
  ///
  /// In zh, this message translates to:
  /// **'為組員評分'**
  String get peerRateTeammates;

  /// No description provided for @peerOwnGroupLabel.
  ///
  /// In zh, this message translates to:
  /// **'{name}（本組）'**
  String peerOwnGroupLabel(String name);

  /// No description provided for @peerRating.
  ///
  /// In zh, this message translates to:
  /// **'評分：{name}'**
  String peerRating(String name);

  /// No description provided for @peerNotScored.
  ///
  /// In zh, this message translates to:
  /// **'請拖曳評分'**
  String get peerNotScored;

  /// No description provided for @peerScoreOf.
  ///
  /// In zh, this message translates to:
  /// **'{score} / {max} 分'**
  String peerScoreOf(int score, int max);

  /// No description provided for @peerCommentHint.
  ///
  /// In zh, this message translates to:
  /// **'評語（選填）'**
  String get peerCommentHint;

  /// No description provided for @peerSubmit.
  ///
  /// In zh, this message translates to:
  /// **'送出評分'**
  String get peerSubmit;

  /// No description provided for @peerScoreAll.
  ///
  /// In zh, this message translates to:
  /// **'請為所有評分項目評分'**
  String get peerScoreAll;

  /// No description provided for @peerRated.
  ///
  /// In zh, this message translates to:
  /// **'已為 {name} 評分'**
  String peerRated(String name);

  /// No description provided for @peerWaitTargets.
  ///
  /// In zh, this message translates to:
  /// **'等待教師開放報告組別'**
  String get peerWaitTargets;

  /// No description provided for @peerOwnGroupPresenting.
  ///
  /// In zh, this message translates to:
  /// **'你的組別正在報告，無法為本組評分'**
  String get peerOwnGroupPresenting;

  /// No description provided for @peerNoTeammates.
  ///
  /// In zh, this message translates to:
  /// **'你的組別沒有其他組員可評分'**
  String get peerNoTeammates;

  /// No description provided for @peerAnonymousNotice.
  ///
  /// In zh, this message translates to:
  /// **'匿名評分'**
  String get peerAnonymousNotice;

  /// No description provided for @peerResultsTeacherOnly.
  ///
  /// In zh, this message translates to:
  /// **'互評結果僅教師可查看'**
  String get peerResultsTeacherOnly;

  /// No description provided for @err_peer_errNotPeer.
  ///
  /// In zh, this message translates to:
  /// **'這不是同儕互評'**
  String get err_peer_errNotPeer;

  /// No description provided for @err_peer_errNotTarget.
  ///
  /// In zh, this message translates to:
  /// **'目前無法為此對象評分'**
  String get err_peer_errNotTarget;

  /// No description provided for @err_peer_errOwnGroup.
  ///
  /// In zh, this message translates to:
  /// **'無法為自己的組別評分'**
  String get err_peer_errOwnGroup;

  /// No description provided for @err_peer_errSelfReview.
  ///
  /// In zh, this message translates to:
  /// **'無法為自己評分'**
  String get err_peer_errSelfReview;

  /// No description provided for @v_peer_validation_commentDisabled.
  ///
  /// In zh, this message translates to:
  /// **'這個項目不開放評語'**
  String get v_peer_validation_commentDisabled;

  /// No description provided for @v_peer_validation_commentEnabled.
  ///
  /// In zh, this message translates to:
  /// **'評語開關設定不正確'**
  String get v_peer_validation_commentEnabled;

  /// No description provided for @v_peer_validation_commentTooLong.
  ///
  /// In zh, this message translates to:
  /// **'評語最多 1000 字'**
  String get v_peer_validation_commentTooLong;

  /// No description provided for @v_peer_validation_criteriaIncomplete.
  ///
  /// In zh, this message translates to:
  /// **'每個評分項目都要填寫'**
  String get v_peer_validation_criteriaIncomplete;

  /// No description provided for @v_peer_validation_criteriaRequired.
  ///
  /// In zh, this message translates to:
  /// **'至少需要一個評分項目'**
  String get v_peer_validation_criteriaRequired;

  /// No description provided for @v_peer_validation_criterionEmpty.
  ///
  /// In zh, this message translates to:
  /// **'評分與評語至少要開啟一項'**
  String get v_peer_validation_criterionEmpty;

  /// No description provided for @v_peer_validation_criterionNameRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入項目名稱'**
  String get v_peer_validation_criterionNameRequired;

  /// No description provided for @v_peer_validation_criterionNameTooLong.
  ///
  /// In zh, this message translates to:
  /// **'項目名稱最多 50 字'**
  String get v_peer_validation_criterionNameTooLong;

  /// No description provided for @v_peer_validation_descriptionTooLong.
  ///
  /// In zh, this message translates to:
  /// **'每個分數說明最多 200 字'**
  String get v_peer_validation_descriptionTooLong;

  /// No description provided for @v_peer_validation_descriptionsTooMany.
  ///
  /// In zh, this message translates to:
  /// **'分數說明不可多於滿分'**
  String get v_peer_validation_descriptionsTooMany;

  /// No description provided for @v_peer_validation_duplicateCriterion.
  ///
  /// In zh, this message translates to:
  /// **'同一項目僅能評分一次'**
  String get v_peer_validation_duplicateCriterion;

  /// No description provided for @v_peer_validation_duplicateGroup.
  ///
  /// In zh, this message translates to:
  /// **'組別重複'**
  String get v_peer_validation_duplicateGroup;

  /// No description provided for @v_peer_validation_groupIds.
  ///
  /// In zh, this message translates to:
  /// **'組別格式不正確'**
  String get v_peer_validation_groupIds;

  /// No description provided for @v_peer_validation_hideReviewers.
  ///
  /// In zh, this message translates to:
  /// **'參數不正確'**
  String get v_peer_validation_hideReviewers;

  /// No description provided for @v_peer_validation_individualOnly.
  ///
  /// In zh, this message translates to:
  /// **'同儕互評以個人為單位評分'**
  String get v_peer_validation_individualOnly;

  /// No description provided for @v_peer_validation_maxScoreRange.
  ///
  /// In zh, this message translates to:
  /// **'滿分須為 1～30'**
  String get v_peer_validation_maxScoreRange;

  /// No description provided for @v_peer_validation_mode.
  ///
  /// In zh, this message translates to:
  /// **'請選擇互評方式'**
  String get v_peer_validation_mode;

  /// No description provided for @v_peer_validation_noGroups.
  ///
  /// In zh, this message translates to:
  /// **'課程尚未分組，無法開始互評'**
  String get v_peer_validation_noGroups;

  /// No description provided for @v_peer_validation_noItems.
  ///
  /// In zh, this message translates to:
  /// **'同儕互評不含題目'**
  String get v_peer_validation_noItems;

  /// No description provided for @v_peer_validation_notPeer.
  ///
  /// In zh, this message translates to:
  /// **'僅同儕互評可設定評分項目'**
  String get v_peer_validation_notPeer;

  /// No description provided for @v_peer_validation_oneTarget.
  ///
  /// In zh, this message translates to:
  /// **'請選擇一個評分對象'**
  String get v_peer_validation_oneTarget;

  /// No description provided for @v_peer_validation_ratingDisabled.
  ///
  /// In zh, this message translates to:
  /// **'這個項目不開放評分'**
  String get v_peer_validation_ratingDisabled;

  /// No description provided for @v_peer_validation_ratingEnabled.
  ///
  /// In zh, this message translates to:
  /// **'評分開關設定不正確'**
  String get v_peer_validation_ratingEnabled;

  /// No description provided for @v_peer_validation_scoreRange.
  ///
  /// In zh, this message translates to:
  /// **'分數超出範圍'**
  String get v_peer_validation_scoreRange;

  /// No description provided for @v_peer_validation_scoreRequired.
  ///
  /// In zh, this message translates to:
  /// **'請給分'**
  String get v_peer_validation_scoreRequired;

  /// No description provided for @v_peer_validation_scoresRequired.
  ///
  /// In zh, this message translates to:
  /// **'請填寫評分'**
  String get v_peer_validation_scoresRequired;

  /// No description provided for @v_peer_validation_settingsRequired.
  ///
  /// In zh, this message translates to:
  /// **'請設定評分項目'**
  String get v_peer_validation_settingsRequired;

  /// No description provided for @v_peer_validation_tooManyCriteria.
  ///
  /// In zh, this message translates to:
  /// **'評分項目最多 20 個'**
  String get v_peer_validation_tooManyCriteria;

  /// No description provided for @v_peer_validation_tooManyTargets.
  ///
  /// In zh, this message translates to:
  /// **'開放的組別過多'**
  String get v_peer_validation_tooManyTargets;

  /// No description provided for @v_peer_validation_unknownCriterion.
  ///
  /// In zh, this message translates to:
  /// **'評分項目不存在'**
  String get v_peer_validation_unknownCriterion;

  /// No description provided for @v_peer_validation_unknownGroup.
  ///
  /// In zh, this message translates to:
  /// **'組別不存在'**
  String get v_peer_validation_unknownGroup;

  /// No description provided for @examKind.
  ///
  /// In zh, this message translates to:
  /// **'考卷'**
  String get examKind;

  /// No description provided for @examKindCount.
  ///
  /// In zh, this message translates to:
  /// **'考卷 · {n} 題'**
  String examKindCount(int n);

  /// No description provided for @examPoints.
  ///
  /// In zh, this message translates to:
  /// **'配分'**
  String get examPoints;

  /// No description provided for @examPointsUnit.
  ///
  /// In zh, this message translates to:
  /// **'分'**
  String get examPointsUnit;

  /// No description provided for @examPointsValue.
  ///
  /// In zh, this message translates to:
  /// **'{points} 分'**
  String examPointsValue(String points);

  /// No description provided for @examTotalPoints.
  ///
  /// In zh, this message translates to:
  /// **'滿分 {points}'**
  String examTotalPoints(String points);

  /// No description provided for @examShuffleItems.
  ///
  /// In zh, this message translates to:
  /// **'題目順序隨機'**
  String get examShuffleItems;

  /// No description provided for @examShuffleOptions.
  ///
  /// In zh, this message translates to:
  /// **'選項順序隨機'**
  String get examShuffleOptions;

  /// No description provided for @examMultiScoring.
  ///
  /// In zh, this message translates to:
  /// **'多選題計分'**
  String get examMultiScoring;

  /// No description provided for @examMultiAllOrNothing.
  ///
  /// In zh, this message translates to:
  /// **'全對才給分'**
  String get examMultiAllOrNothing;

  /// No description provided for @examMultiPerOption.
  ///
  /// In zh, this message translates to:
  /// **'各選項獨立計分'**
  String get examMultiPerOption;

  /// No description provided for @examMultiAllOrNothingHint.
  ///
  /// In zh, this message translates to:
  /// **'選項全部正確才得到該題配分。'**
  String get examMultiAllOrNothingHint;

  /// No description provided for @examMultiPerOptionHint.
  ///
  /// In zh, this message translates to:
  /// **'每個選項判斷對錯，依答對的比例給分，不倒扣。'**
  String get examMultiPerOptionHint;

  /// No description provided for @examNamedNotice.
  ///
  /// In zh, this message translates to:
  /// **'計分考卷一律記名、個人作答。'**
  String get examNamedNotice;

  /// No description provided for @examExplanation.
  ///
  /// In zh, this message translates to:
  /// **'詳解'**
  String get examExplanation;

  /// No description provided for @examExplanationAdd.
  ///
  /// In zh, this message translates to:
  /// **'上傳詳解（圖片或 PDF）'**
  String get examExplanationAdd;

  /// No description provided for @examExplanationRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除詳解'**
  String get examExplanationRemove;

  /// No description provided for @examExplanationPdf.
  ///
  /// In zh, this message translates to:
  /// **'下載詳解（PDF）'**
  String get examExplanationPdf;

  /// No description provided for @examSubmit.
  ///
  /// In zh, this message translates to:
  /// **'交卷'**
  String get examSubmit;

  /// No description provided for @examSubmitAnswered.
  ///
  /// In zh, this message translates to:
  /// **'已作答 {answered} / {total} 題'**
  String examSubmitAnswered(int answered, int total);

  /// No description provided for @examSubmitMissing.
  ///
  /// In zh, this message translates to:
  /// **'尚有 {n} 題未作答'**
  String examSubmitMissing(int n);

  /// No description provided for @examSubmitFinal.
  ///
  /// In zh, this message translates to:
  /// **'交卷後無法再修改答案。'**
  String get examSubmitFinal;

  /// No description provided for @examDraftRestored.
  ///
  /// In zh, this message translates to:
  /// **'已恢復上次未交卷的作答'**
  String get examDraftRestored;

  /// No description provided for @liveDraftSavedAt.
  ///
  /// In zh, this message translates to:
  /// **'草稿已儲存 {time} · 尚未送出'**
  String liveDraftSavedAt(String time);

  /// No description provided for @liveDraftSaveFailed.
  ///
  /// In zh, this message translates to:
  /// **'此裝置無法備份答案。請保持此頁面開啟，並儘速送出。'**
  String get liveDraftSaveFailed;

  /// No description provided for @examAwaitReveal.
  ///
  /// In zh, this message translates to:
  /// **'已交卷，教師公布後可查看得分與詳解'**
  String get examAwaitReveal;

  /// No description provided for @examNotHandedIn.
  ///
  /// In zh, this message translates to:
  /// **'考試已結束，未交卷'**
  String get examNotHandedIn;

  /// No description provided for @examMyScore.
  ///
  /// In zh, this message translates to:
  /// **'我的得分'**
  String get examMyScore;

  /// No description provided for @examScoreOf.
  ///
  /// In zh, this message translates to:
  /// **'{score} / {points} 分'**
  String examScoreOf(String score, String points);

  /// No description provided for @examScoreBreakdown.
  ///
  /// In zh, this message translates to:
  /// **'自動 {auto} · 人工 {manual}'**
  String examScoreBreakdown(String auto, String manual);

  /// No description provided for @examStatusNotStarted.
  ///
  /// In zh, this message translates to:
  /// **'未作答'**
  String get examStatusNotStarted;

  /// No description provided for @examStatusInProgress.
  ///
  /// In zh, this message translates to:
  /// **'作答中'**
  String get examStatusInProgress;

  /// No description provided for @examStatusSubmitted.
  ///
  /// In zh, this message translates to:
  /// **'已交卷'**
  String get examStatusSubmitted;

  /// No description provided for @examTimeLeft.
  ///
  /// In zh, this message translates to:
  /// **'剩餘時間'**
  String get examTimeLeft;

  /// No description provided for @hotspotAnswerAt.
  ///
  /// In zh, this message translates to:
  /// **'目前的答案在圖片水平 {x}、垂直 {y} 處。'**
  String hotspotAnswerAt(String x, String y);

  /// No description provided for @hotspotNoAnswer.
  ///
  /// In zh, this message translates to:
  /// **'尚無答案'**
  String get hotspotNoAnswer;

  /// No description provided for @hotspotCursorAt.
  ///
  /// In zh, this message translates to:
  /// **'游標在水平 {x}、垂直 {y}。'**
  String hotspotCursorAt(String x, String y);

  /// No description provided for @hotspotKeyboardHint.
  ///
  /// In zh, this message translates to:
  /// **'使用方向鍵移動游標（按住 Shift 可加大移動距離），按 Enter 或空白鍵標記答案；也可直接點選圖片。'**
  String get hotspotKeyboardHint;

  /// No description provided for @examTimeLeftSemantics.
  ///
  /// In zh, this message translates to:
  /// **'剩餘 {minutes} 分 {seconds} 秒'**
  String examTimeLeftSemantics(int minutes, int seconds);

  /// No description provided for @examTimeLeftFiveMin.
  ///
  /// In zh, this message translates to:
  /// **'剩餘 5 分鐘'**
  String get examTimeLeftFiveMin;

  /// No description provided for @examTimeLeftOneMin.
  ///
  /// In zh, this message translates to:
  /// **'剩餘 1 分鐘'**
  String get examTimeLeftOneMin;

  /// No description provided for @examTimeLow.
  ///
  /// In zh, this message translates to:
  /// **'作答時間即將結束'**
  String get examTimeLow;

  /// No description provided for @examDraftSavedAt.
  ///
  /// In zh, this message translates to:
  /// **'草稿已儲存 {time} · 尚未交卷'**
  String examDraftSavedAt(String time);

  /// No description provided for @examDraftSaveFailed.
  ///
  /// In zh, this message translates to:
  /// **'此裝置無法備份答案。請保持此頁面開啟，並儘速交卷。'**
  String get examDraftSaveFailed;

  /// No description provided for @examAnswerProgress.
  ///
  /// In zh, this message translates to:
  /// **'作答進度 {answered} / {total} 題'**
  String examAnswerProgress(int answered, int total);

  /// No description provided for @liveAnsweredNote.
  ///
  /// In zh, this message translates to:
  /// **'答案已送出'**
  String get liveAnsweredNote;

  /// No description provided for @answerNotAnswered.
  ///
  /// In zh, this message translates to:
  /// **'（未作答）'**
  String get answerNotAnswered;

  /// No description provided for @examStatusGraded.
  ///
  /// In zh, this message translates to:
  /// **'已批改'**
  String get examStatusGraded;

  /// No description provided for @examSubmittedCount.
  ///
  /// In zh, this message translates to:
  /// **'已交卷 {n} 人'**
  String examSubmittedCount(int n);

  /// No description provided for @examSubmittedOf.
  ///
  /// In zh, this message translates to:
  /// **'已交卷 {n} / {total} 人'**
  String examSubmittedOf(int n, int total);

  /// No description provided for @examStatsTitle.
  ///
  /// In zh, this message translates to:
  /// **'考試統計'**
  String get examStatsTitle;

  /// No description provided for @examExportScores.
  ///
  /// In zh, this message translates to:
  /// **'匯出成績'**
  String get examExportScores;

  /// No description provided for @examGradedPapers.
  ///
  /// In zh, this message translates to:
  /// **'已批改 {n} 份'**
  String examGradedPapers(int n);

  /// No description provided for @examInProgressPapers.
  ///
  /// In zh, this message translates to:
  /// **'作答中 {n} 人'**
  String examInProgressPapers(int n);

  /// No description provided for @examNotSubmittedPapers.
  ///
  /// In zh, this message translates to:
  /// **'未交卷 {n} 人'**
  String examNotSubmittedPapers(int n);

  /// No description provided for @examAverage.
  ///
  /// In zh, this message translates to:
  /// **'平均'**
  String get examAverage;

  /// No description provided for @examMedian.
  ///
  /// In zh, this message translates to:
  /// **'中位數'**
  String get examMedian;

  /// No description provided for @examMax.
  ///
  /// In zh, this message translates to:
  /// **'最高'**
  String get examMax;

  /// No description provided for @examMin.
  ///
  /// In zh, this message translates to:
  /// **'最低'**
  String get examMin;

  /// No description provided for @examStdev.
  ///
  /// In zh, this message translates to:
  /// **'標準差'**
  String get examStdev;

  /// No description provided for @examDistribution.
  ///
  /// In zh, this message translates to:
  /// **'成績分布'**
  String get examDistribution;

  /// No description provided for @examByItem.
  ///
  /// In zh, this message translates to:
  /// **'各題答題狀況'**
  String get examByItem;

  /// No description provided for @examByStudent.
  ///
  /// In zh, this message translates to:
  /// **'個別學生得分'**
  String get examByStudent;

  /// No description provided for @examItemCorrect.
  ///
  /// In zh, this message translates to:
  /// **'答對 {n} 人（{rate}）'**
  String examItemCorrect(int n, String rate);

  /// No description provided for @examItemGraded.
  ///
  /// In zh, this message translates to:
  /// **'已批改 {graded} / {total}'**
  String examItemGraded(int graded, int total);

  /// No description provided for @examItemAverage.
  ///
  /// In zh, this message translates to:
  /// **'平均 {score}（{rate}）'**
  String examItemAverage(String score, String rate);

  /// No description provided for @examSeat.
  ///
  /// In zh, this message translates to:
  /// **'座號'**
  String get examSeat;

  /// No description provided for @examStudent.
  ///
  /// In zh, this message translates to:
  /// **'學生'**
  String get examStudent;

  /// No description provided for @examStatus.
  ///
  /// In zh, this message translates to:
  /// **'狀態'**
  String get examStatus;

  /// No description provided for @examAutoScore.
  ///
  /// In zh, this message translates to:
  /// **'自動'**
  String get examAutoScore;

  /// No description provided for @examManualScore.
  ///
  /// In zh, this message translates to:
  /// **'人工'**
  String get examManualScore;

  /// No description provided for @examTotalScore.
  ///
  /// In zh, this message translates to:
  /// **'總分'**
  String get examTotalScore;

  /// No description provided for @examTotalScoreValue.
  ///
  /// In zh, this message translates to:
  /// **'總分 {score}'**
  String examTotalScoreValue(String score);

  /// No description provided for @gradingTitle.
  ///
  /// In zh, this message translates to:
  /// **'批改'**
  String get gradingTitle;

  /// No description provided for @gradingByItem.
  ///
  /// In zh, this message translates to:
  /// **'依題目批改'**
  String get gradingByItem;

  /// No description provided for @gradingByStudent.
  ///
  /// In zh, this message translates to:
  /// **'依學生批改'**
  String get gradingByStudent;

  /// No description provided for @gradingPickItem.
  ///
  /// In zh, this message translates to:
  /// **'題目'**
  String get gradingPickItem;

  /// No description provided for @gradingPickStudent.
  ///
  /// In zh, this message translates to:
  /// **'學生'**
  String get gradingPickStudent;

  /// No description provided for @gradingPrev.
  ///
  /// In zh, this message translates to:
  /// **'上一位'**
  String get gradingPrev;

  /// No description provided for @gradingNext.
  ///
  /// In zh, this message translates to:
  /// **'下一位'**
  String get gradingNext;

  /// No description provided for @gradingProgress.
  ///
  /// In zh, this message translates to:
  /// **'已批改 {graded} / {total}'**
  String gradingProgress(int graded, int total);

  /// No description provided for @gradingFullMarks.
  ///
  /// In zh, this message translates to:
  /// **'設定為滿分'**
  String get gradingFullMarks;

  /// No description provided for @gradingAuto.
  ///
  /// In zh, this message translates to:
  /// **'自動計分 {score}'**
  String gradingAuto(String score);

  /// No description provided for @gradingSaveN.
  ///
  /// In zh, this message translates to:
  /// **'儲存 {n} 筆'**
  String gradingSaveN(int n);

  /// No description provided for @gradingSaved.
  ///
  /// In zh, this message translates to:
  /// **'已儲存 {n} 筆分數'**
  String gradingSaved(int n);

  /// No description provided for @gradingConflict.
  ///
  /// In zh, this message translates to:
  /// **'{n} 筆分數已被其他人修改，已重新載入，請確認後再儲存'**
  String gradingConflict(int n);

  /// No description provided for @gradingSynced.
  ///
  /// In zh, this message translates to:
  /// **'已同步其他教師的批改（{n} 筆）'**
  String gradingSynced(int n);

  /// No description provided for @gradingTheirs.
  ///
  /// In zh, this message translates to:
  /// **'此題分數已由其他人改為 {score}，你的修改尚未儲存'**
  String gradingTheirs(String score);

  /// No description provided for @gradingTheirsCleared.
  ///
  /// In zh, this message translates to:
  /// **'未評分'**
  String get gradingTheirsCleared;

  /// No description provided for @gradingTheirsUse.
  ///
  /// In zh, this message translates to:
  /// **'改用對方的分數'**
  String get gradingTheirsUse;

  /// No description provided for @gradingTheirsAnnounce.
  ///
  /// In zh, this message translates to:
  /// **'{n} 題的分數已被其他教師修改，你的修改保留中'**
  String gradingTheirsAnnounce(int n);

  /// No description provided for @gradingNothing.
  ///
  /// In zh, this message translates to:
  /// **'這份考卷沒有需要人工批改的問答題'**
  String get gradingNothing;

  /// No description provided for @gradingNoAnswers.
  ///
  /// In zh, this message translates to:
  /// **'沒有作答'**
  String get gradingNoAnswers;

  /// No description provided for @gradingNoAnswer.
  ///
  /// In zh, this message translates to:
  /// **'未選'**
  String get gradingNoAnswer;

  /// No description provided for @gradingNotSettled.
  ///
  /// In zh, this message translates to:
  /// **'考卷結束並結算完成後才能批改'**
  String get gradingNotSettled;

  /// No description provided for @gradingUnsavedTitle.
  ///
  /// In zh, this message translates to:
  /// **'有未儲存的分數'**
  String get gradingUnsavedTitle;

  /// No description provided for @gradingUnsavedMessage.
  ///
  /// In zh, this message translates to:
  /// **'若現在離開，未儲存的分數將會遺失。確定要離開嗎？'**
  String get gradingUnsavedMessage;

  /// No description provided for @gradingDiscard.
  ///
  /// In zh, this message translates to:
  /// **'放棄變更'**
  String get gradingDiscard;

  /// No description provided for @err_exam_errAutoScored.
  ///
  /// In zh, this message translates to:
  /// **'選擇題由系統自動計分，無法手動批改'**
  String get err_exam_errAutoScored;

  /// No description provided for @err_exam_errNotExam.
  ///
  /// In zh, this message translates to:
  /// **'這不是計分考卷'**
  String get err_exam_errNotExam;

  /// No description provided for @err_exam_errStaleRun.
  ///
  /// In zh, this message translates to:
  /// **'這份作答屬於已清除的舊紀錄，無法批改'**
  String get err_exam_errStaleRun;

  /// No description provided for @v_exam_validation_duplicateResponse.
  ///
  /// In zh, this message translates to:
  /// **'同一份作答重複出現'**
  String get v_exam_validation_duplicateResponse;

  /// No description provided for @v_exam_validation_gradesRequired.
  ///
  /// In zh, this message translates to:
  /// **'請至少批改一份作答'**
  String get v_exam_validation_gradesRequired;

  /// No description provided for @v_exam_validation_individualOnly.
  ///
  /// In zh, this message translates to:
  /// **'計分考卷僅能個人作答'**
  String get v_exam_validation_individualOnly;

  /// No description provided for @v_exam_validation_itemNotInExam.
  ///
  /// In zh, this message translates to:
  /// **'題目不屬於這份考卷'**
  String get v_exam_validation_itemNotInExam;

  /// No description provided for @v_exam_validation_keyRequired.
  ///
  /// In zh, this message translates to:
  /// **'選擇題需設定正確答案才能自動計分'**
  String get v_exam_validation_keyRequired;

  /// No description provided for @v_exam_validation_multiScoring.
  ///
  /// In zh, this message translates to:
  /// **'多選計分規則不正確'**
  String get v_exam_validation_multiScoring;

  /// No description provided for @v_exam_validation_monitor.
  ///
  /// In zh, this message translates to:
  /// **'作答監控設定不正確'**
  String get v_exam_validation_monitor;

  /// No description provided for @v_exam_validation_notAnonymous.
  ///
  /// In zh, this message translates to:
  /// **'計分考卷無法匿名作答'**
  String get v_exam_validation_notAnonymous;

  /// No description provided for @v_exam_validation_noOther.
  ///
  /// In zh, this message translates to:
  /// **'考卷不可開放「其他」選項'**
  String get v_exam_validation_noOther;

  /// No description provided for @v_exam_validation_pointsRequired.
  ///
  /// In zh, this message translates to:
  /// **'請設定配分'**
  String get v_exam_validation_pointsRequired;

  /// No description provided for @v_exam_validation_responseNotInItem.
  ///
  /// In zh, this message translates to:
  /// **'作答不屬於這一題'**
  String get v_exam_validation_responseNotInItem;

  /// No description provided for @v_exam_validation_scoreAbovePoints.
  ///
  /// In zh, this message translates to:
  /// **'分數不可超過配分'**
  String get v_exam_validation_scoreAbovePoints;

  /// No description provided for @v_exam_validation_scoreNumber.
  ///
  /// In zh, this message translates to:
  /// **'請輸入數字'**
  String get v_exam_validation_scoreNumber;

  /// No description provided for @v_exam_validation_scorePrecision.
  ///
  /// In zh, this message translates to:
  /// **'最多兩位小數'**
  String get v_exam_validation_scorePrecision;

  /// No description provided for @v_exam_validation_scoreRange.
  ///
  /// In zh, this message translates to:
  /// **'分數須介於 0 到 1000'**
  String get v_exam_validation_scoreRange;

  /// No description provided for @v_exam_validation_tooManyGrades.
  ///
  /// In zh, this message translates to:
  /// **'一次最多批改 500 份'**
  String get v_exam_validation_tooManyGrades;

  /// Top-level navigation destination
  ///
  /// In zh, this message translates to:
  /// **'首頁'**
  String get navHome;

  /// Top-level navigation destination
  ///
  /// In zh, this message translates to:
  /// **'課程'**
  String get navCourses;

  /// Top-level navigation destination
  ///
  /// In zh, this message translates to:
  /// **'課表'**
  String get navTimetable;

  /// No description provided for @homeTitle.
  ///
  /// In zh, this message translates to:
  /// **'首頁'**
  String get homeTitle;

  /// No description provided for @homeLiveTitle.
  ///
  /// In zh, this message translates to:
  /// **'現在進行中'**
  String get homeLiveTitle;

  /// No description provided for @homeTodayTitle.
  ///
  /// In zh, this message translates to:
  /// **'今日課程'**
  String get homeTodayTitle;

  /// No description provided for @homeTodayEmpty.
  ///
  /// In zh, this message translates to:
  /// **'今天沒有課程'**
  String get homeTodayEmpty;

  /// No description provided for @homeTodoTitle.
  ///
  /// In zh, this message translates to:
  /// **'待辦'**
  String get homeTodoTitle;

  /// No description provided for @homeAnnTitle.
  ///
  /// In zh, this message translates to:
  /// **'最新公告'**
  String get homeAnnTitle;

  /// No description provided for @homeUnreadCount.
  ///
  /// In zh, this message translates to:
  /// **'{n} 則未讀'**
  String homeUnreadCount(int n);

  /// No description provided for @homeKindAttendance.
  ///
  /// In zh, this message translates to:
  /// **'點名'**
  String get homeKindAttendance;

  /// No description provided for @homeKindQuestion.
  ///
  /// In zh, this message translates to:
  /// **'題目'**
  String get homeKindQuestion;

  /// No description provided for @homeKindQuick.
  ///
  /// In zh, this message translates to:
  /// **'快問快答'**
  String get homeKindQuick;

  /// No description provided for @homeKindSet.
  ///
  /// In zh, this message translates to:
  /// **'題組'**
  String get homeKindSet;

  /// No description provided for @homeKindExam.
  ///
  /// In zh, this message translates to:
  /// **'考卷'**
  String get homeKindExam;

  /// No description provided for @homeKindPeer.
  ///
  /// In zh, this message translates to:
  /// **'互評'**
  String get homeKindPeer;

  /// No description provided for @homeCheckedIn.
  ///
  /// In zh, this message translates to:
  /// **'已簽到'**
  String get homeCheckedIn;

  /// No description provided for @homeAnswered.
  ///
  /// In zh, this message translates to:
  /// **'已作答'**
  String get homeAnswered;

  /// No description provided for @homeInProgress.
  ///
  /// In zh, this message translates to:
  /// **'進行中'**
  String get homeInProgress;

  /// No description provided for @homeNext.
  ///
  /// In zh, this message translates to:
  /// **'下一堂'**
  String get homeNext;

  /// No description provided for @homeDueToday.
  ///
  /// In zh, this message translates to:
  /// **'今天 {time}'**
  String homeDueToday(String time);

  /// No description provided for @homeDueTomorrow.
  ///
  /// In zh, this message translates to:
  /// **'明天 {time}'**
  String homeDueTomorrow(String time);

  /// No description provided for @homeDueWeekday.
  ///
  /// In zh, this message translates to:
  /// **'{day} {time}'**
  String homeDueWeekday(String day, String time);

  /// No description provided for @homeDueDate.
  ///
  /// In zh, this message translates to:
  /// **'{date} {time}'**
  String homeDueDate(String date, String time);

  /// No description provided for @homeDue.
  ///
  /// In zh, this message translates to:
  /// **'截止 {when}'**
  String homeDue(String when);

  /// No description provided for @homeNoDue.
  ///
  /// In zh, this message translates to:
  /// **'無截止期限'**
  String get homeNoDue;

  /// No description provided for @homeDuePassed.
  ///
  /// In zh, this message translates to:
  /// **'已截止'**
  String get homeDuePassed;

  /// No description provided for @homeSubmittedOf.
  ///
  /// In zh, this message translates to:
  /// **'已繳交 {submitted} / {roster}'**
  String homeSubmittedOf(int submitted, int roster);

  /// No description provided for @homeToSubmit.
  ///
  /// In zh, this message translates to:
  /// **'待繳交'**
  String get homeToSubmit;

  /// No description provided for @homeToReview.
  ///
  /// In zh, this message translates to:
  /// **'待查看繳交'**
  String get homeToReview;

  /// No description provided for @homeRefreshFailed.
  ///
  /// In zh, this message translates to:
  /// **'更新失敗，目前顯示先前資料。請稍後再試。'**
  String get homeRefreshFailed;

  /// Weekday name from a one-character day (attWeekdayN)
  ///
  /// In zh, this message translates to:
  /// **'週{day}'**
  String weekdayFull(String day);

  /// No description provided for @timetableTitle.
  ///
  /// In zh, this message translates to:
  /// **'課表'**
  String get timetableTitle;

  /// No description provided for @friendsTitle.
  ///
  /// In zh, this message translates to:
  /// **'好友'**
  String get friendsTitle;

  /// No description provided for @friendsMe.
  ///
  /// In zh, this message translates to:
  /// **'我'**
  String get friendsMe;

  /// No description provided for @friendsIntro.
  ///
  /// In zh, this message translates to:
  /// **'分享個人連結或出示好友條碼，對方送出請求並經你接受後即成為好友。好友可依彼此的隱私設定查看課表。'**
  String get friendsIntro;

  /// No description provided for @friendsAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增好友'**
  String get friendsAdd;

  /// No description provided for @friendsIncoming.
  ///
  /// In zh, this message translates to:
  /// **'收到的請求'**
  String get friendsIncoming;

  /// No description provided for @friendsOutgoing.
  ///
  /// In zh, this message translates to:
  /// **'已送出的請求'**
  String get friendsOutgoing;

  /// No description provided for @friendsWaiting.
  ///
  /// In zh, this message translates to:
  /// **'等待對方接受'**
  String get friendsWaiting;

  /// No description provided for @friendsAccept.
  ///
  /// In zh, this message translates to:
  /// **'接受'**
  String get friendsAccept;

  /// No description provided for @friendsDecline.
  ///
  /// In zh, this message translates to:
  /// **'拒絕'**
  String get friendsDecline;

  /// No description provided for @friendsList.
  ///
  /// In zh, this message translates to:
  /// **'我的好友'**
  String get friendsList;

  /// No description provided for @friendsNone.
  ///
  /// In zh, this message translates to:
  /// **'尚無好友'**
  String get friendsNone;

  /// No description provided for @friendsViewProfile.
  ///
  /// In zh, this message translates to:
  /// **'查看個人頁面'**
  String get friendsViewProfile;

  /// No description provided for @friendsRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除好友'**
  String get friendsRemove;

  /// No description provided for @friendsRemoveConfirm.
  ///
  /// In zh, this message translates to:
  /// **'移除後，雙方將無法查看彼此的課表。確定要移除「{name}」嗎？'**
  String friendsRemoveConfirm(String name);

  /// No description provided for @friendsRequestSent.
  ///
  /// In zh, this message translates to:
  /// **'已送出好友請求給 {name}'**
  String friendsRequestSent(String name);

  /// No description provided for @friendsNowFriends.
  ///
  /// In zh, this message translates to:
  /// **'你和 {name} 已成為好友'**
  String friendsNowFriends(String name);

  /// No description provided for @friendsTimetableEmpty.
  ///
  /// In zh, this message translates to:
  /// **'此好友的課表目前沒有課程'**
  String get friendsTimetableEmpty;

  /// No description provided for @friendsMyLink.
  ///
  /// In zh, this message translates to:
  /// **'我的個人連結'**
  String get friendsMyLink;

  /// No description provided for @friendsCopyLink.
  ///
  /// In zh, this message translates to:
  /// **'複製連結'**
  String get friendsCopyLink;

  /// No description provided for @friendsMyPass.
  ///
  /// In zh, this message translates to:
  /// **'我的好友條碼'**
  String get friendsMyPass;

  /// No description provided for @friendsShowPass.
  ///
  /// In zh, this message translates to:
  /// **'好友條碼'**
  String get friendsShowPass;

  /// No description provided for @friendsScan.
  ///
  /// In zh, this message translates to:
  /// **'掃描好友條碼'**
  String get friendsScan;

  /// No description provided for @friendsScanHint.
  ///
  /// In zh, this message translates to:
  /// **'將好友條碼對準方框'**
  String get friendsScanHint;

  /// No description provided for @friendsScanNoCamera.
  ///
  /// In zh, this message translates to:
  /// **'無法使用相機，請在系統設定中允許 UniCou 使用相機'**
  String get friendsScanNoCamera;

  /// No description provided for @friendsScanInvalid.
  ///
  /// In zh, this message translates to:
  /// **'此條碼或連結不是 UniCou 好友條碼或個人連結。請重新掃描。'**
  String get friendsScanInvalid;

  /// No description provided for @friendsNeedUsername.
  ///
  /// In zh, this message translates to:
  /// **'設定使用者名稱後即可分享個人連結'**
  String get friendsNeedUsername;

  /// No description provided for @friendsSetUsername.
  ///
  /// In zh, this message translates to:
  /// **'設定使用者名稱'**
  String get friendsSetUsername;

  /// No description provided for @friendsAddByUsername.
  ///
  /// In zh, this message translates to:
  /// **'輸入對方的使用者名稱'**
  String get friendsAddByUsername;

  /// No description provided for @friendsRequests.
  ///
  /// In zh, this message translates to:
  /// **'好友請求'**
  String get friendsRequests;

  /// No description provided for @friendsNoRequests.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有好友請求'**
  String get friendsNoRequests;

  /// No description provided for @friendsTimetableHidden.
  ///
  /// In zh, this message translates to:
  /// **'此好友的課表未公開'**
  String get friendsTimetableHidden;

  /// No description provided for @friendsPassCountdown.
  ///
  /// In zh, this message translates to:
  /// **'{s} 秒後更新'**
  String friendsPassCountdown(int s);

  /// No description provided for @friendsPassPaused.
  ///
  /// In zh, this message translates to:
  /// **'好友條碼已暫停更新'**
  String get friendsPassPaused;

  /// No description provided for @friendsPassRegenerate.
  ///
  /// In zh, this message translates to:
  /// **'重新產生'**
  String get friendsPassRegenerate;

  /// No description provided for @friendsPassHelp.
  ///
  /// In zh, this message translates to:
  /// **'請對方以 UniCou 掃描，或以手機相機開啟'**
  String get friendsPassHelp;

  /// No description provided for @profileNotFound.
  ///
  /// In zh, this message translates to:
  /// **'找不到此使用者'**
  String get profileNotFound;

  /// No description provided for @profileTimetableHidden.
  ///
  /// In zh, this message translates to:
  /// **'此使用者的課表未公開'**
  String get profileTimetableHidden;

  /// No description provided for @profileTimetableEmpty.
  ///
  /// In zh, this message translates to:
  /// **'此使用者的課表目前沒有課程'**
  String get profileTimetableEmpty;

  /// No description provided for @profileOnlyInPerson.
  ///
  /// In zh, this message translates to:
  /// **'此使用者僅接受當面掃碼加入'**
  String get profileOnlyInPerson;

  /// No description provided for @profileRequestSent.
  ///
  /// In zh, this message translates to:
  /// **'已送出請求'**
  String get profileRequestSent;

  /// No description provided for @profileFriends.
  ///
  /// In zh, this message translates to:
  /// **'好友'**
  String get profileFriends;

  /// No description provided for @profileLoginToAdd.
  ///
  /// In zh, this message translates to:
  /// **'登入後加入好友'**
  String get profileLoginToAdd;

  /// No description provided for @profileThisIsYou.
  ///
  /// In zh, this message translates to:
  /// **'這是你的個人頁面'**
  String get profileThisIsYou;

  /// No description provided for @profileEditSettings.
  ///
  /// In zh, this message translates to:
  /// **'編輯設定'**
  String get profileEditSettings;

  /// No description provided for @privacyTitle.
  ///
  /// In zh, this message translates to:
  /// **'隱私'**
  String get privacyTitle;

  /// No description provided for @privacyTimetable.
  ///
  /// In zh, this message translates to:
  /// **'課表公開範圍'**
  String get privacyTimetable;

  /// No description provided for @visibilityPrivate.
  ///
  /// In zh, this message translates to:
  /// **'僅自己'**
  String get visibilityPrivate;

  /// No description provided for @visibilityFriends.
  ///
  /// In zh, this message translates to:
  /// **'好友'**
  String get visibilityFriends;

  /// No description provided for @visibilityPublic.
  ///
  /// In zh, this message translates to:
  /// **'公開'**
  String get visibilityPublic;

  /// No description provided for @visibilityHelpPrivate.
  ///
  /// In zh, this message translates to:
  /// **'僅你本人可以查看'**
  String get visibilityHelpPrivate;

  /// No description provided for @visibilityHelpFriends.
  ///
  /// In zh, this message translates to:
  /// **'已接受的好友可以查看'**
  String get visibilityHelpFriends;

  /// No description provided for @visibilityHelpPublic.
  ///
  /// In zh, this message translates to:
  /// **'任何取得連結的人皆可查看，包括未登入的訪客'**
  String get visibilityHelpPublic;

  /// No description provided for @privacyRequestsOpen.
  ///
  /// In zh, this message translates to:
  /// **'開放加入好友'**
  String get privacyRequestsOpen;

  /// No description provided for @privacyRequestsOpenOn.
  ///
  /// In zh, this message translates to:
  /// **'任何取得你連結的人都可以送出好友請求'**
  String get privacyRequestsOpenOn;

  /// No description provided for @privacyRequestsOpenOff.
  ///
  /// In zh, this message translates to:
  /// **'僅接受當面掃描好友條碼加入'**
  String get privacyRequestsOpenOff;

  /// No description provided for @gradeWhatIf.
  ///
  /// In zh, this message translates to:
  /// **'成績試算'**
  String get gradeWhatIf;

  /// No description provided for @gradeWhatIfNote.
  ///
  /// In zh, this message translates to:
  /// **'輸入假設得分率以試算加權總成績。試算結果不會送出，亦不會影響正式成績。未繳交項目請輸入 0。'**
  String get gradeWhatIfNote;

  /// No description provided for @gradeWhatIfPending.
  ///
  /// In zh, this message translates to:
  /// **'尚未批改；留空則不計入'**
  String get gradeWhatIfPending;

  /// No description provided for @gradeWhatIfMissing.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有分數，以 0 計'**
  String get gradeWhatIfMissing;

  /// No description provided for @gradeWhatIfCurrent.
  ///
  /// In zh, this message translates to:
  /// **'目前 {value}；留空則沿用'**
  String gradeWhatIfCurrent(String value);

  /// No description provided for @gradeWhatIfInvalid.
  ///
  /// In zh, this message translates to:
  /// **'請輸入 0 到 100'**
  String get gradeWhatIfInvalid;

  /// No description provided for @gradeWhatIfTotal.
  ///
  /// In zh, this message translates to:
  /// **'試算結果（非正式成績）'**
  String get gradeWhatIfTotal;

  /// No description provided for @gradeWhatIfActual.
  ///
  /// In zh, this message translates to:
  /// **'目前平時成績：{value}'**
  String gradeWhatIfActual(String value);

  /// No description provided for @dataExportTitle.
  ///
  /// In zh, this message translates to:
  /// **'下載我的資料'**
  String get dataExportTitle;

  /// No description provided for @dataExportHint.
  ///
  /// In zh, this message translates to:
  /// **'將你在 UniCou 的資料匯出為 JSON 檔，包含個人檔案、設定、課程、出缺席、成績、作答與作業繳交。不含匿名作答、考卷題目、進行中的作答，以及密碼等登入資料。'**
  String get dataExportHint;

  /// No description provided for @usernameTitle.
  ///
  /// In zh, this message translates to:
  /// **'使用者名稱'**
  String get usernameTitle;

  /// No description provided for @usernameHelper.
  ///
  /// In zh, this message translates to:
  /// **'3–20 個字元，可使用英文小寫、數字與底線'**
  String get usernameHelper;

  /// No description provided for @usernameSaved.
  ///
  /// In zh, this message translates to:
  /// **'已更新使用者名稱'**
  String get usernameSaved;

  /// No description provided for @usernameLink.
  ///
  /// In zh, this message translates to:
  /// **'個人連結'**
  String get usernameLink;

  /// No description provided for @err_friends_errUserNotFound.
  ///
  /// In zh, this message translates to:
  /// **'找不到此使用者'**
  String get err_friends_errUserNotFound;

  /// No description provided for @err_friends_errRequestsClosed.
  ///
  /// In zh, this message translates to:
  /// **'此使用者僅接受當面掃碼加入'**
  String get err_friends_errRequestsClosed;

  /// No description provided for @err_friends_errPassInvalid.
  ///
  /// In zh, this message translates to:
  /// **'好友條碼無效'**
  String get err_friends_errPassInvalid;

  /// No description provided for @err_friends_errPassExpired.
  ///
  /// In zh, this message translates to:
  /// **'好友條碼已過期，請對方重新出示'**
  String get err_friends_errPassExpired;

  /// No description provided for @err_friends_errTimetableHidden.
  ///
  /// In zh, this message translates to:
  /// **'此好友的課表未公開'**
  String get err_friends_errTimetableHidden;

  /// No description provided for @err_users_errUsernameTaken.
  ///
  /// In zh, this message translates to:
  /// **'此使用者名稱已被使用。請改用其他名稱。'**
  String get err_users_errUsernameTaken;

  /// No description provided for @err_users_errSchoolManaged.
  ///
  /// In zh, this message translates to:
  /// **'你的學校由學校帳號決定，無法自行變更'**
  String get err_users_errSchoolManaged;

  /// No description provided for @err_users_errUsernameReserved.
  ///
  /// In zh, this message translates to:
  /// **'此使用者名稱無法使用。請改用其他名稱。'**
  String get err_users_errUsernameReserved;

  /// No description provided for @err_users_errAlreadyTeacher.
  ///
  /// In zh, this message translates to:
  /// **'你已經是教師帳號'**
  String get err_users_errAlreadyTeacher;

  /// No description provided for @err_users_errTeacherApplicationPending.
  ///
  /// In zh, this message translates to:
  /// **'你已有一筆審核中的教師申請，請等候結果或先撤回'**
  String get err_users_errTeacherApplicationPending;

  /// No description provided for @v_users_validation_usernameFormat.
  ///
  /// In zh, this message translates to:
  /// **'使用者名稱須為 3–20 個字元，僅能使用英文小寫、數字與底線'**
  String get v_users_validation_usernameFormat;

  /// No description provided for @v_users_validation_timetableVisibility.
  ///
  /// In zh, this message translates to:
  /// **'請選擇課表公開範圍'**
  String get v_users_validation_timetableVisibility;

  /// No description provided for @v_friends_validation_passFormat.
  ///
  /// In zh, this message translates to:
  /// **'好友條碼格式不符'**
  String get v_friends_validation_passFormat;

  /// No description provided for @v_friends_validation_usernameOrPass.
  ///
  /// In zh, this message translates to:
  /// **'請輸入使用者名稱或掃描好友條碼'**
  String get v_friends_validation_usernameOrPass;

  /// No description provided for @err_friends_errSelf.
  ///
  /// In zh, this message translates to:
  /// **'無法將自己加為好友'**
  String get err_friends_errSelf;

  /// No description provided for @err_friends_errAlreadyFriends.
  ///
  /// In zh, this message translates to:
  /// **'你們已是好友'**
  String get err_friends_errAlreadyFriends;

  /// No description provided for @err_friends_errTooMany.
  ///
  /// In zh, this message translates to:
  /// **'好友與邀請數量已達上限。請先移除好友或取消邀請。'**
  String get err_friends_errTooMany;

  /// No description provided for @err_friends_errNotFriends.
  ///
  /// In zh, this message translates to:
  /// **'你們尚未成為好友，無法查看課表'**
  String get err_friends_errNotFriends;

  /// No description provided for @ttPersonalAdd.
  ///
  /// In zh, this message translates to:
  /// **'自行新增課程'**
  String get ttPersonalAdd;

  /// No description provided for @ttPersonalEdit.
  ///
  /// In zh, this message translates to:
  /// **'編輯課程'**
  String get ttPersonalEdit;

  /// No description provided for @ttPersonalTitle.
  ///
  /// In zh, this message translates to:
  /// **'課程名稱'**
  String get ttPersonalTitle;

  /// No description provided for @ttPersonalWeekday.
  ///
  /// In zh, this message translates to:
  /// **'星期'**
  String get ttPersonalWeekday;

  /// No description provided for @ttPersonalFrom.
  ///
  /// In zh, this message translates to:
  /// **'從'**
  String get ttPersonalFrom;

  /// No description provided for @ttPersonalTo.
  ///
  /// In zh, this message translates to:
  /// **'到'**
  String get ttPersonalTo;

  /// No description provided for @ttPersonalLocation.
  ///
  /// In zh, this message translates to:
  /// **'教室（選填）'**
  String get ttPersonalLocation;

  /// No description provided for @ttPersonalTeacher.
  ///
  /// In zh, this message translates to:
  /// **'授課教師（選填）'**
  String get ttPersonalTeacher;

  /// No description provided for @ttPersonalDelete.
  ///
  /// In zh, this message translates to:
  /// **'刪除'**
  String get ttPersonalDelete;

  /// No description provided for @ttPersonalDeleteConfirm.
  ///
  /// In zh, this message translates to:
  /// **'刪除後 30 天內可從「已刪除與已修改的課程」還原。確定要從課表刪除「{title}」嗎？'**
  String ttPersonalDeleteConfirm(String title);

  /// No description provided for @v_timetable_validation_titleRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入課程名稱'**
  String get v_timetable_validation_titleRequired;

  /// No description provided for @v_timetable_validation_titleTooLong.
  ///
  /// In zh, this message translates to:
  /// **'課程名稱最多 100 字'**
  String get v_timetable_validation_titleTooLong;

  /// No description provided for @v_timetable_validation_teacherTooLong.
  ///
  /// In zh, this message translates to:
  /// **'教師名稱最多 50 字'**
  String get v_timetable_validation_teacherTooLong;

  /// No description provided for @v_timetable_validation_periodRange.
  ///
  /// In zh, this message translates to:
  /// **'節次超出你的節次表'**
  String get v_timetable_validation_periodRange;

  /// No description provided for @v_timetable_validation_tooMany.
  ///
  /// In zh, this message translates to:
  /// **'自行新增的課程最多 40 筆'**
  String get v_timetable_validation_tooMany;

  /// No description provided for @timetableEmptyStaff.
  ///
  /// In zh, this message translates to:
  /// **'尚無上課時間。在課程的「設定」新增上課時間後，將顯示於此。'**
  String get timetableEmptyStaff;

  /// No description provided for @timetableEmptyStudent.
  ///
  /// In zh, this message translates to:
  /// **'你的課程尚未設定上課時間'**
  String get timetableEmptyStudent;

  /// No description provided for @timetableTerm.
  ///
  /// In zh, this message translates to:
  /// **'課表學期'**
  String get timetableTerm;

  /// No description provided for @timetableThisTerm.
  ///
  /// In zh, this message translates to:
  /// **'本學期'**
  String get timetableThisTerm;

  /// No description provided for @timetableEarlierTerms.
  ///
  /// In zh, this message translates to:
  /// **'以前的學期'**
  String get timetableEarlierTerms;

  /// No description provided for @timetableNextNotice.
  ///
  /// In zh, this message translates to:
  /// **'下學期 {term} 的課表'**
  String timetableNextNotice(String term);

  /// No description provided for @timetableTermEmpty.
  ///
  /// In zh, this message translates to:
  /// **'這個學期的課程沒有上課時間'**
  String get timetableTermEmpty;

  /// No description provided for @timetableEarlierEmpty.
  ///
  /// In zh, this message translates to:
  /// **'以前的學期沒有課程'**
  String get timetableEarlierEmpty;

  /// No description provided for @timetableDayEmpty.
  ///
  /// In zh, this message translates to:
  /// **'當天沒有課程'**
  String get timetableDayEmpty;

  /// No description provided for @meetingsTitle.
  ///
  /// In zh, this message translates to:
  /// **'上課時間'**
  String get meetingsTitle;

  /// No description provided for @meetingsHint.
  ///
  /// In zh, this message translates to:
  /// **'以節次設定，時間依本課程的節次表（台北時間）；學生會在課表與首頁看到。'**
  String get meetingsHint;

  /// No description provided for @meetingsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚未設定上課時間'**
  String get meetingsEmpty;

  /// No description provided for @meetingsAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增時段'**
  String get meetingsAdd;

  /// No description provided for @meetingsSave.
  ///
  /// In zh, this message translates to:
  /// **'儲存上課時間'**
  String get meetingsSave;

  /// No description provided for @meetingsSaved.
  ///
  /// In zh, this message translates to:
  /// **'已儲存上課時間'**
  String get meetingsSaved;

  /// No description provided for @meetingsStale.
  ///
  /// In zh, this message translates to:
  /// **'上課時間已由他人更新。直接儲存將覆蓋對方的修改。'**
  String get meetingsStale;

  /// No description provided for @meetingsStaleReload.
  ///
  /// In zh, this message translates to:
  /// **'載入最新版本並捨棄我的修改'**
  String get meetingsStaleReload;

  /// No description provided for @liveListUpdated.
  ///
  /// In zh, this message translates to:
  /// **'清單已更新'**
  String get liveListUpdated;

  /// No description provided for @meetingLocation.
  ///
  /// In zh, this message translates to:
  /// **'地點（選填）'**
  String get meetingLocation;

  /// No description provided for @meetingRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除時段'**
  String get meetingRemove;

  /// No description provided for @meetingsMax.
  ///
  /// In zh, this message translates to:
  /// **'最多 {n} 個時段'**
  String meetingsMax(int n);

  /// No description provided for @close.
  ///
  /// In zh, this message translates to:
  /// **'關閉'**
  String get close;

  /// No description provided for @v_courses_validation_meetingLocationTooLong.
  ///
  /// In zh, this message translates to:
  /// **'地點最多 50 字'**
  String get v_courses_validation_meetingLocationTooLong;

  /// No description provided for @v_courses_validation_meetingWeekday.
  ///
  /// In zh, this message translates to:
  /// **'星期不正確'**
  String get v_courses_validation_meetingWeekday;

  /// No description provided for @v_courses_validation_meetingsOverlap.
  ///
  /// In zh, this message translates to:
  /// **'與同一天的其他時段重疊'**
  String get v_courses_validation_meetingsOverlap;

  /// No description provided for @v_courses_validation_meetingsTooMany.
  ///
  /// In zh, this message translates to:
  /// **'上課時段數量超過上限'**
  String get v_courses_validation_meetingsTooMany;

  /// No description provided for @timetableShowDay.
  ///
  /// In zh, this message translates to:
  /// **'顯示單日'**
  String get timetableShowDay;

  /// No description provided for @timetableShowWeek.
  ///
  /// In zh, this message translates to:
  /// **'顯示整週'**
  String get timetableShowWeek;

  /// No description provided for @timetableOpenCourse.
  ///
  /// In zh, this message translates to:
  /// **'進入課程'**
  String get timetableOpenCourse;

  /// No description provided for @timetableInstructor.
  ///
  /// In zh, this message translates to:
  /// **'教師'**
  String get timetableInstructor;

  /// No description provided for @courseInstructor.
  ///
  /// In zh, this message translates to:
  /// **'教師'**
  String get courseInstructor;

  /// No description provided for @periodNth.
  ///
  /// In zh, this message translates to:
  /// **'第{label}節'**
  String periodNth(String label);

  /// No description provided for @periodRangeNth.
  ///
  /// In zh, this message translates to:
  /// **'第{from}–{to}節'**
  String periodRangeNth(String from, String to);

  /// No description provided for @periodSourceCourse.
  ///
  /// In zh, this message translates to:
  /// **'本課程自訂'**
  String get periodSourceCourse;

  /// No description provided for @periodSourceUser.
  ///
  /// In zh, this message translates to:
  /// **'個人自訂'**
  String get periodSourceUser;

  /// No description provided for @periodSourceSchool.
  ///
  /// In zh, this message translates to:
  /// **'學校預設'**
  String get periodSourceSchool;

  /// No description provided for @periodSourceBuiltin.
  ///
  /// In zh, this message translates to:
  /// **'內建'**
  String get periodSourceBuiltin;

  /// No description provided for @periodsTitle.
  ///
  /// In zh, this message translates to:
  /// **'節次表'**
  String get periodsTitle;

  /// No description provided for @periodsSource.
  ///
  /// In zh, this message translates to:
  /// **'來源：{source}'**
  String periodsSource(String source);

  /// No description provided for @periodsSummary.
  ///
  /// In zh, this message translates to:
  /// **'共 {n} 節，{from}–{to}'**
  String periodsSummary(int n, String from, String to);

  /// No description provided for @periodEditorHint.
  ///
  /// In zh, this message translates to:
  /// **'名稱可用數字或字母（例如 1–10、A–D），最多 {n} 字。時間以台北時間（UTC+8）為準，節次需依序排列且不可重疊（可相連）。'**
  String periodEditorHint(int n);

  /// No description provided for @periodLabel.
  ///
  /// In zh, this message translates to:
  /// **'名稱'**
  String get periodLabel;

  /// No description provided for @periodStart.
  ///
  /// In zh, this message translates to:
  /// **'開始'**
  String get periodStart;

  /// No description provided for @periodEnd.
  ///
  /// In zh, this message translates to:
  /// **'結束'**
  String get periodEnd;

  /// No description provided for @periodAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增節次'**
  String get periodAdd;

  /// No description provided for @periodRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除此節'**
  String get periodRemove;

  /// No description provided for @periodsMax.
  ///
  /// In zh, this message translates to:
  /// **'最多 {n} 節'**
  String periodsMax(int n);

  /// No description provided for @periodsFromMine.
  ///
  /// In zh, this message translates to:
  /// **'從我的節次表帶入'**
  String get periodsFromMine;

  /// No description provided for @periodsFromSchool.
  ///
  /// In zh, this message translates to:
  /// **'從學校預設帶入'**
  String get periodsFromSchool;

  /// No description provided for @periodsSaved.
  ///
  /// In zh, this message translates to:
  /// **'已儲存節次表'**
  String get periodsSaved;

  /// No description provided for @coursePeriodsHint.
  ///
  /// In zh, this message translates to:
  /// **'上課時間以節次記錄；修改節次表後，所有上課時間都會依新的節次時間顯示。'**
  String get coursePeriodsHint;

  /// No description provided for @coursePeriodsCustomize.
  ///
  /// In zh, this message translates to:
  /// **'自訂本課程節次'**
  String get coursePeriodsCustomize;

  /// No description provided for @coursePeriodsEditTitle.
  ///
  /// In zh, this message translates to:
  /// **'本課程節次表'**
  String get coursePeriodsEditTitle;

  /// No description provided for @coursePeriodsReset.
  ///
  /// In zh, this message translates to:
  /// **'改回學校預設'**
  String get coursePeriodsReset;

  /// No description provided for @coursePeriodsResetConfirm.
  ///
  /// In zh, this message translates to:
  /// **'本課程將改用學校預設節次表，上課時間會依預設的節次時間顯示。確定要改回學校預設嗎？'**
  String get coursePeriodsResetConfirm;

  /// No description provided for @coursePeriodsResetRefused.
  ///
  /// In zh, this message translates to:
  /// **'學校預設的節次比本課程的上課時間少。請先到「上課時間」調整，再改回學校預設。'**
  String get coursePeriodsResetRefused;

  /// No description provided for @coursePeriodsFitTitle.
  ///
  /// In zh, this message translates to:
  /// **'有上課時間超出新的節次表'**
  String get coursePeriodsFitTitle;

  /// No description provided for @coursePeriodsFitBody.
  ///
  /// In zh, this message translates to:
  /// **'新的節次表只有 {n} 節，儲存時會一併調整這些上課時間：'**
  String coursePeriodsFitBody(int n);

  /// No description provided for @coursePeriodsFitRemove.
  ///
  /// In zh, this message translates to:
  /// **'{meeting}：移除'**
  String coursePeriodsFitRemove(String meeting);

  /// No description provided for @coursePeriodsFitTrim.
  ///
  /// In zh, this message translates to:
  /// **'{meeting}：改到{to}結束'**
  String coursePeriodsFitTrim(String meeting, String to);

  /// No description provided for @coursePeriodsFitHint.
  ///
  /// In zh, this message translates to:
  /// **'若不採用此調整，請取消，並先至「上課時間」修改後再儲存節次表。'**
  String get coursePeriodsFitHint;

  /// No description provided for @coursePeriodsFitSave.
  ///
  /// In zh, this message translates to:
  /// **'調整並儲存'**
  String get coursePeriodsFitSave;

  /// No description provided for @myPeriodsTitle.
  ///
  /// In zh, this message translates to:
  /// **'我的節次表'**
  String get myPeriodsTitle;

  /// No description provided for @myPeriodsNote.
  ///
  /// In zh, this message translates to:
  /// **'僅影響個人課表的節次與時間，不會變更任何課程的上課時間。設定課程節次時，可帶入此表作為範本。'**
  String get myPeriodsNote;

  /// No description provided for @myPeriodsCustomize.
  ///
  /// In zh, this message translates to:
  /// **'自訂節次'**
  String get myPeriodsCustomize;

  /// No description provided for @myPeriodsReset.
  ///
  /// In zh, this message translates to:
  /// **'改回學校預設'**
  String get myPeriodsReset;

  /// No description provided for @myPeriodsResetConfirm.
  ///
  /// In zh, this message translates to:
  /// **'個人課表將改用學校預設節次表。確定要變更嗎？'**
  String get myPeriodsResetConfirm;

  /// No description provided for @meetingFrom.
  ///
  /// In zh, this message translates to:
  /// **'開始節次'**
  String get meetingFrom;

  /// No description provided for @meetingTo.
  ///
  /// In zh, this message translates to:
  /// **'結束節次'**
  String get meetingTo;

  /// No description provided for @meetingSummary.
  ///
  /// In zh, this message translates to:
  /// **'{day} {periods}（{times}）'**
  String meetingSummary(String day, String periods, String times);

  /// No description provided for @timetableCourseOwnTimes.
  ///
  /// In zh, this message translates to:
  /// **'本課程使用自訂的節次時間，與你的節次表不同。'**
  String get timetableCourseOwnTimes;

  /// No description provided for @v_periods_validation_required.
  ///
  /// In zh, this message translates to:
  /// **'至少需要一節'**
  String get v_periods_validation_required;

  /// No description provided for @v_periods_validation_tooMany.
  ///
  /// In zh, this message translates to:
  /// **'節次數量超過上限'**
  String get v_periods_validation_tooMany;

  /// No description provided for @v_periods_validation_labelRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入名稱'**
  String get v_periods_validation_labelRequired;

  /// No description provided for @v_periods_validation_labelTooLong.
  ///
  /// In zh, this message translates to:
  /// **'名稱過長，請縮短名稱'**
  String get v_periods_validation_labelTooLong;

  /// No description provided for @v_periods_validation_labelDuplicate.
  ///
  /// In zh, this message translates to:
  /// **'名稱重複'**
  String get v_periods_validation_labelDuplicate;

  /// No description provided for @v_periods_validation_codeFormat.
  ///
  /// In zh, this message translates to:
  /// **'節次代碼須為 1 至 16 字'**
  String get v_periods_validation_codeFormat;

  /// No description provided for @v_periods_validation_codeDuplicate.
  ///
  /// In zh, this message translates to:
  /// **'節次代碼不可重複'**
  String get v_periods_validation_codeDuplicate;

  /// No description provided for @v_periods_validation_timeFormat.
  ///
  /// In zh, this message translates to:
  /// **'時間格式為 HH:MM'**
  String get v_periods_validation_timeFormat;

  /// No description provided for @v_periods_validation_endBeforeStart.
  ///
  /// In zh, this message translates to:
  /// **'結束時間需晚於開始時間'**
  String get v_periods_validation_endBeforeStart;

  /// No description provided for @v_periods_validation_overlap.
  ///
  /// In zh, this message translates to:
  /// **'與上一節重疊或順序錯誤'**
  String get v_periods_validation_overlap;

  /// No description provided for @v_courses_validation_meetingPeriodRange.
  ///
  /// In zh, this message translates to:
  /// **'節次超出本課程的節次表'**
  String get v_courses_validation_meetingPeriodRange;

  /// No description provided for @v_courses_validation_meetingPeriodOrder.
  ///
  /// In zh, this message translates to:
  /// **'結束節次不可早於開始節次'**
  String get v_courses_validation_meetingPeriodOrder;

  /// No description provided for @v_courses_validation_periodsMeetingOutOfRange.
  ///
  /// In zh, this message translates to:
  /// **'有上課時間不在新的節次表中，請先調整上課時間'**
  String get v_courses_validation_periodsMeetingOutOfRange;

  /// No description provided for @homeGreetingMorning.
  ///
  /// In zh, this message translates to:
  /// **'早安'**
  String get homeGreetingMorning;

  /// No description provided for @homeGreetingAfternoon.
  ///
  /// In zh, this message translates to:
  /// **'午安'**
  String get homeGreetingAfternoon;

  /// No description provided for @homeGreetingEvening.
  ///
  /// In zh, this message translates to:
  /// **'晚安'**
  String get homeGreetingEvening;

  /// No description provided for @homeGreetingNamed.
  ///
  /// In zh, this message translates to:
  /// **'{greeting}，{name}'**
  String homeGreetingNamed(String greeting, String name);

  /// No description provided for @homeDate.
  ///
  /// In zh, this message translates to:
  /// **'{month}月{day}日 {weekday}'**
  String homeDate(int month, int day, String weekday);

  /// No description provided for @homeSummaryLive.
  ///
  /// In zh, this message translates to:
  /// **'{n} 項進行中'**
  String homeSummaryLive(int n);

  /// No description provided for @homeSummaryClasses.
  ///
  /// In zh, this message translates to:
  /// **'{n} 堂課'**
  String homeSummaryClasses(int n);

  /// No description provided for @homeSummaryTodo.
  ///
  /// In zh, this message translates to:
  /// **'{n} 項待辦'**
  String homeSummaryTodo(int n);

  /// No description provided for @homeSummaryUnread.
  ///
  /// In zh, this message translates to:
  /// **'{n} 則未讀公告'**
  String homeSummaryUnread(int n);

  /// No description provided for @homeActionCheckIn.
  ///
  /// In zh, this message translates to:
  /// **'簽到'**
  String get homeActionCheckIn;

  /// No description provided for @homeActionAnswer.
  ///
  /// In zh, this message translates to:
  /// **'作答'**
  String get homeActionAnswer;

  /// No description provided for @homeActionView.
  ///
  /// In zh, this message translates to:
  /// **'查看'**
  String get homeActionView;

  /// No description provided for @homeActionConsole.
  ///
  /// In zh, this message translates to:
  /// **'開啟作答畫面'**
  String get homeActionConsole;

  /// No description provided for @homeTimeLeft.
  ///
  /// In zh, this message translates to:
  /// **'剩餘時間 {time}'**
  String homeTimeLeft(String time);

  /// No description provided for @homeOpenNoTimer.
  ///
  /// In zh, this message translates to:
  /// **'開放中'**
  String get homeOpenNoTimer;

  /// No description provided for @homeClassStartsInBig.
  ///
  /// In zh, this message translates to:
  /// **'{n} 分鐘後'**
  String homeClassStartsInBig(int n);

  /// No description provided for @homeHeadline.
  ///
  /// In zh, this message translates to:
  /// **'今天'**
  String get homeHeadline;

  /// No description provided for @homeClassEndsIn.
  ///
  /// In zh, this message translates to:
  /// **'剩餘 {n} 分鐘'**
  String homeClassEndsIn(int n);

  /// No description provided for @homeClassFinished.
  ///
  /// In zh, this message translates to:
  /// **'已結束'**
  String get homeClassFinished;

  /// No description provided for @homeOpenTimetable.
  ///
  /// In zh, this message translates to:
  /// **'查看課表'**
  String get homeOpenTimetable;

  /// No description provided for @homeAllClearTitle.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有待處理事項'**
  String get homeAllClearTitle;

  /// No description provided for @homeRelJustNow.
  ///
  /// In zh, this message translates to:
  /// **'剛剛'**
  String get homeRelJustNow;

  /// No description provided for @homeRelMinutes.
  ///
  /// In zh, this message translates to:
  /// **'{n} 分鐘前'**
  String homeRelMinutes(int n);

  /// No description provided for @homeRelHours.
  ///
  /// In zh, this message translates to:
  /// **'{n} 小時前'**
  String homeRelHours(int n);

  /// No description provided for @homeRelYesterday.
  ///
  /// In zh, this message translates to:
  /// **'昨天'**
  String get homeRelYesterday;

  /// No description provided for @homeRelDays.
  ///
  /// In zh, this message translates to:
  /// **'{n} 天前'**
  String homeRelDays(int n);

  /// No description provided for @homeMarkAllRead.
  ///
  /// In zh, this message translates to:
  /// **'全部標為已讀'**
  String get homeMarkAllRead;

  /// No description provided for @homeSectionCount.
  ///
  /// In zh, this message translates to:
  /// **'{n} 項'**
  String homeSectionCount(int n);

  /// No description provided for @attShowOnHome.
  ///
  /// In zh, this message translates to:
  /// **'顯示在學生首頁'**
  String get attShowOnHome;

  /// No description provided for @attShowOnHomeHint.
  ///
  /// In zh, this message translates to:
  /// **'關閉後，學生需進入課程才能看到本次點名'**
  String get attShowOnHomeHint;

  /// No description provided for @v_attendance_validation_revRequired.
  ///
  /// In zh, this message translates to:
  /// **'缺少版本資訊，請重新整理後再試'**
  String get v_attendance_validation_revRequired;

  /// No description provided for @err_courses_errArchived.
  ///
  /// In zh, this message translates to:
  /// **'課程已封存，無法進行此操作'**
  String get err_courses_errArchived;

  /// No description provided for @err_courses_errOwnerDeleted.
  ///
  /// In zh, this message translates to:
  /// **'主授教師已刪除帳號，需由平台管理員指派新教師後才能解除封存'**
  String get err_courses_errOwnerDeleted;

  /// No description provided for @err_courses_errOwnerActive.
  ///
  /// In zh, this message translates to:
  /// **'這門課程的主授教師仍在，不需要指派'**
  String get err_courses_errOwnerActive;

  /// No description provided for @archivedCoursesTitle.
  ///
  /// In zh, this message translates to:
  /// **'封存的課程'**
  String get archivedCoursesTitle;

  /// No description provided for @archivedCoursesEmpty.
  ///
  /// In zh, this message translates to:
  /// **'沒有封存的課程'**
  String get archivedCoursesEmpty;

  /// No description provided for @courseArchivedOn.
  ///
  /// In zh, this message translates to:
  /// **'封存於 {date}'**
  String courseArchivedOn(String date);

  /// No description provided for @courseArchive.
  ///
  /// In zh, this message translates to:
  /// **'封存課程'**
  String get courseArchive;

  /// No description provided for @courseArchiveHint.
  ///
  /// In zh, this message translates to:
  /// **'封存後，課程將移至「封存的課程」並轉為唯讀，紀錄仍可查看，並可隨時取消封存。'**
  String get courseArchiveHint;

  /// No description provided for @courseArchiveOwnerOnly.
  ///
  /// In zh, this message translates to:
  /// **'僅主授教師可封存課程'**
  String get courseArchiveOwnerOnly;

  /// No description provided for @courseArchiveConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'封存「{title}」？'**
  String courseArchiveConfirmTitle(String title);

  /// No description provided for @courseArchiveConfirm.
  ///
  /// In zh, this message translates to:
  /// **'課程將移至「封存的課程」並轉為唯讀，無法點名、出題、新增作業或公告，學生也無法使用加課碼加入。既有紀錄仍可查看與匯出，並可隨時取消封存。'**
  String get courseArchiveConfirm;

  /// No description provided for @courseLeave.
  ///
  /// In zh, this message translates to:
  /// **'退出課程'**
  String get courseLeave;

  /// No description provided for @courseLeaveConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'退出「{title}」？'**
  String courseLeaveConfirmTitle(String title);

  /// No description provided for @courseLeaveConfirm.
  ///
  /// In zh, this message translates to:
  /// **'退出後本課程將從你的課程列表移除，作答與出缺席紀錄仍保留在課程中。之後可使用加課碼重新加入。'**
  String get courseLeaveConfirm;

  /// No description provided for @courseLeft.
  ///
  /// In zh, this message translates to:
  /// **'已退出課程'**
  String get courseLeft;

  /// No description provided for @courseArchived.
  ///
  /// In zh, this message translates to:
  /// **'已封存課程'**
  String get courseArchived;

  /// No description provided for @courseUnarchive.
  ///
  /// In zh, this message translates to:
  /// **'取消封存'**
  String get courseUnarchive;

  /// No description provided for @courseUnarchiveHint.
  ///
  /// In zh, this message translates to:
  /// **'這門課程已封存，目前為唯讀。取消封存後即可恢復正常使用。'**
  String get courseUnarchiveHint;

  /// No description provided for @courseUnarchiveConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'取消封存「{title}」？'**
  String courseUnarchiveConfirmTitle(String title);

  /// No description provided for @courseUnarchiveConfirm.
  ///
  /// In zh, this message translates to:
  /// **'課程將移回「我的課程」，並恢復點名、出題與新增內容的功能。'**
  String get courseUnarchiveConfirm;

  /// No description provided for @courseUnarchived.
  ///
  /// In zh, this message translates to:
  /// **'已取消封存'**
  String get courseUnarchived;

  /// No description provided for @courseArchivedBanner.
  ///
  /// In zh, this message translates to:
  /// **'此課程已封存，僅供檢視'**
  String get courseArchivedBanner;

  /// No description provided for @schoolTitle.
  ///
  /// In zh, this message translates to:
  /// **'學校'**
  String get schoolTitle;

  /// No description provided for @schoolNote.
  ///
  /// In zh, this message translates to:
  /// **'未自訂節次時，個人課表使用所選學校的節次表；課程則使用授課教師所屬學校的節次表。此欄位為選填。'**
  String get schoolNote;

  /// No description provided for @schoolNone.
  ///
  /// In zh, this message translates to:
  /// **'未選擇'**
  String get schoolNone;

  /// No description provided for @schoolSaved.
  ///
  /// In zh, this message translates to:
  /// **'已更新學校'**
  String get schoolSaved;

  /// No description provided for @schoolPickerTitle.
  ///
  /// In zh, this message translates to:
  /// **'選擇學校'**
  String get schoolPickerTitle;

  /// No description provided for @schoolPickerNone.
  ///
  /// In zh, this message translates to:
  /// **'不選擇'**
  String get schoolPickerNone;

  /// No description provided for @schoolSearch.
  ///
  /// In zh, this message translates to:
  /// **'搜尋學校'**
  String get schoolSearch;

  /// No description provided for @schoolsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有可選的學校'**
  String get schoolsEmpty;

  /// No description provided for @orDivider.
  ///
  /// In zh, this message translates to:
  /// **'或'**
  String get orDivider;

  /// No description provided for @appleSignIn.
  ///
  /// In zh, this message translates to:
  /// **'使用 Apple 登入'**
  String get appleSignIn;

  /// No description provided for @schoolAccountSignIn.
  ///
  /// In zh, this message translates to:
  /// **'使用{school}帳號登入'**
  String schoolAccountSignIn(String school);

  /// No description provided for @googleSignIn.
  ///
  /// In zh, this message translates to:
  /// **'使用 Google 登入'**
  String get googleSignIn;

  /// No description provided for @googleUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'無法載入 Google 登入，請改用其他登入方式。'**
  String get googleUnavailable;

  /// No description provided for @err_auth_errGoogleNotConfigured.
  ///
  /// In zh, this message translates to:
  /// **'Google 登入目前無法使用，請改用 CycleUni 帳號'**
  String get err_auth_errGoogleNotConfigured;

  /// No description provided for @err_auth_errGoogleTokenInvalid.
  ///
  /// In zh, this message translates to:
  /// **'Google 登入驗證失敗，請再試一次'**
  String get err_auth_errGoogleTokenInvalid;

  /// No description provided for @err_auth_errGoogleEmailUnverified.
  ///
  /// In zh, this message translates to:
  /// **'此 Google 帳號的 Email 尚未驗證。請先完成驗證，或改用其他登入方式。'**
  String get err_auth_errGoogleEmailUnverified;

  /// No description provided for @err_auth_errEmailNotVerified.
  ///
  /// In zh, this message translates to:
  /// **'請先開啟 CycleUni 寄送的確認信以完成 Email 驗證；亦可透過「忘記密碼」重設密碼完成驗證'**
  String get err_auth_errEmailNotVerified;

  /// No description provided for @err_auth_errSignInCodeInvalid.
  ///
  /// In zh, this message translates to:
  /// **'這次登入已失效，請重新登入'**
  String get err_auth_errSignInCodeInvalid;

  /// No description provided for @err_auth_errGoogleAccountMismatch.
  ///
  /// In zh, this message translates to:
  /// **'此 Email 的帳號已連結另一個 Google 帳號'**
  String get err_auth_errGoogleAccountMismatch;

  /// No description provided for @err_auth_errGoogleNoAccount.
  ///
  /// In zh, this message translates to:
  /// **'找不到這個 Google 帳號 Email 對應的帳號'**
  String get err_auth_errGoogleNoAccount;

  /// No description provided for @err_auth_errNoPassword.
  ///
  /// In zh, this message translates to:
  /// **'此帳號尚未設定密碼。請使用其他登入方式，或透過「忘記密碼」設定密碼。'**
  String get err_auth_errNoPassword;

  /// No description provided for @reauthTitle.
  ///
  /// In zh, this message translates to:
  /// **'確認身分'**
  String get reauthTitle;

  /// No description provided for @reauthIntro.
  ///
  /// In zh, this message translates to:
  /// **'此操作需要再次確認身分。驗證完成後，將繼續剛才的操作。'**
  String get reauthIntro;

  /// No description provided for @accountWindowBlocked.
  ///
  /// In zh, this message translates to:
  /// **'瀏覽器已封鎖登入視窗。請允許本站開啟彈出式視窗，再試一次。'**
  String get accountWindowBlocked;

  /// No description provided for @accountWindowDone.
  ///
  /// In zh, this message translates to:
  /// **'你可以關閉此視窗。'**
  String get accountWindowDone;

  /// No description provided for @reauthSchoolPassword.
  ///
  /// In zh, this message translates to:
  /// **'學校密碼'**
  String get reauthSchoolPassword;

  /// No description provided for @reauthConfirm.
  ///
  /// In zh, this message translates to:
  /// **'驗證'**
  String get reauthConfirm;

  /// No description provided for @reauthNoMethod.
  ///
  /// In zh, this message translates to:
  /// **'此裝置無法使用本帳號的登入方式驗證，請登出後重新登入。'**
  String get reauthNoMethod;

  /// No description provided for @err_auth_errReauthWrongAccount.
  ///
  /// In zh, this message translates to:
  /// **'此帳號不是目前登入的帳號，請使用本帳號綁定的登入方式'**
  String get err_auth_errReauthWrongAccount;

  /// No description provided for @registerLink.
  ///
  /// In zh, this message translates to:
  /// **'建立 CycleUni 帳號'**
  String get registerLink;

  /// No description provided for @linkOpenFailed.
  ///
  /// In zh, this message translates to:
  /// **'無法開啟網頁。請檢查網路連線後再試一次。'**
  String get linkOpenFailed;

  /// No description provided for @accountSignInTitle.
  ///
  /// In zh, this message translates to:
  /// **'使用 CycleUni 帳號登入'**
  String get accountSignInTitle;

  /// No description provided for @accountCenterTitle.
  ///
  /// In zh, this message translates to:
  /// **'CycleUni 帳號'**
  String get accountCenterTitle;

  /// No description provided for @accountCenterIntro.
  ///
  /// In zh, this message translates to:
  /// **'密碼、Email、登入方式與登入裝置都在 CycleUni 帳號中心管理。'**
  String get accountCenterIntro;

  /// No description provided for @accountCenterManage.
  ///
  /// In zh, this message translates to:
  /// **'開啟帳號中心'**
  String get accountCenterManage;

  /// No description provided for @accountCenterDeleteHint.
  ///
  /// In zh, this message translates to:
  /// **'在 CycleUni 帳號中心刪除帳號時，各服務中的個人資料將一併移除，你主授的課程也會封存。'**
  String get accountCenterDeleteHint;

  /// No description provided for @usernameFirstHint.
  ///
  /// In zh, this message translates to:
  /// **'僅能在此設定一次。'**
  String get usernameFirstHint;

  /// No description provided for @profileNamesInAccountCenter.
  ///
  /// In zh, this message translates to:
  /// **'姓名和使用者名稱請至 CycleUni 帳號中心修改。'**
  String get profileNamesInAccountCenter;

  /// No description provided for @profileNameInAccountCenter.
  ///
  /// In zh, this message translates to:
  /// **'姓名請至 CycleUni 帳號中心修改。'**
  String get profileNameInAccountCenter;

  /// No description provided for @err_auth_errManagedByAccountCenter.
  ///
  /// In zh, this message translates to:
  /// **'請到 CycleUni 帳號中心進行這項操作'**
  String get err_auth_errManagedByAccountCenter;

  /// No description provided for @pulseButton.
  ///
  /// In zh, this message translates to:
  /// **'30 秒理解度調查'**
  String get pulseButton;

  /// No description provided for @pulseCollecting.
  ///
  /// In zh, this message translates to:
  /// **'{n} 人已回答'**
  String pulseCollecting(int n);

  /// No description provided for @pulseEndNow.
  ///
  /// In zh, this message translates to:
  /// **'立即結束'**
  String get pulseEndNow;

  /// No description provided for @pulseStudentTitle.
  ///
  /// In zh, this message translates to:
  /// **'教師即時回饋（匿名）'**
  String get pulseStudentTitle;

  /// No description provided for @pulseAxisUnderstanding.
  ///
  /// In zh, this message translates to:
  /// **'理解'**
  String get pulseAxisUnderstanding;

  /// No description provided for @pulseAxisPace.
  ///
  /// In zh, this message translates to:
  /// **'節奏'**
  String get pulseAxisPace;

  /// No description provided for @pulseAxisVolume.
  ///
  /// In zh, this message translates to:
  /// **'音量'**
  String get pulseAxisVolume;

  /// No description provided for @pulseClear.
  ///
  /// In zh, this message translates to:
  /// **'理解'**
  String get pulseClear;

  /// No description provided for @pulsePartly.
  ///
  /// In zh, this message translates to:
  /// **'部分理解'**
  String get pulsePartly;

  /// No description provided for @pulseLost.
  ///
  /// In zh, this message translates to:
  /// **'不理解'**
  String get pulseLost;

  /// No description provided for @pulseSlow.
  ///
  /// In zh, this message translates to:
  /// **'太慢'**
  String get pulseSlow;

  /// No description provided for @pulseOk.
  ///
  /// In zh, this message translates to:
  /// **'剛好'**
  String get pulseOk;

  /// No description provided for @pulseFast.
  ///
  /// In zh, this message translates to:
  /// **'太快'**
  String get pulseFast;

  /// No description provided for @pulseQuiet.
  ///
  /// In zh, this message translates to:
  /// **'太小聲'**
  String get pulseQuiet;

  /// No description provided for @pulseLoud.
  ///
  /// In zh, this message translates to:
  /// **'太大聲'**
  String get pulseLoud;

  /// No description provided for @pulseSent.
  ///
  /// In zh, this message translates to:
  /// **'已送出'**
  String get pulseSent;

  /// No description provided for @pulseAlertReteach.
  ///
  /// In zh, this message translates to:
  /// **'{percent}% 學生表示不理解：建議以其他方式重新說明'**
  String pulseAlertReteach(int percent);

  /// No description provided for @pulseAlertSlowDown.
  ///
  /// In zh, this message translates to:
  /// **'{percent}% 學生認為進度太快：建議放慢進度'**
  String pulseAlertSlowDown(int percent);

  /// No description provided for @pulseAlertSpeedUp.
  ///
  /// In zh, this message translates to:
  /// **'{percent}% 學生認為進度太慢：可適度加快進度'**
  String pulseAlertSpeedUp(int percent);

  /// No description provided for @pulseAlertLouder.
  ///
  /// In zh, this message translates to:
  /// **'{percent}% 學生表示聽不清楚：建議提高音量'**
  String pulseAlertLouder(int percent);

  /// No description provided for @pulseAlertQuieter.
  ///
  /// In zh, this message translates to:
  /// **'{percent}% 學生認為音量過大：建議降低音量'**
  String pulseAlertQuieter(int percent);

  /// No description provided for @pulseAllFine.
  ///
  /// In zh, this message translates to:
  /// **'多數學生可跟上進度，可維持目前步調'**
  String get pulseAllFine;

  /// No description provided for @pulseTooFew.
  ///
  /// In zh, this message translates to:
  /// **'僅 {n} 人回答，人數不足，不顯示比例'**
  String pulseTooFew(int n);

  /// No description provided for @pulseResultCount.
  ///
  /// In zh, this message translates to:
  /// **'上一次即時回饋 · {n} 人回答'**
  String pulseResultCount(int n);

  /// No description provided for @pulseTrend.
  ///
  /// In zh, this message translates to:
  /// **'不理解比例：{values}'**
  String pulseTrend(String values);

  /// No description provided for @pulseHide.
  ///
  /// In zh, this message translates to:
  /// **'收起'**
  String get pulseHide;

  /// No description provided for @err_feedback_errPulseOver.
  ///
  /// In zh, this message translates to:
  /// **'這次即時回饋已經結束'**
  String get err_feedback_errPulseOver;

  /// No description provided for @decisionThresholds.
  ///
  /// In zh, this message translates to:
  /// **'閾值 {version}'**
  String decisionThresholds(String version);

  /// No description provided for @decisionAsk.
  ///
  /// In zh, this message translates to:
  /// **'結束作答並查看建議'**
  String get decisionAsk;

  /// No description provided for @decisionAskClosed.
  ///
  /// In zh, this message translates to:
  /// **'查看建議'**
  String get decisionAskClosed;

  /// No description provided for @decisionRecAdvance.
  ///
  /// In zh, this message translates to:
  /// **'建議：公布答案並繼續授課'**
  String get decisionRecAdvance;

  /// No description provided for @decisionRecDiscuss.
  ///
  /// In zh, this message translates to:
  /// **'建議：全班討論後再次作答'**
  String get decisionRecDiscuss;

  /// No description provided for @decisionRecReteach.
  ///
  /// In zh, this message translates to:
  /// **'建議：重新說明後，再進行驗證題作答'**
  String get decisionRecReteach;

  /// No description provided for @decisionRecNone.
  ///
  /// In zh, this message translates to:
  /// **'作答人數不足，無法提供建議'**
  String get decisionRecNone;

  /// No description provided for @decisionWhyAdvance.
  ///
  /// In zh, this message translates to:
  /// **'答對率 {p}%，高於 70%。'**
  String decisionWhyAdvance(int p);

  /// No description provided for @decisionWhyDiscuss.
  ///
  /// In zh, this message translates to:
  /// **'答對率 {p}%，介於 35%–70%，最適合進行討論。'**
  String decisionWhyDiscuss(int p);

  /// No description provided for @decisionWhyReteach.
  ///
  /// In zh, this message translates to:
  /// **'答對率 {p}%，低於 35%，同儕討論的成效有限。'**
  String decisionWhyReteach(int p);

  /// No description provided for @decisionWhyFew.
  ///
  /// In zh, this message translates to:
  /// **'{joined} 人中僅 {answered} 人作答，請先確認網路連線與參與情況。'**
  String decisionWhyFew(int answered, int joined);

  /// No description provided for @decisionClarify.
  ///
  /// In zh, this message translates to:
  /// **'繼續授課前，請先說明 {option}。'**
  String decisionClarify(String option);

  /// No description provided for @decisionNumbers.
  ///
  /// In zh, this message translates to:
  /// **'已答 {answered} / {joined} 人 · 未答 {p}%'**
  String decisionNumbers(int answered, int joined, int p);

  /// No description provided for @decisionDistractor.
  ///
  /// In zh, this message translates to:
  /// **'最多學生誤選 {option}（{p}%）'**
  String decisionDistractor(String option, int p);

  /// No description provided for @decisionLowParticipation.
  ///
  /// In zh, this message translates to:
  /// **'參與率偏低，請謹慎解讀結果'**
  String get decisionLowParticipation;

  /// No description provided for @decisionConfidenceHigh.
  ///
  /// In zh, this message translates to:
  /// **'判讀信心：高'**
  String get decisionConfidenceHigh;

  /// No description provided for @decisionConfidenceMedium.
  ///
  /// In zh, this message translates to:
  /// **'判讀信心：中'**
  String get decisionConfidenceMedium;

  /// No description provided for @decisionConfidenceLow.
  ///
  /// In zh, this message translates to:
  /// **'低樣本信心'**
  String get decisionConfidenceLow;

  /// No description provided for @decisionSureWrong.
  ///
  /// In zh, this message translates to:
  /// **'{n} 人表示高度自信但答錯'**
  String decisionSureWrong(int n);

  /// No description provided for @decisionDiscuss.
  ///
  /// In zh, this message translates to:
  /// **'討論 90 秒後再次作答'**
  String get decisionDiscuss;

  /// No description provided for @decisionVerify.
  ///
  /// In zh, this message translates to:
  /// **'重新說明後開啟驗證題'**
  String get decisionVerify;

  /// No description provided for @decisionAdvance.
  ///
  /// In zh, this message translates to:
  /// **'公布答案'**
  String get decisionAdvance;

  /// No description provided for @decisionIgnore.
  ///
  /// In zh, this message translates to:
  /// **'不採用建議並結束作答'**
  String get decisionIgnore;

  /// No description provided for @decisionNoVerify.
  ///
  /// In zh, this message translates to:
  /// **'這題尚未綁定驗證題（在下方「連結變式題」設定）'**
  String get decisionNoVerify;

  /// No description provided for @decisionNoDiscuss.
  ///
  /// In zh, this message translates to:
  /// **'題目已結束或已完成第二輪投票，無法再進行討論'**
  String get decisionNoDiscuss;

  /// No description provided for @decisionDoneAccepted.
  ///
  /// In zh, this message translates to:
  /// **'已採用建議：{action}'**
  String decisionDoneAccepted(String action);

  /// No description provided for @decisionDoneChanged.
  ///
  /// In zh, this message translates to:
  /// **'已改選：{action}'**
  String decisionDoneChanged(String action);

  /// No description provided for @decisionDoneIgnored.
  ///
  /// In zh, this message translates to:
  /// **'已略過建議'**
  String get decisionDoneIgnored;

  /// No description provided for @decisionWhyNot.
  ///
  /// In zh, this message translates to:
  /// **'未採用建議的原因（選填）'**
  String get decisionWhyNot;

  /// No description provided for @decisionReasonThreshold.
  ///
  /// In zh, this message translates to:
  /// **'標準不適用於此題'**
  String get decisionReasonThreshold;

  /// No description provided for @decisionReasonNoTime.
  ///
  /// In zh, this message translates to:
  /// **'時間不足'**
  String get decisionReasonNoTime;

  /// No description provided for @decisionReasonUnderstood.
  ///
  /// In zh, this message translates to:
  /// **'學生已理解'**
  String get decisionReasonUnderstood;

  /// No description provided for @decisionReasonExplain.
  ///
  /// In zh, this message translates to:
  /// **'需要先講解'**
  String get decisionReasonExplain;

  /// No description provided for @decisionReasonBadQuestion.
  ///
  /// In zh, this message translates to:
  /// **'題目有問題'**
  String get decisionReasonBadQuestion;

  /// No description provided for @decisionReasonOther.
  ///
  /// In zh, this message translates to:
  /// **'其他'**
  String get decisionReasonOther;

  /// No description provided for @decisionRepairPending.
  ///
  /// In zh, this message translates to:
  /// **'此為驗證題，結束後將顯示是否改善'**
  String get decisionRepairPending;

  /// No description provided for @decisionRepaired.
  ///
  /// In zh, this message translates to:
  /// **'已改善'**
  String get decisionRepaired;

  /// No description provided for @decisionNotRepaired.
  ///
  /// In zh, this message translates to:
  /// **'尚未改善；是否再次說明，由教師決定'**
  String get decisionNotRepaired;

  /// No description provided for @decisionRepairFew.
  ///
  /// In zh, this message translates to:
  /// **'作答人數不足，無法判定'**
  String get decisionRepairFew;

  /// No description provided for @decisionRepairRate.
  ///
  /// In zh, this message translates to:
  /// **'答對 {p}%'**
  String decisionRepairRate(int p);

  /// No description provided for @decisionRepairCluster.
  ///
  /// In zh, this message translates to:
  /// **'仍有原本的迷思 {p}%'**
  String decisionRepairCluster(int p);

  /// No description provided for @decisionRepairNoCluster.
  ///
  /// In zh, this message translates to:
  /// **'沒有可比對的迷思概念標籤，僅依答對率判定'**
  String get decisionRepairNoCluster;

  /// No description provided for @decisionProjectorConfirming.
  ///
  /// In zh, this message translates to:
  /// **'教師確認中'**
  String get decisionProjectorConfirming;

  /// No description provided for @decisionProjectorAnswering.
  ///
  /// In zh, this message translates to:
  /// **'作答中'**
  String get decisionProjectorAnswering;

  /// No description provided for @decisionStudentHeld.
  ///
  /// In zh, this message translates to:
  /// **'作答已結束，教師確認中'**
  String get decisionStudentHeld;

  /// No description provided for @decisionSuggested.
  ///
  /// In zh, this message translates to:
  /// **'建議的驗證題'**
  String get decisionSuggested;

  /// No description provided for @decisionSharedIdea.
  ///
  /// In zh, this message translates to:
  /// **'有相同的迷思概念標籤'**
  String get decisionSharedIdea;

  /// No description provided for @decisionSharedTag.
  ///
  /// In zh, this message translates to:
  /// **'有相同的題目標籤'**
  String get decisionSharedTag;

  /// No description provided for @decisionSameFolder.
  ///
  /// In zh, this message translates to:
  /// **'位於同一章節'**
  String get decisionSameFolder;

  /// No description provided for @err_live_errHeld.
  ///
  /// In zh, this message translates to:
  /// **'教師已結束作答'**
  String get err_live_errHeld;

  /// No description provided for @err_learning_errNoCard.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有可處理的建議卡，請重新整理後再試'**
  String get err_learning_errNoCard;

  /// No description provided for @v_learning_validation_overrideReason.
  ///
  /// In zh, this message translates to:
  /// **'原因無效'**
  String get v_learning_validation_overrideReason;

  /// No description provided for @feedbackTitle.
  ///
  /// In zh, this message translates to:
  /// **'課堂回饋'**
  String get feedbackTitle;

  /// No description provided for @feedbackOk.
  ///
  /// In zh, this message translates to:
  /// **'理解'**
  String get feedbackOk;

  /// No description provided for @feedbackLost.
  ///
  /// In zh, this message translates to:
  /// **'不理解'**
  String get feedbackLost;

  /// No description provided for @feedbackFast.
  ///
  /// In zh, this message translates to:
  /// **'太快'**
  String get feedbackFast;

  /// No description provided for @feedbackSlow.
  ///
  /// In zh, this message translates to:
  /// **'太慢'**
  String get feedbackSlow;

  /// No description provided for @feedbackReset.
  ///
  /// In zh, this message translates to:
  /// **'清除並重新統計'**
  String get feedbackReset;

  /// No description provided for @feedbackTurnOff.
  ///
  /// In zh, this message translates to:
  /// **'關閉回饋'**
  String get feedbackTurnOff;

  /// No description provided for @feedbackResponders.
  ///
  /// In zh, this message translates to:
  /// **'{n} 人已回饋'**
  String feedbackResponders(int n);

  /// No description provided for @feedbackShare.
  ///
  /// In zh, this message translates to:
  /// **'{n} 人 · {pct}%'**
  String feedbackShare(int n, int pct);

  /// No description provided for @err_feedback_errClosed.
  ///
  /// In zh, this message translates to:
  /// **'教師已關閉課堂回饋'**
  String get err_feedback_errClosed;

  /// No description provided for @v_feedback_validation_open.
  ///
  /// In zh, this message translates to:
  /// **'開關設定不正確'**
  String get v_feedback_validation_open;

  /// No description provided for @v_feedback_validation_choice.
  ///
  /// In zh, this message translates to:
  /// **'回饋選項不正確'**
  String get v_feedback_validation_choice;

  /// No description provided for @gradeTab.
  ///
  /// In zh, this message translates to:
  /// **'平時成績'**
  String get gradeTab;

  /// No description provided for @gradeSettings.
  ///
  /// In zh, this message translates to:
  /// **'權重設定'**
  String get gradeSettings;

  /// No description provided for @gradeCompAttendance.
  ///
  /// In zh, this message translates to:
  /// **'出席'**
  String get gradeCompAttendance;

  /// No description provided for @gradeCompExam.
  ///
  /// In zh, this message translates to:
  /// **'考試'**
  String get gradeCompExam;

  /// No description provided for @gradeCompHomework.
  ///
  /// In zh, this message translates to:
  /// **'作業'**
  String get gradeCompHomework;

  /// No description provided for @gradeCompPeer.
  ///
  /// In zh, this message translates to:
  /// **'互評'**
  String get gradeCompPeer;

  /// No description provided for @gradeWeightTotal.
  ///
  /// In zh, this message translates to:
  /// **'合計 {n}%'**
  String gradeWeightTotal(int n);

  /// No description provided for @gradeLeaveExcluded.
  ///
  /// In zh, this message translates to:
  /// **'不列入'**
  String get gradeLeaveExcluded;

  /// No description provided for @gradeVisibleToStudents.
  ///
  /// In zh, this message translates to:
  /// **'學生可查看'**
  String get gradeVisibleToStudents;

  /// No description provided for @gradeEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無可計分的資料'**
  String get gradeEmpty;

  /// No description provided for @gradeSchemeSaved.
  ///
  /// In zh, this message translates to:
  /// **'已儲存權重'**
  String get gradeSchemeSaved;

  /// No description provided for @exportKindWeightedGrades.
  ///
  /// In zh, this message translates to:
  /// **'平時成績'**
  String get exportKindWeightedGrades;

  /// No description provided for @err_grades_errHidden.
  ///
  /// In zh, this message translates to:
  /// **'教師尚未開放查看平時成績'**
  String get err_grades_errHidden;

  /// No description provided for @v_grades_validation_weightRange.
  ///
  /// In zh, this message translates to:
  /// **'權重須為 0～100 的整數'**
  String get v_grades_validation_weightRange;

  /// No description provided for @v_grades_validation_weightsTotal.
  ///
  /// In zh, this message translates to:
  /// **'權重合計須為 100%'**
  String get v_grades_validation_weightsTotal;

  /// No description provided for @v_grades_validation_creditRange.
  ///
  /// In zh, this message translates to:
  /// **'計分比例須為 0～100'**
  String get v_grades_validation_creditRange;

  /// No description provided for @aboutUniCou.
  ///
  /// In zh, this message translates to:
  /// **'關於 UniCou'**
  String get aboutUniCou;

  /// No description provided for @privacyPolicy.
  ///
  /// In zh, this message translates to:
  /// **'隱私權政策'**
  String get privacyPolicy;

  /// No description provided for @termsOfService.
  ///
  /// In zh, this message translates to:
  /// **'服務條款'**
  String get termsOfService;

  /// No description provided for @err_auth_errTermsRequired.
  ///
  /// In zh, this message translates to:
  /// **'請先同意最新的服務條款與隱私權政策'**
  String get err_auth_errTermsRequired;

  /// No description provided for @err_auth_errTermsOutdated.
  ///
  /// In zh, this message translates to:
  /// **'條款已更新，請閱讀最新條款後再同意'**
  String get err_auth_errTermsOutdated;

  /// No description provided for @consentTitle.
  ///
  /// In zh, this message translates to:
  /// **'條款已更新'**
  String get consentTitle;

  /// No description provided for @consentBody.
  ///
  /// In zh, this message translates to:
  /// **'我們更新了服務條款與隱私權政策。請閱讀以下文件，同意後即可繼續使用。'**
  String get consentBody;

  /// No description provided for @consentAccept.
  ///
  /// In zh, this message translates to:
  /// **'同意並繼續'**
  String get consentAccept;

  /// No description provided for @legalNoticePrefix.
  ///
  /// In zh, this message translates to:
  /// **'登入即表示同意'**
  String get legalNoticePrefix;

  /// No description provided for @legalNoticeAnd.
  ///
  /// In zh, this message translates to:
  /// **'與'**
  String get legalNoticeAnd;

  /// No description provided for @legalNoticeSuffix.
  ///
  /// In zh, this message translates to:
  /// **'。'**
  String get legalNoticeSuffix;

  /// No description provided for @rebindTitle.
  ///
  /// In zh, this message translates to:
  /// **'更換綁定？'**
  String get rebindTitle;

  /// No description provided for @rebindGoogleBody.
  ///
  /// In zh, this message translates to:
  /// **'此 Email 的帳號已綁定另一個 Google 帳號。確定要改為綁定你剛才使用的 Google 帳號嗎？'**
  String get rebindGoogleBody;

  /// No description provided for @rebindAppleBody.
  ///
  /// In zh, this message translates to:
  /// **'此 Email 的帳號已綁定另一個 Apple 帳號。確定要改為綁定你剛才使用的 Apple 帳號嗎？'**
  String get rebindAppleBody;

  /// No description provided for @rebindVerifyIntro.
  ///
  /// In zh, this message translates to:
  /// **'為確認帳號所有權，請使用目前的登入方式驗證。驗證完成後將更換綁定並登入。'**
  String get rebindVerifyIntro;

  /// No description provided for @rebindNoMethod.
  ///
  /// In zh, this message translates to:
  /// **'此裝置無法使用這個帳號目前的登入方式驗證，因此無法更換綁定。'**
  String get rebindNoMethod;

  /// No description provided for @rebindContinue.
  ///
  /// In zh, this message translates to:
  /// **'更換綁定'**
  String get rebindContinue;

  /// No description provided for @err_auth_errRebindTokenInvalid.
  ///
  /// In zh, this message translates to:
  /// **'更換綁定的確認已過期，請重新登入'**
  String get err_auth_errRebindTokenInvalid;

  /// No description provided for @err_auth_errSchoolAccountMismatch.
  ///
  /// In zh, this message translates to:
  /// **'此 Email 的帳號已連結同校的另一個校務帳號，請聯絡學校管理員'**
  String get err_auth_errSchoolAccountMismatch;

  /// No description provided for @err_auth_errSchoolEmailTaken.
  ///
  /// In zh, this message translates to:
  /// **'此 Email 已有 UniCou 帳號，請使用原有的登入方式登入'**
  String get err_auth_errSchoolEmailTaken;

  /// No description provided for @err_auth_errSchoolSsoUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'這所學校目前沒有開放校務帳號登入'**
  String get err_auth_errSchoolSsoUnavailable;

  /// No description provided for @err_auth_errSchoolUnreachable.
  ///
  /// In zh, this message translates to:
  /// **'學校的系統沒有回應，請稍後再試'**
  String get err_auth_errSchoolUnreachable;

  /// No description provided for @err_auth_errSchoolSsoFailed.
  ///
  /// In zh, this message translates to:
  /// **'校務帳號登入未完成，請再試一次'**
  String get err_auth_errSchoolSsoFailed;

  /// No description provided for @err_auth_errSchoolSsoNoEmail.
  ///
  /// In zh, this message translates to:
  /// **'學校未提供 Email，無法登入。請聯絡學校管理員。'**
  String get err_auth_errSchoolSsoNoEmail;

  /// No description provided for @err_auth_errSchoolHandoffInvalid.
  ///
  /// In zh, this message translates to:
  /// **'登入已逾時，請以校務帳號重新登入'**
  String get err_auth_errSchoolHandoffInvalid;

  /// No description provided for @err_admin_errSsoDiscoveryFailed.
  ///
  /// In zh, this message translates to:
  /// **'無法讀取此網址的 OpenID 設定，請確認網址後再試'**
  String get err_admin_errSsoDiscoveryFailed;

  /// No description provided for @err_admin_errRosterInvalid.
  ///
  /// In zh, this message translates to:
  /// **'選課檔案格式不正確，請修正後重新上傳'**
  String get err_admin_errRosterInvalid;

  /// No description provided for @err_admin_errRosterSourceFailed.
  ///
  /// In zh, this message translates to:
  /// **'無法連線至學校的選課資料服務，請稍後再試'**
  String get err_admin_errRosterSourceFailed;

  /// No description provided for @qaTitle.
  ///
  /// In zh, this message translates to:
  /// **'提問牆'**
  String get qaTitle;

  /// No description provided for @qaQuestions.
  ///
  /// In zh, this message translates to:
  /// **'{n} 則提問'**
  String qaQuestions(int n);

  /// No description provided for @qaTurnOff.
  ///
  /// In zh, this message translates to:
  /// **'關閉提問牆'**
  String get qaTurnOff;

  /// No description provided for @qaClear.
  ///
  /// In zh, this message translates to:
  /// **'清空提問牆'**
  String get qaClear;

  /// No description provided for @qaClearConfirm.
  ///
  /// In zh, this message translates to:
  /// **'所有提問與讚數皆會刪除，無法復原。確定要清空嗎？'**
  String get qaClearConfirm;

  /// No description provided for @qaSortTop.
  ///
  /// In zh, this message translates to:
  /// **'熱門'**
  String get qaSortTop;

  /// No description provided for @qaSortNewest.
  ///
  /// In zh, this message translates to:
  /// **'最新'**
  String get qaSortNewest;

  /// No description provided for @qaAskHint.
  ///
  /// In zh, this message translates to:
  /// **'輸入提問內容'**
  String get qaAskHint;

  /// No description provided for @qaAnonymousNote.
  ///
  /// In zh, this message translates to:
  /// **'匿名提問：教師與學生無法得知提問者身分'**
  String get qaAnonymousNote;

  /// No description provided for @qaSend.
  ///
  /// In zh, this message translates to:
  /// **'送出'**
  String get qaSend;

  /// No description provided for @qaEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無人提問'**
  String get qaEmpty;

  /// No description provided for @qaClosedNote.
  ///
  /// In zh, this message translates to:
  /// **'提問牆已關閉，目前無法提問或按讚'**
  String get qaClosedNote;

  /// No description provided for @qaAnswered.
  ///
  /// In zh, this message translates to:
  /// **'已回答'**
  String get qaAnswered;

  /// No description provided for @qaPinned.
  ///
  /// In zh, this message translates to:
  /// **'置頂'**
  String get qaPinned;

  /// No description provided for @qaHidden.
  ///
  /// In zh, this message translates to:
  /// **'已隱藏'**
  String get qaHidden;

  /// No description provided for @qaMarkAnswered.
  ///
  /// In zh, this message translates to:
  /// **'標記已回答'**
  String get qaMarkAnswered;

  /// No description provided for @qaUnmarkAnswered.
  ///
  /// In zh, this message translates to:
  /// **'取消已回答'**
  String get qaUnmarkAnswered;

  /// No description provided for @qaPin.
  ///
  /// In zh, this message translates to:
  /// **'置頂'**
  String get qaPin;

  /// No description provided for @qaUnpin.
  ///
  /// In zh, this message translates to:
  /// **'取消置頂'**
  String get qaUnpin;

  /// No description provided for @qaHide.
  ///
  /// In zh, this message translates to:
  /// **'隱藏'**
  String get qaHide;

  /// No description provided for @qaUnhide.
  ///
  /// In zh, this message translates to:
  /// **'取消隱藏'**
  String get qaUnhide;

  /// No description provided for @qaWithdraw.
  ///
  /// In zh, this message translates to:
  /// **'撤回提問'**
  String get qaWithdraw;

  /// No description provided for @qaMine.
  ///
  /// In zh, this message translates to:
  /// **'我的提問'**
  String get qaMine;

  /// No description provided for @qaUpvote.
  ///
  /// In zh, this message translates to:
  /// **'按讚（{n}）'**
  String qaUpvote(int n);

  /// No description provided for @wordCloud.
  ///
  /// In zh, this message translates to:
  /// **'文字雲'**
  String get wordCloud;

  /// No description provided for @wordCloudCards.
  ///
  /// In zh, this message translates to:
  /// **'答案卡片'**
  String get wordCloudCards;

  /// No description provided for @err_qa_errClosed.
  ///
  /// In zh, this message translates to:
  /// **'教師已關閉提問牆'**
  String get err_qa_errClosed;

  /// No description provided for @err_qa_errFull.
  ///
  /// In zh, this message translates to:
  /// **'提問數已達上限'**
  String get err_qa_errFull;

  /// No description provided for @err_qa_errTooFast.
  ///
  /// In zh, this message translates to:
  /// **'提問過於頻繁，請稍候再試'**
  String get err_qa_errTooFast;

  /// No description provided for @err_qa_errOwnQuestion.
  ///
  /// In zh, this message translates to:
  /// **'無法對自己的提問按讚'**
  String get err_qa_errOwnQuestion;

  /// No description provided for @err_qa_errNotFound.
  ///
  /// In zh, this message translates to:
  /// **'此提問已不存在，請重新整理頁面'**
  String get err_qa_errNotFound;

  /// No description provided for @v_qa_validation_open.
  ///
  /// In zh, this message translates to:
  /// **'開關設定不正確'**
  String get v_qa_validation_open;

  /// No description provided for @v_qa_validation_text.
  ///
  /// In zh, this message translates to:
  /// **'請輸入提問內容'**
  String get v_qa_validation_text;

  /// No description provided for @v_qa_validation_textTooLong.
  ///
  /// In zh, this message translates to:
  /// **'提問最多 200 字'**
  String get v_qa_validation_textTooLong;

  /// No description provided for @v_qa_validation_up.
  ///
  /// In zh, this message translates to:
  /// **'按讚設定不正確'**
  String get v_qa_validation_up;

  /// No description provided for @v_qa_validation_flag.
  ///
  /// In zh, this message translates to:
  /// **'請選擇要變更的狀態'**
  String get v_qa_validation_flag;

  /// No description provided for @hubAlerts.
  ///
  /// In zh, this message translates to:
  /// **'學習預警'**
  String get hubAlerts;

  /// No description provided for @alertsTitle.
  ///
  /// In zh, this message translates to:
  /// **'學習預警'**
  String get alertsTitle;

  /// No description provided for @alertsSettings.
  ///
  /// In zh, this message translates to:
  /// **'預警設定'**
  String get alertsSettings;

  /// No description provided for @alertStatusOpen.
  ///
  /// In zh, this message translates to:
  /// **'待關懷'**
  String get alertStatusOpen;

  /// No description provided for @alertStatusCared.
  ///
  /// In zh, this message translates to:
  /// **'已關懷'**
  String get alertStatusCared;

  /// No description provided for @alertStatusResolved.
  ///
  /// In zh, this message translates to:
  /// **'已處理'**
  String get alertStatusResolved;

  /// No description provided for @alertsFilterAll.
  ///
  /// In zh, this message translates to:
  /// **'全部'**
  String get alertsFilterAll;

  /// No description provided for @alertsShowCleared.
  ///
  /// In zh, this message translates to:
  /// **'顯示已改善'**
  String get alertsShowCleared;

  /// No description provided for @alertsCleared.
  ///
  /// In zh, this message translates to:
  /// **'已改善'**
  String get alertsCleared;

  /// No description provided for @alertsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有需要關懷的學生'**
  String get alertsEmpty;

  /// No description provided for @alertsPrivacyNote.
  ///
  /// In zh, this message translates to:
  /// **'學習預警僅教師與助教可查看，不會通知學生。'**
  String get alertsPrivacyNote;

  /// No description provided for @alertsDisabled.
  ///
  /// In zh, this message translates to:
  /// **'本課程已關閉學習預警'**
  String get alertsDisabled;

  /// No description provided for @alertRuleConsecutiveAbsence.
  ///
  /// In zh, this message translates to:
  /// **'連續缺席'**
  String get alertRuleConsecutiveAbsence;

  /// No description provided for @alertRuleAbsenceRate.
  ///
  /// In zh, this message translates to:
  /// **'缺席率過高'**
  String get alertRuleAbsenceRate;

  /// No description provided for @alertRuleAnswerRate.
  ///
  /// In zh, this message translates to:
  /// **'作答率過低'**
  String get alertRuleAnswerRate;

  /// No description provided for @alertRuleGrade.
  ///
  /// In zh, this message translates to:
  /// **'平時成績偏低'**
  String get alertRuleGrade;

  /// No description provided for @alertRuleOverdueHomework.
  ///
  /// In zh, this message translates to:
  /// **'作業逾期未繳'**
  String get alertRuleOverdueHomework;

  /// No description provided for @alertValueConsecutive.
  ///
  /// In zh, this message translates to:
  /// **'連續缺席 {n} 次'**
  String alertValueConsecutive(int n);

  /// No description provided for @alertValueAbsenceRate.
  ///
  /// In zh, this message translates to:
  /// **'缺席率 {value}%（門檻 {threshold}%）'**
  String alertValueAbsenceRate(String value, String threshold);

  /// No description provided for @alertValueAnswerRate.
  ///
  /// In zh, this message translates to:
  /// **'最近作答率 {value}%（門檻 {threshold}%）'**
  String alertValueAnswerRate(String value, String threshold);

  /// No description provided for @alertValueGrade.
  ///
  /// In zh, this message translates to:
  /// **'平時成績 {value}（門檻 {threshold}）'**
  String alertValueGrade(String value, String threshold);

  /// No description provided for @alertValueOverdue.
  ///
  /// In zh, this message translates to:
  /// **'{n} 份作業逾期未繳'**
  String alertValueOverdue(int n);

  /// No description provided for @alertTriggeredOn.
  ///
  /// In zh, this message translates to:
  /// **'{date} 預警'**
  String alertTriggeredOn(String date);

  /// No description provided for @alertHandledBy.
  ///
  /// In zh, this message translates to:
  /// **'{name} 於 {date} 標記'**
  String alertHandledBy(String name, String date);

  /// No description provided for @alertHandle.
  ///
  /// In zh, this message translates to:
  /// **'處理預警'**
  String get alertHandle;

  /// No description provided for @alertNote.
  ///
  /// In zh, this message translates to:
  /// **'備註'**
  String get alertNote;

  /// No description provided for @alertNoteHint.
  ///
  /// In zh, this message translates to:
  /// **'例如：已於課後面談'**
  String get alertNoteHint;

  /// No description provided for @alertSaved.
  ///
  /// In zh, this message translates to:
  /// **'已更新預警'**
  String get alertSaved;

  /// No description provided for @alertCareSend.
  ///
  /// In zh, this message translates to:
  /// **'傳送關懷訊息'**
  String get alertCareSend;

  /// No description provided for @alertCareSent.
  ///
  /// In zh, this message translates to:
  /// **'已傳送關懷訊息'**
  String get alertCareSent;

  /// No description provided for @alertCareSentOn.
  ///
  /// In zh, this message translates to:
  /// **'{date} 已傳送關懷訊息'**
  String alertCareSentOn(String date);

  /// No description provided for @alertCareHint.
  ///
  /// In zh, this message translates to:
  /// **'學生將收到推播通知，內容僅包含你輸入的訊息，不會提及學習預警。'**
  String get alertCareHint;

  /// No description provided for @alertCareMessage.
  ///
  /// In zh, this message translates to:
  /// **'訊息'**
  String get alertCareMessage;

  /// No description provided for @alertCareDefault.
  ///
  /// In zh, this message translates to:
  /// **'近期學習狀況如何？如課程上有需要協助之處，歡迎與我聯繫。'**
  String get alertCareDefault;

  /// No description provided for @alertCareSendAction.
  ///
  /// In zh, this message translates to:
  /// **'傳送'**
  String get alertCareSendAction;

  /// No description provided for @alertSettingsEnabled.
  ///
  /// In zh, this message translates to:
  /// **'啟用學習預警'**
  String get alertSettingsEnabled;

  /// No description provided for @alertSettingsDaily.
  ///
  /// In zh, this message translates to:
  /// **'每天早上 7 點檢查，新的預警會推播通知教師與助教。'**
  String get alertSettingsDaily;

  /// No description provided for @alertFieldConsecutiveCount.
  ///
  /// In zh, this message translates to:
  /// **'連續缺席次數'**
  String get alertFieldConsecutiveCount;

  /// No description provided for @alertFieldAbsencePercent.
  ///
  /// In zh, this message translates to:
  /// **'缺席率高於'**
  String get alertFieldAbsencePercent;

  /// No description provided for @alertFieldMinSheets.
  ///
  /// In zh, this message translates to:
  /// **'至少點名次數'**
  String get alertFieldMinSheets;

  /// No description provided for @alertFieldRecent.
  ///
  /// In zh, this message translates to:
  /// **'最近題數'**
  String get alertFieldRecent;

  /// No description provided for @alertFieldAnswerPercent.
  ///
  /// In zh, this message translates to:
  /// **'作答率低於'**
  String get alertFieldAnswerPercent;

  /// No description provided for @alertFieldGradeBelow.
  ///
  /// In zh, this message translates to:
  /// **'平時成績低於'**
  String get alertFieldGradeBelow;

  /// No description provided for @alertFieldOverdueCount.
  ///
  /// In zh, this message translates to:
  /// **'逾期份數達'**
  String get alertFieldOverdueCount;

  /// No description provided for @alertDepartment.
  ///
  /// In zh, this message translates to:
  /// **'系所（學校統計用）'**
  String get alertDepartment;

  /// No description provided for @alertSettingsSaved.
  ///
  /// In zh, this message translates to:
  /// **'已儲存預警設定'**
  String get alertSettingsSaved;

  /// No description provided for @err_alerts_errCareAlreadySent.
  ///
  /// In zh, this message translates to:
  /// **'這次預警已傳送過關懷訊息'**
  String get err_alerts_errCareAlreadySent;

  /// No description provided for @err_alerts_errNoDevice.
  ///
  /// In zh, this message translates to:
  /// **'學生目前無法接收推播，請改用其他方式聯繫'**
  String get err_alerts_errNoDevice;

  /// No description provided for @v_alerts_validation_thresholdRange.
  ///
  /// In zh, this message translates to:
  /// **'門檻超出可設定的範圍'**
  String get v_alerts_validation_thresholdRange;

  /// No description provided for @v_alerts_validation_departmentTooLong.
  ///
  /// In zh, this message translates to:
  /// **'系所名稱最多 60 字'**
  String get v_alerts_validation_departmentTooLong;

  /// No description provided for @v_alerts_validation_noteTooLong.
  ///
  /// In zh, this message translates to:
  /// **'備註最多 1000 字'**
  String get v_alerts_validation_noteTooLong;

  /// No description provided for @v_alerts_validation_messageLength.
  ///
  /// In zh, this message translates to:
  /// **'訊息須為 1～200 字'**
  String get v_alerts_validation_messageLength;

  /// No description provided for @tabDiscussions.
  ///
  /// In zh, this message translates to:
  /// **'討論'**
  String get tabDiscussions;

  /// No description provided for @discTopics.
  ///
  /// In zh, this message translates to:
  /// **'公開討論'**
  String get discTopics;

  /// No description provided for @discMessagesStudent.
  ///
  /// In zh, this message translates to:
  /// **'私訊教師'**
  String get discMessagesStudent;

  /// No description provided for @discMessagesStaff.
  ///
  /// In zh, this message translates to:
  /// **'學生私訊'**
  String get discMessagesStaff;

  /// No description provided for @discNew.
  ///
  /// In zh, this message translates to:
  /// **'新增主題'**
  String get discNew;

  /// No description provided for @discEdit.
  ///
  /// In zh, this message translates to:
  /// **'編輯主題'**
  String get discEdit;

  /// No description provided for @discDelete.
  ///
  /// In zh, this message translates to:
  /// **'刪除主題'**
  String get discDelete;

  /// No description provided for @discDeleteConfirm.
  ///
  /// In zh, this message translates to:
  /// **'刪除後，全班將無法查看此主題與所有留言。確定要刪除嗎？'**
  String get discDeleteConfirm;

  /// No description provided for @discDeleted.
  ///
  /// In zh, this message translates to:
  /// **'已刪除主題'**
  String get discDeleted;

  /// No description provided for @discEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無討論主題'**
  String get discEmpty;

  /// No description provided for @discReplyCount.
  ///
  /// In zh, this message translates to:
  /// **'{n} 則留言'**
  String discReplyCount(int n);

  /// No description provided for @discClosed.
  ///
  /// In zh, this message translates to:
  /// **'已關閉留言'**
  String get discClosed;

  /// No description provided for @discCloseReplies.
  ///
  /// In zh, this message translates to:
  /// **'關閉留言'**
  String get discCloseReplies;

  /// No description provided for @discOpenReplies.
  ///
  /// In zh, this message translates to:
  /// **'開放留言'**
  String get discOpenReplies;

  /// No description provided for @discFieldTitle.
  ///
  /// In zh, this message translates to:
  /// **'標題'**
  String get discFieldTitle;

  /// No description provided for @discFieldBody.
  ///
  /// In zh, this message translates to:
  /// **'說明（選填）'**
  String get discFieldBody;

  /// No description provided for @discCreate.
  ///
  /// In zh, this message translates to:
  /// **'建立'**
  String get discCreate;

  /// No description provided for @discReplyHint.
  ///
  /// In zh, this message translates to:
  /// **'輸入留言…'**
  String get discReplyHint;

  /// No description provided for @discSend.
  ///
  /// In zh, this message translates to:
  /// **'送出'**
  String get discSend;

  /// No description provided for @discNoReplies.
  ///
  /// In zh, this message translates to:
  /// **'尚無人留言'**
  String get discNoReplies;

  /// No description provided for @discDeleteReply.
  ///
  /// In zh, this message translates to:
  /// **'刪除留言'**
  String get discDeleteReply;

  /// No description provided for @discDeleteReplyConfirm.
  ///
  /// In zh, this message translates to:
  /// **'確定要刪除這則留言嗎？'**
  String get discDeleteReplyConfirm;

  /// No description provided for @discClosedHint.
  ///
  /// In zh, this message translates to:
  /// **'這個主題已關閉留言'**
  String get discClosedHint;

  /// No description provided for @discTeacher.
  ///
  /// In zh, this message translates to:
  /// **'教師'**
  String get discTeacher;

  /// No description provided for @discRepliesHeading.
  ///
  /// In zh, this message translates to:
  /// **'留言'**
  String get discRepliesHeading;

  /// No description provided for @msgOpenSwitch.
  ///
  /// In zh, this message translates to:
  /// **'開放學生私訊'**
  String get msgOpenSwitch;

  /// No description provided for @msgOpenHint.
  ///
  /// In zh, this message translates to:
  /// **'開啟後，學生可傳送訊息給教師與助教，訊息僅學生、教師與助教可查看'**
  String get msgOpenHint;

  /// No description provided for @msgClosedTitle.
  ///
  /// In zh, this message translates to:
  /// **'私訊功能關閉中'**
  String get msgClosedTitle;

  /// No description provided for @msgClosedBody.
  ///
  /// In zh, this message translates to:
  /// **'教師開啟私訊後才能傳送訊息'**
  String get msgClosedBody;

  /// No description provided for @msgEmptyStudent.
  ///
  /// In zh, this message translates to:
  /// **'可在此向教師提問，訊息僅教師與助教可查看'**
  String get msgEmptyStudent;

  /// No description provided for @msgEmptyStaff.
  ///
  /// In zh, this message translates to:
  /// **'尚無學生訊息'**
  String get msgEmptyStaff;

  /// No description provided for @msgEmptyWithStudent.
  ///
  /// In zh, this message translates to:
  /// **'尚無訊息'**
  String get msgEmptyWithStudent;

  /// No description provided for @msgAwaiting.
  ///
  /// In zh, this message translates to:
  /// **'待回覆'**
  String get msgAwaiting;

  /// No description provided for @msgHint.
  ///
  /// In zh, this message translates to:
  /// **'輸入訊息…'**
  String get msgHint;

  /// No description provided for @err_discuss_errClosed.
  ///
  /// In zh, this message translates to:
  /// **'這個主題已關閉留言'**
  String get err_discuss_errClosed;

  /// No description provided for @err_discuss_errMessagesClosed.
  ///
  /// In zh, this message translates to:
  /// **'教師尚未開放私訊'**
  String get err_discuss_errMessagesClosed;

  /// No description provided for @v_discuss_validation_titleRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入標題'**
  String get v_discuss_validation_titleRequired;

  /// No description provided for @v_discuss_validation_titleTooLong.
  ///
  /// In zh, this message translates to:
  /// **'標題最多 100 個字'**
  String get v_discuss_validation_titleTooLong;

  /// No description provided for @v_discuss_validation_bodyTooLong.
  ///
  /// In zh, this message translates to:
  /// **'說明最多 5000 個字'**
  String get v_discuss_validation_bodyTooLong;

  /// No description provided for @v_discuss_validation_replyRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入內容'**
  String get v_discuss_validation_replyRequired;

  /// No description provided for @v_discuss_validation_replyTooLong.
  ///
  /// In zh, this message translates to:
  /// **'最多 2000 個字'**
  String get v_discuss_validation_replyTooLong;

  /// No description provided for @actAllowOther.
  ///
  /// In zh, this message translates to:
  /// **'開放「其他」'**
  String get actAllowOther;

  /// No description provided for @actAllowOtherHint.
  ///
  /// In zh, this message translates to:
  /// **'學生可選「其他」自行填寫（200 字內），「其他」不算答對'**
  String get actAllowOtherHint;

  /// No description provided for @actAllowOtherExam.
  ///
  /// In zh, this message translates to:
  /// **'考試不支援開放「其他」選項（自由填寫無法計分）'**
  String get actAllowOtherExam;

  /// No description provided for @liveOtherOption.
  ///
  /// In zh, this message translates to:
  /// **'其他'**
  String get liveOtherOption;

  /// No description provided for @liveOtherWithText.
  ///
  /// In zh, this message translates to:
  /// **'其他：{text}'**
  String liveOtherWithText(String text);

  /// No description provided for @liveOtherHint.
  ///
  /// In zh, this message translates to:
  /// **'輸入回答（200 字以內）'**
  String get liveOtherHint;

  /// No description provided for @liveOtherAnswers.
  ///
  /// In zh, this message translates to:
  /// **'「其他」的回答（{n}）'**
  String liveOtherAnswers(int n);

  /// No description provided for @liveExamResultsLater.
  ///
  /// In zh, this message translates to:
  /// **'結束後顯示結果'**
  String get liveExamResultsLater;

  /// No description provided for @examOtherEmpty.
  ///
  /// In zh, this message translates to:
  /// **'第 {n} 題已選擇「其他」但未填寫內容。請填寫內容或改選其他選項後再交卷。'**
  String examOtherEmpty(int n);

  /// No description provided for @qimpTitle.
  ///
  /// In zh, this message translates to:
  /// **'匯入題目'**
  String get qimpTitle;

  /// No description provided for @qimpIntro.
  ///
  /// In zh, this message translates to:
  /// **'每列一題。必填欄位：題型（single 單選、multi 多選、text 問答）、題目，以及選擇題的選項1、選項2…（也可使用選項A、選項B…、A、B… 或 Option A）。選填欄位：正確答案、開放其他（是／否）、章節、標籤（以逗號分隔）與迷思1、迷思2…（對應相同編號的選項，僅教師與助教可見）。正確答案可填選項編號（1、2…）、字母（A、B…）或選項文字，多選以逗號分隔；選項本身為數字時，請使用字母。'**
  String get qimpIntro;

  /// No description provided for @qimpLimits.
  ///
  /// In zh, this message translates to:
  /// **'最多 {max} 題，檔案 1 MB 以內；CSV 請存成 UTF-8。章節不存在時會自動新增。'**
  String qimpLimits(int max);

  /// No description provided for @qimpFormats.
  ///
  /// In zh, this message translates to:
  /// **'Excel 可能將 1/2、3-4 等內容轉為日期，或將 50% 與分數轉為小數，匯入時會讀取轉換後的值。範本欄位已設為文字格式；自行建立檔案時，請先將欄位設為「文字」再輸入，或改用 CSV。'**
  String get qimpFormats;

  /// No description provided for @qimpTemplateXlsx.
  ///
  /// In zh, this message translates to:
  /// **'下載 Excel 範本'**
  String get qimpTemplateXlsx;

  /// No description provided for @qimpTemplateCsv.
  ///
  /// In zh, this message translates to:
  /// **'下載 CSV 範本'**
  String get qimpTemplateCsv;

  /// No description provided for @qimpPick.
  ///
  /// In zh, this message translates to:
  /// **'選擇檔案（.xlsx／.csv／QTI）'**
  String get qimpPick;

  /// No description provided for @qimpParsing.
  ///
  /// In zh, this message translates to:
  /// **'正在檢查檔案…'**
  String get qimpParsing;

  /// No description provided for @qimpTotal.
  ///
  /// In zh, this message translates to:
  /// **'共 {n} 題'**
  String qimpTotal(int n);

  /// No description provided for @qimpValid.
  ///
  /// In zh, this message translates to:
  /// **'可匯入 {n} 題'**
  String qimpValid(int n);

  /// No description provided for @qimpErrors.
  ///
  /// In zh, this message translates to:
  /// **'{n} 列有錯誤'**
  String qimpErrors(int n);

  /// No description provided for @qimpNewFolders.
  ///
  /// In zh, this message translates to:
  /// **'將新增章節：{names}'**
  String qimpNewFolders(String names);

  /// No description provided for @qimpFixErrors.
  ///
  /// In zh, this message translates to:
  /// **'請先在檔案中修正有錯誤的列，再重新選擇檔案；有錯誤時不會匯入任何題目。'**
  String get qimpFixErrors;

  /// No description provided for @qimpRow.
  ///
  /// In zh, this message translates to:
  /// **'第 {n} 列'**
  String qimpRow(int n);

  /// No description provided for @qimpKey.
  ///
  /// In zh, this message translates to:
  /// **'正確答案：{answers}'**
  String qimpKey(String answers);

  /// No description provided for @qimpParenthetical.
  ///
  /// In zh, this message translates to:
  /// **'（{text}）'**
  String qimpParenthetical(String text);

  /// No description provided for @qimpFieldError.
  ///
  /// In zh, this message translates to:
  /// **'{field}：{message}'**
  String qimpFieldError(String field, String message);

  /// No description provided for @listSeparator.
  ///
  /// In zh, this message translates to:
  /// **'、'**
  String get listSeparator;

  /// No description provided for @quoted.
  ///
  /// In zh, this message translates to:
  /// **'「{text}」'**
  String quoted(String text);

  /// No description provided for @rosterSampleRow.
  ///
  /// In zh, this message translates to:
  /// **'B11200001,王小明,ming@example.edu,第 1 組'**
  String get rosterSampleRow;

  /// No description provided for @rosterSamplePasted.
  ///
  /// In zh, this message translates to:
  /// **'B11200001\t王小明\t第 01 組'**
  String get rosterSamplePasted;

  /// No description provided for @qimpSaveAs.
  ///
  /// In zh, this message translates to:
  /// **'匯入為'**
  String get qimpSaveAs;

  /// No description provided for @qimpStatusReady.
  ///
  /// In zh, this message translates to:
  /// **'可開放作答'**
  String get qimpStatusReady;

  /// No description provided for @qimpStatusDraft.
  ///
  /// In zh, this message translates to:
  /// **'草稿'**
  String get qimpStatusDraft;

  /// No description provided for @qimpConfirm.
  ///
  /// In zh, this message translates to:
  /// **'匯入 {n} 題'**
  String qimpConfirm(int n);

  /// No description provided for @qimpDone.
  ///
  /// In zh, this message translates to:
  /// **'已匯入 {n} 題'**
  String qimpDone(int n);

  /// No description provided for @qimpDoneFolders.
  ///
  /// In zh, this message translates to:
  /// **'已新增 {n} 個章節'**
  String qimpDoneFolders(int n);

  /// No description provided for @qimpBack.
  ///
  /// In zh, this message translates to:
  /// **'回到題庫'**
  String get qimpBack;

  /// No description provided for @qimpFieldType.
  ///
  /// In zh, this message translates to:
  /// **'題型'**
  String get qimpFieldType;

  /// No description provided for @qimpFieldPrompt.
  ///
  /// In zh, this message translates to:
  /// **'題目'**
  String get qimpFieldPrompt;

  /// No description provided for @qimpFieldOptions.
  ///
  /// In zh, this message translates to:
  /// **'選項'**
  String get qimpFieldOptions;

  /// No description provided for @qimpFieldCorrect.
  ///
  /// In zh, this message translates to:
  /// **'正確答案'**
  String get qimpFieldCorrect;

  /// No description provided for @qimpFieldOther.
  ///
  /// In zh, this message translates to:
  /// **'開放其他'**
  String get qimpFieldOther;

  /// No description provided for @qimpFieldFolder.
  ///
  /// In zh, this message translates to:
  /// **'章節'**
  String get qimpFieldFolder;

  /// No description provided for @qimpFieldTags.
  ///
  /// In zh, this message translates to:
  /// **'標籤'**
  String get qimpFieldTags;

  /// No description provided for @qimpFieldFile.
  ///
  /// In zh, this message translates to:
  /// **'檔案'**
  String get qimpFieldFile;

  /// No description provided for @qimpZuvioHint.
  ///
  /// In zh, this message translates to:
  /// **'從 Zuvio 匯入題目：在各題點選「更多」→「下載數據」，再於此處一次選取所有檔案（最多 200 個，每個 1 MB、合計 20 MB 以內）。支援單選、多選與問答題；學生作答不會匯入。'**
  String get qimpZuvioHint;

  /// No description provided for @qimpFilesPicked.
  ///
  /// In zh, this message translates to:
  /// **'已選擇 {n} 個檔案'**
  String qimpFilesPicked(int n);

  /// No description provided for @qimpBundleSetTitle.
  ///
  /// In zh, this message translates to:
  /// **'匯入的題目'**
  String get qimpBundleSetTitle;

  /// No description provided for @qimpSourceRow.
  ///
  /// In zh, this message translates to:
  /// **'{file}，第 {row} 列'**
  String qimpSourceRow(String file, int row);

  /// No description provided for @qimpMixedFiles.
  ///
  /// In zh, this message translates to:
  /// **'一次選擇多個檔案時，僅支援 .xlsx 或 .csv。QTI 題庫請單獨匯入。'**
  String get qimpMixedFiles;

  /// No description provided for @qimpFilesTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'這些檔案合計超過 20 MB，請分批匯入。'**
  String get qimpFilesTooLarge;

  /// No description provided for @qimpTooManyFiles.
  ///
  /// In zh, this message translates to:
  /// **'一次最多選 {max} 個檔案，請分批匯入。'**
  String qimpTooManyFiles(int max);

  /// No description provided for @err_qimport_errUnreadable.
  ///
  /// In zh, this message translates to:
  /// **'無法讀取這個檔案，請使用 .xlsx 或 UTF-8 的 .csv'**
  String get err_qimport_errUnreadable;

  /// No description provided for @err_qimport_errNoHeader.
  ///
  /// In zh, this message translates to:
  /// **'第一列需要「題型」與「題目」欄位，請參考範本'**
  String get err_qimport_errNoHeader;

  /// No description provided for @err_qimport_errEmpty.
  ///
  /// In zh, this message translates to:
  /// **'檔案中沒有題目，請確認檔案內容後再試'**
  String get err_qimport_errEmpty;

  /// No description provided for @err_qimport_errTooManyRows.
  ///
  /// In zh, this message translates to:
  /// **'一次最多匯入 200 題，請分成多個檔案'**
  String get err_qimport_errTooManyRows;

  /// No description provided for @err_qimport_errInvalidRows.
  ///
  /// In zh, this message translates to:
  /// **'部分列有錯誤，未匯入任何題目。請修正後重新選擇檔案。'**
  String get err_qimport_errInvalidRows;

  /// No description provided for @v_activities_validation_allowOther.
  ///
  /// In zh, this message translates to:
  /// **'「開放其他」設定無效'**
  String get v_activities_validation_allowOther;

  /// No description provided for @v_activities_validation_allowOtherType.
  ///
  /// In zh, this message translates to:
  /// **'僅單選題可開放「其他」'**
  String get v_activities_validation_allowOtherType;

  /// No description provided for @v_activities_validation_tagRequired.
  ///
  /// In zh, this message translates to:
  /// **'標籤不可空白'**
  String get v_activities_validation_tagRequired;

  /// No description provided for @v_activities_validation_tagTooLong.
  ///
  /// In zh, this message translates to:
  /// **'每個標籤最多 30 個字'**
  String get v_activities_validation_tagTooLong;

  /// No description provided for @v_activities_validation_tagInvalid.
  ///
  /// In zh, this message translates to:
  /// **'標籤不可包含換行或控制字元'**
  String get v_activities_validation_tagInvalid;

  /// No description provided for @v_activities_validation_tooManyTags.
  ///
  /// In zh, this message translates to:
  /// **'最多 10 個標籤'**
  String get v_activities_validation_tooManyTags;

  /// No description provided for @v_live_validation_otherNotAllowed.
  ///
  /// In zh, this message translates to:
  /// **'這題沒有開放「其他」'**
  String get v_live_validation_otherNotAllowed;

  /// No description provided for @v_live_validation_otherText.
  ///
  /// In zh, this message translates to:
  /// **'請填寫「其他」的內容（200 字內）'**
  String get v_live_validation_otherText;

  /// No description provided for @v_qimport_validation_typeInvalid.
  ///
  /// In zh, this message translates to:
  /// **'題型需為 single、multi 或 text（單選、多選、問答）'**
  String get v_qimport_validation_typeInvalid;

  /// No description provided for @v_qimport_validation_promptRequired.
  ///
  /// In zh, this message translates to:
  /// **'題目不可空白'**
  String get v_qimport_validation_promptRequired;

  /// No description provided for @v_qimport_validation_promptTooLong.
  ///
  /// In zh, this message translates to:
  /// **'題目最多 5000 個字'**
  String get v_qimport_validation_promptTooLong;

  /// No description provided for @v_qimport_validation_needTwoOptions.
  ///
  /// In zh, this message translates to:
  /// **'選擇題至少要有 2 個選項'**
  String get v_qimport_validation_needTwoOptions;

  /// No description provided for @v_qimport_validation_tooManyOptions.
  ///
  /// In zh, this message translates to:
  /// **'最多 20 個選項'**
  String get v_qimport_validation_tooManyOptions;

  /// No description provided for @v_qimport_validation_optionTooLong.
  ///
  /// In zh, this message translates to:
  /// **'每個選項最多 500 個字'**
  String get v_qimport_validation_optionTooLong;

  /// No description provided for @v_qimport_validation_textHasOptions.
  ///
  /// In zh, this message translates to:
  /// **'問答題不可包含選項'**
  String get v_qimport_validation_textHasOptions;

  /// No description provided for @v_qimport_validation_textHasCorrect.
  ///
  /// In zh, this message translates to:
  /// **'問答題不可填寫正確答案'**
  String get v_qimport_validation_textHasCorrect;

  /// No description provided for @v_qimport_validation_correctInvalid.
  ///
  /// In zh, this message translates to:
  /// **'正確答案需為存在的選項編號、字母或選項文字'**
  String get v_qimport_validation_correctInvalid;

  /// No description provided for @v_qimport_validation_correctAmbiguous.
  ///
  /// In zh, this message translates to:
  /// **'正確答案的數字同時是另一個選項的文字，無法判斷是第幾個選項；請改用字母（A、B…）或直接填選項文字'**
  String get v_qimport_validation_correctAmbiguous;

  /// No description provided for @v_qimport_validation_singleOneCorrect.
  ///
  /// In zh, this message translates to:
  /// **'單選題僅能有一個正確答案'**
  String get v_qimport_validation_singleOneCorrect;

  /// No description provided for @v_qimport_validation_otherInvalid.
  ///
  /// In zh, this message translates to:
  /// **'「開放其他」請填寫「是」或「否」'**
  String get v_qimport_validation_otherInvalid;

  /// No description provided for @v_qimport_validation_otherSingleOnly.
  ///
  /// In zh, this message translates to:
  /// **'僅單選題可開放「其他」'**
  String get v_qimport_validation_otherSingleOnly;

  /// No description provided for @v_qimport_validation_folderTooLong.
  ///
  /// In zh, this message translates to:
  /// **'章節名稱最多 50 個字'**
  String get v_qimport_validation_folderTooLong;

  /// No description provided for @v_qimport_validation_tooManyTags.
  ///
  /// In zh, this message translates to:
  /// **'最多 10 個標籤'**
  String get v_qimport_validation_tooManyTags;

  /// No description provided for @v_qimport_validation_tagTooLong.
  ///
  /// In zh, this message translates to:
  /// **'每個標籤最多 30 個字'**
  String get v_qimport_validation_tagTooLong;

  /// No description provided for @v_qimport_validation_fileEmpty.
  ///
  /// In zh, this message translates to:
  /// **'請選擇檔案'**
  String get v_qimport_validation_fileEmpty;

  /// No description provided for @v_qimport_validation_status.
  ///
  /// In zh, this message translates to:
  /// **'匯入狀態需為草稿或可開放作答'**
  String get v_qimport_validation_status;

  /// No description provided for @v_qimport_validation_fileUnreadable.
  ///
  /// In zh, this message translates to:
  /// **'無法讀取這個檔案，請使用 .xlsx 或 UTF-8 的 .csv'**
  String get v_qimport_validation_fileUnreadable;

  /// No description provided for @v_qimport_validation_fileNotRecognized.
  ///
  /// In zh, this message translates to:
  /// **'無法辨識為題目檔'**
  String get v_qimport_validation_fileNotRecognized;

  /// No description provided for @v_qimport_validation_fileNoQuestions.
  ///
  /// In zh, this message translates to:
  /// **'檔案中沒有題目'**
  String get v_qimport_validation_fileNoQuestions;

  /// No description provided for @v_qimport_validation_fileTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'檔案超過 1 MB'**
  String get v_qimport_validation_fileTooLarge;

  /// No description provided for @liveItemOf.
  ///
  /// In zh, this message translates to:
  /// **'第 {n} / {total} 題'**
  String liveItemOf(int n, int total);

  /// No description provided for @liveItemPrev.
  ///
  /// In zh, this message translates to:
  /// **'上一題'**
  String get liveItemPrev;

  /// No description provided for @liveItemNext.
  ///
  /// In zh, this message translates to:
  /// **'下一題'**
  String get liveItemNext;

  /// No description provided for @liveItemAll.
  ///
  /// In zh, this message translates to:
  /// **'全部'**
  String get liveItemAll;

  /// No description provided for @liveItemAnswered.
  ///
  /// In zh, this message translates to:
  /// **'本題 {n} 份作答'**
  String liveItemAnswered(int n);

  /// No description provided for @examMonitorTitle.
  ///
  /// In zh, this message translates to:
  /// **'作答監控'**
  String get examMonitorTitle;

  /// No description provided for @examMonitorRecordOnly.
  ///
  /// In zh, this message translates to:
  /// **'離開作答畫面超過 {seconds} 秒記為可疑。僅記錄供教師參考，不會自動處置。'**
  String examMonitorRecordOnly(int seconds);

  /// No description provided for @examMonitorAwayNow.
  ///
  /// In zh, this message translates to:
  /// **'離開中 {n} 人'**
  String examMonitorAwayNow(int n);

  /// No description provided for @examMonitorSuspiciousTotal.
  ///
  /// In zh, this message translates to:
  /// **'可疑 {n} 次'**
  String examMonitorSuspiciousTotal(int n);

  /// No description provided for @examMonitorLeft.
  ///
  /// In zh, this message translates to:
  /// **'離開作答畫面 {duration}'**
  String examMonitorLeft(String duration);

  /// No description provided for @examMonitorMultiDevice.
  ///
  /// In zh, this message translates to:
  /// **'在第 {n} 台裝置開啟考卷'**
  String examMonitorMultiDevice(int n);

  /// No description provided for @examMonitorSuspicious.
  ///
  /// In zh, this message translates to:
  /// **'可疑'**
  String get examMonitorSuspicious;

  /// No description provided for @examMonitorEmpty.
  ///
  /// In zh, this message translates to:
  /// **'目前尚無離開作答畫面或多裝置開啟的紀錄'**
  String get examMonitorEmpty;

  /// No description provided for @examMonitorSetting.
  ///
  /// In zh, this message translates to:
  /// **'作答監控（防作弊）'**
  String get examMonitorSetting;

  /// No description provided for @examMonitorSettingHint.
  ///
  /// In zh, this message translates to:
  /// **'預設關閉。開啟後，學生作答前會先看到告知，系統將記錄離開作答畫面、多裝置開啟、裝置類型（僅記錄平台與瀏覽器種類）與監控資料中斷。網頁版另記錄複製、貼上、剪下（不含內容）與視窗失焦；Android 與 iOS App 另記錄分割畫面、截圖與螢幕錄影（依系統支援）；Windows 與 macOS App 另記錄視窗失焦。透過 UniCou 的相機、相簿或檔案視窗上傳作答會記錄次數與時間，不計為離開。網頁版與電腦版 App 無法偵測截圖。紀錄僅供教師參考，不會自動處置。'**
  String get examMonitorSettingHint;

  /// No description provided for @examMonitorSettingLocked.
  ///
  /// In zh, this message translates to:
  /// **'考卷已開放，無法變更作答監控設定；結束並重設為新一輪後可修改。'**
  String get examMonitorSettingLocked;

  /// No description provided for @examMonitorGateTitle.
  ///
  /// In zh, this message translates to:
  /// **'本考卷開啟作答監控'**
  String get examMonitorGateTitle;

  /// No description provided for @examMonitorGateIntro.
  ///
  /// In zh, this message translates to:
  /// **'開始作答後，教師可查看以下紀錄：'**
  String get examMonitorGateIntro;

  /// No description provided for @examMonitorGateLeave.
  ///
  /// In zh, this message translates to:
  /// **'離開作答畫面（切換 App、分頁或視窗）的時間與次數'**
  String get examMonitorGateLeave;

  /// No description provided for @examMonitorGateDevices.
  ///
  /// In zh, this message translates to:
  /// **'是否在多台裝置開啟同一份考卷'**
  String get examMonitorGateDevices;

  /// No description provided for @examMonitorGateDeviceType.
  ///
  /// In zh, this message translates to:
  /// **'裝置類型：僅記錄平台與瀏覽器種類（例如「Web · Windows · Chrome」「iOS App」），不記錄裝置型號或完整的瀏覽器資訊'**
  String get examMonitorGateDeviceType;

  /// No description provided for @examMonitorGateNoAction.
  ///
  /// In zh, this message translates to:
  /// **'以上紀錄僅供教師參考，不會因此自動交卷或扣分。'**
  String get examMonitorGateNoAction;

  /// No description provided for @examMonitorGateAccept.
  ///
  /// In zh, this message translates to:
  /// **'我已了解，開始作答'**
  String get examMonitorGateAccept;

  /// No description provided for @examMonitorGateClipboard.
  ///
  /// In zh, this message translates to:
  /// **'網頁版：在作答頁面貼上、複製或剪下的次數（不記錄內容）；貼上本考卷內複製的文字時會另行註明，不列為可疑'**
  String get examMonitorGateClipboard;

  /// No description provided for @examMonitorGateBlur.
  ///
  /// In zh, this message translates to:
  /// **'網頁版：瀏覽器視窗失去焦點的次數與時間長度（僅記錄，不列為可疑）'**
  String get examMonitorGateBlur;

  /// No description provided for @examMonitorGateFullscreen.
  ///
  /// In zh, this message translates to:
  /// **'網頁版：本次考試要求全螢幕作答。未處於全螢幕時，題目會被遮蔽，計時仍會持續；離開全螢幕及未處於全螢幕的時間會列入紀錄。'**
  String get examMonitorGateFullscreen;

  /// No description provided for @examMonitorGateDesktop.
  ///
  /// In zh, this message translates to:
  /// **'電腦版 App：視窗失去焦點的次數與時間長度（僅記錄，不列為可疑）'**
  String get examMonitorGateDesktop;

  /// No description provided for @examMonitorGatePicker.
  ///
  /// In zh, this message translates to:
  /// **'使用 UniCou 的相機、相簿或檔案視窗上傳作答的次數與時間：不視為離開，也不列為可疑；單次超過 2 分鐘時，會記錄為離開或視窗失焦'**
  String get examMonitorGatePicker;

  /// No description provided for @examMonitorFullscreenSetting.
  ///
  /// In zh, this message translates to:
  /// **'網頁作答時要求全螢幕'**
  String get examMonitorFullscreenSetting;

  /// No description provided for @examMonitorFullscreenSettingHint.
  ///
  /// In zh, this message translates to:
  /// **'預設關閉，僅適用網頁版。未處於全螢幕時，題目會被遮蔽，計時與答案儲存持續進行，相關時間會列入紀錄。瀏覽器不支援全螢幕（例如 iPhone 的 Safari）或兩次未能進入時，題目仍會正常顯示，並留下紀錄。不適用於 App、Safe Exam Browser 與 Take a Test。'**
  String get examMonitorFullscreenSettingHint;

  /// No description provided for @sebMonitorTitle.
  ///
  /// In zh, this message translates to:
  /// **'作答監控'**
  String get sebMonitorTitle;

  /// No description provided for @sebMonitorHelp.
  ///
  /// In zh, this message translates to:
  /// **'與考試設定中的「作答監控」為同一設定。僅記錄供教師參考，不會自動處置。'**
  String get sebMonitorHelp;

  /// No description provided for @sebMonitorLocked.
  ///
  /// In zh, this message translates to:
  /// **'考卷已開放，無法變更作答監控與全螢幕設定；其他設定仍可儲存。'**
  String get sebMonitorLocked;

  /// No description provided for @examFullscreenEnter.
  ///
  /// In zh, this message translates to:
  /// **'進入全螢幕'**
  String get examFullscreenEnter;

  /// No description provided for @examMonitorSignalPaste.
  ///
  /// In zh, this message translates to:
  /// **'貼上'**
  String get examMonitorSignalPaste;

  /// No description provided for @examMonitorSignalCopy.
  ///
  /// In zh, this message translates to:
  /// **'複製'**
  String get examMonitorSignalCopy;

  /// No description provided for @examMonitorSignalCut.
  ///
  /// In zh, this message translates to:
  /// **'剪下'**
  String get examMonitorSignalCut;

  /// No description provided for @examMonitorSignalFullscreenExit.
  ///
  /// In zh, this message translates to:
  /// **'離開全螢幕'**
  String get examMonitorSignalFullscreenExit;

  /// No description provided for @examMonitorSignalBlur.
  ///
  /// In zh, this message translates to:
  /// **'視窗失焦'**
  String get examMonitorSignalBlur;

  /// No description provided for @examMonitorSignalMultiWindow.
  ///
  /// In zh, this message translates to:
  /// **'分割畫面'**
  String get examMonitorSignalMultiWindow;

  /// No description provided for @examMonitorSignalScreenshot.
  ///
  /// In zh, this message translates to:
  /// **'截圖'**
  String get examMonitorSignalScreenshot;

  /// No description provided for @examMonitorSignalRecording.
  ///
  /// In zh, this message translates to:
  /// **'螢幕錄影或投放'**
  String get examMonitorSignalRecording;

  /// No description provided for @examMonitorSignalCount.
  ///
  /// In zh, this message translates to:
  /// **'{label} {count} 次'**
  String examMonitorSignalCount(String label, int count);

  /// No description provided for @examMonitorPickerLeave.
  ///
  /// In zh, this message translates to:
  /// **'在相機或檔案視窗開始'**
  String get examMonitorPickerLeave;

  /// No description provided for @examMonitorNotEnabled.
  ///
  /// In zh, this message translates to:
  /// **'這份考卷沒有開啟作答監控'**
  String get examMonitorNotEnabled;

  /// No description provided for @examMonitorStatRoster.
  ///
  /// In zh, this message translates to:
  /// **'應考人數'**
  String get examMonitorStatRoster;

  /// No description provided for @examMonitorStatNotEntered.
  ///
  /// In zh, this message translates to:
  /// **'尚未開始'**
  String get examMonitorStatNotEntered;

  /// No description provided for @examMonitorStatEntered.
  ///
  /// In zh, this message translates to:
  /// **'已開啟考卷'**
  String get examMonitorStatEntered;

  /// No description provided for @examMonitorStatSuspicious.
  ///
  /// In zh, this message translates to:
  /// **'可疑動態'**
  String get examMonitorStatSuspicious;

  /// No description provided for @examMonitorStatSubmitted.
  ///
  /// In zh, this message translates to:
  /// **'已交卷'**
  String get examMonitorStatSubmitted;

  /// No description provided for @examMonitorStateNotEntered.
  ///
  /// In zh, this message translates to:
  /// **'未進入'**
  String get examMonitorStateNotEntered;

  /// No description provided for @examMonitorStateInProgress.
  ///
  /// In zh, this message translates to:
  /// **'作答中'**
  String get examMonitorStateInProgress;

  /// No description provided for @examMonitorStateSubmitted.
  ///
  /// In zh, this message translates to:
  /// **'已交卷'**
  String get examMonitorStateSubmitted;

  /// No description provided for @examMonitorAwayMarker.
  ///
  /// In zh, this message translates to:
  /// **'離開作答畫面'**
  String get examMonitorAwayMarker;

  /// No description provided for @examMonitorClassTitle.
  ///
  /// In zh, this message translates to:
  /// **'全班學生狀態'**
  String get examMonitorClassTitle;

  /// No description provided for @examMonitorAlerts.
  ///
  /// In zh, this message translates to:
  /// **'即時警示動態'**
  String get examMonitorAlerts;

  /// No description provided for @examMonitorOnlySuspicious.
  ///
  /// In zh, this message translates to:
  /// **'僅顯示可疑'**
  String get examMonitorOnlySuspicious;

  /// No description provided for @examMonitorColState.
  ///
  /// In zh, this message translates to:
  /// **'狀態'**
  String get examMonitorColState;

  /// No description provided for @examMonitorColDevice.
  ///
  /// In zh, this message translates to:
  /// **'裝置類型'**
  String get examMonitorColDevice;

  /// No description provided for @examMonitorDeviceWeb.
  ///
  /// In zh, this message translates to:
  /// **'Web'**
  String get examMonitorDeviceWeb;

  /// No description provided for @examMonitorDeviceIosApp.
  ///
  /// In zh, this message translates to:
  /// **'iOS App'**
  String get examMonitorDeviceIosApp;

  /// No description provided for @examMonitorDeviceAndroidApp.
  ///
  /// In zh, this message translates to:
  /// **'Android App'**
  String get examMonitorDeviceAndroidApp;

  /// No description provided for @examMonitorDeviceMacosApp.
  ///
  /// In zh, this message translates to:
  /// **'macOS App'**
  String get examMonitorDeviceMacosApp;

  /// No description provided for @examMonitorDeviceWindowsApp.
  ///
  /// In zh, this message translates to:
  /// **'Windows App'**
  String get examMonitorDeviceWindowsApp;

  /// No description provided for @examMonitorDeviceUnknown.
  ///
  /// In zh, this message translates to:
  /// **'—'**
  String get examMonitorDeviceUnknown;

  /// No description provided for @examMonitorDeviceListJoin.
  ///
  /// In zh, this message translates to:
  /// **'、'**
  String get examMonitorDeviceListJoin;

  /// No description provided for @examMonitorDeviceOsWindows.
  ///
  /// In zh, this message translates to:
  /// **'Windows'**
  String get examMonitorDeviceOsWindows;

  /// No description provided for @examMonitorDeviceOsMacos.
  ///
  /// In zh, this message translates to:
  /// **'macOS'**
  String get examMonitorDeviceOsMacos;

  /// No description provided for @examMonitorDeviceOsLinux.
  ///
  /// In zh, this message translates to:
  /// **'Linux'**
  String get examMonitorDeviceOsLinux;

  /// No description provided for @examMonitorDeviceOsChromeos.
  ///
  /// In zh, this message translates to:
  /// **'ChromeOS'**
  String get examMonitorDeviceOsChromeos;

  /// No description provided for @examMonitorDeviceOsIos.
  ///
  /// In zh, this message translates to:
  /// **'iOS'**
  String get examMonitorDeviceOsIos;

  /// No description provided for @examMonitorDeviceOsAndroid.
  ///
  /// In zh, this message translates to:
  /// **'Android'**
  String get examMonitorDeviceOsAndroid;

  /// No description provided for @examMonitorDeviceBrowserChrome.
  ///
  /// In zh, this message translates to:
  /// **'Chrome'**
  String get examMonitorDeviceBrowserChrome;

  /// No description provided for @examMonitorDeviceBrowserEdge.
  ///
  /// In zh, this message translates to:
  /// **'Edge'**
  String get examMonitorDeviceBrowserEdge;

  /// No description provided for @examMonitorDeviceBrowserFirefox.
  ///
  /// In zh, this message translates to:
  /// **'Firefox'**
  String get examMonitorDeviceBrowserFirefox;

  /// No description provided for @examMonitorDeviceBrowserSafari.
  ///
  /// In zh, this message translates to:
  /// **'Safari'**
  String get examMonitorDeviceBrowserSafari;

  /// No description provided for @examMonitorDeviceBrowserOpera.
  ///
  /// In zh, this message translates to:
  /// **'Opera'**
  String get examMonitorDeviceBrowserOpera;

  /// No description provided for @examMonitorDeviceBrowserSamsung.
  ///
  /// In zh, this message translates to:
  /// **'Samsung Internet'**
  String get examMonitorDeviceBrowserSamsung;

  /// No description provided for @examMonitorRemoved.
  ///
  /// In zh, this message translates to:
  /// **'已不在課程中'**
  String get examMonitorRemoved;

  /// No description provided for @examMonitorNoStudents.
  ///
  /// In zh, this message translates to:
  /// **'沒有符合的學生'**
  String get examMonitorNoStudents;

  /// No description provided for @examMonitorColLeaves.
  ///
  /// In zh, this message translates to:
  /// **'離開次數'**
  String get examMonitorColLeaves;

  /// No description provided for @examMonitorColSuspicious.
  ///
  /// In zh, this message translates to:
  /// **'可疑次數'**
  String get examMonitorColSuspicious;

  /// No description provided for @examMonitorColAway.
  ///
  /// In zh, this message translates to:
  /// **'累計離開'**
  String get examMonitorColAway;

  /// No description provided for @examMonitorDeviceTime.
  ///
  /// In zh, this message translates to:
  /// **'裝置時間 {time}'**
  String examMonitorDeviceTime(String time);

  /// No description provided for @examMonitorLatest.
  ///
  /// In zh, this message translates to:
  /// **'最新：{text}'**
  String examMonitorLatest(String text);

  /// No description provided for @examMonitorTruncated.
  ///
  /// In zh, this message translates to:
  /// **'僅顯示最近 {n} 則動態'**
  String examMonitorTruncated(int n);

  /// No description provided for @examMonitorSeconds.
  ///
  /// In zh, this message translates to:
  /// **'{n} 秒'**
  String examMonitorSeconds(int n);

  /// No description provided for @examMonitorMinutes.
  ///
  /// In zh, this message translates to:
  /// **'{m} 分 {s} 秒'**
  String examMonitorMinutes(int m, int s);

  /// No description provided for @err_exam_errMonitorClosed.
  ///
  /// In zh, this message translates to:
  /// **'考卷已結束，不再記錄離開作答畫面'**
  String get err_exam_errMonitorClosed;

  /// No description provided for @err_exam_errMonitorOff.
  ///
  /// In zh, this message translates to:
  /// **'這份考卷沒有開啟作答監控，不會記錄'**
  String get err_exam_errMonitorOff;

  /// No description provided for @err_exam_errAlreadySubmitted.
  ///
  /// In zh, this message translates to:
  /// **'此學生已交卷，且本考試不允許修改答案，無法再延長作答時間'**
  String get err_exam_errAlreadySubmitted;

  /// No description provided for @err_exam_errEverRevealed.
  ///
  /// In zh, this message translates to:
  /// **'本輪結果曾公布，僅能縮短或刪除個別時段'**
  String get err_exam_errEverRevealed;

  /// No description provided for @err_exam_errItemNotAssigned.
  ///
  /// In zh, this message translates to:
  /// **'考卷中包含不屬於你的題目。請重新整理頁面後再交卷。'**
  String get err_exam_errItemNotAssigned;

  /// No description provided for @err_exam_errMakeupOpen.
  ///
  /// In zh, this message translates to:
  /// **'補考進行中，目前無法執行此操作'**
  String get err_exam_errMakeupOpen;

  /// No description provided for @err_exam_errMonitorSubmitted.
  ///
  /// In zh, this message translates to:
  /// **'已交卷，不再記錄離開作答畫面'**
  String get err_exam_errMonitorSubmitted;

  /// No description provided for @err_exam_errNotStudent.
  ///
  /// In zh, this message translates to:
  /// **'對象不是本課程的學生'**
  String get err_exam_errNotStudent;

  /// No description provided for @err_exam_errWindowExpired.
  ///
  /// In zh, this message translates to:
  /// **'考試已結束，無法再延長作答時間。請改為設定補考時段。'**
  String get err_exam_errWindowExpired;

  /// No description provided for @err_exam_errWindowsPending.
  ///
  /// In zh, this message translates to:
  /// **'仍有學生的延時或補考尚未結束，請於結束後再公布或重設'**
  String get err_exam_errWindowsPending;

  /// No description provided for @v_exam_validation_drawGroups.
  ///
  /// In zh, this message translates to:
  /// **'抽題組設定不正確（代號限小寫英數、- 或 _，最多 16 字，不可重複，最多 20 組）'**
  String get v_exam_validation_drawGroups;

  /// No description provided for @v_exam_validation_drawPick.
  ///
  /// In zh, this message translates to:
  /// **'每人抽題數須介於 1 與該組題數之間'**
  String get v_exam_validation_drawPick;

  /// No description provided for @v_exam_validation_drawPoints.
  ///
  /// In zh, this message translates to:
  /// **'同一抽題組的題目配分必須相同'**
  String get v_exam_validation_drawPoints;

  /// No description provided for @v_exam_validation_drawGroupUnknown.
  ///
  /// In zh, this message translates to:
  /// **'題目指定的抽題組不存在'**
  String get v_exam_validation_drawGroupUnknown;

  /// No description provided for @v_exam_validation_windowExtra.
  ///
  /// In zh, this message translates to:
  /// **'延長時間不正確（分鐘與倍率擇一，倍率 110%～300%）'**
  String get v_exam_validation_windowExtra;

  /// No description provided for @v_exam_validation_windowMultiplier.
  ///
  /// In zh, this message translates to:
  /// **'不限時的考卷無法使用倍率延長'**
  String get v_exam_validation_windowMultiplier;

  /// No description provided for @v_exam_validation_windowRange.
  ///
  /// In zh, this message translates to:
  /// **'補考時段不正確（結束須晚於開始，最長 3 小時，60 天內）'**
  String get v_exam_validation_windowRange;

  /// No description provided for @v_exam_validation_windowEmpty.
  ///
  /// In zh, this message translates to:
  /// **'請設定延長時間或補考時段'**
  String get v_exam_validation_windowEmpty;

  /// No description provided for @v_exam_validation_windowReason.
  ///
  /// In zh, this message translates to:
  /// **'請選擇原因'**
  String get v_exam_validation_windowReason;

  /// No description provided for @v_exam_validation_windowNote.
  ///
  /// In zh, this message translates to:
  /// **'備註最多 200 字'**
  String get v_exam_validation_windowNote;

  /// No description provided for @v_exam_validation_windowUsers.
  ///
  /// In zh, this message translates to:
  /// **'請選擇 1～200 位不重複的學生'**
  String get v_exam_validation_windowUsers;

  /// No description provided for @v_monitor_validation_events.
  ///
  /// In zh, this message translates to:
  /// **'作答監控紀錄格式不正確，請更新 App 後再試'**
  String get v_monitor_validation_events;

  /// No description provided for @reminderTitle.
  ///
  /// In zh, this message translates to:
  /// **'上課前提醒'**
  String get reminderTitle;

  /// No description provided for @reminderSwitch.
  ///
  /// In zh, this message translates to:
  /// **'上課前提醒我'**
  String get reminderSwitch;

  /// No description provided for @reminderHelp.
  ///
  /// In zh, this message translates to:
  /// **'包含自行新增的課程。此設定僅適用於本裝置與目前登入的帳號。'**
  String get reminderHelp;

  /// No description provided for @reminderLead.
  ///
  /// In zh, this message translates to:
  /// **'{minutes} 分鐘'**
  String reminderLead(int minutes);

  /// No description provided for @reminderBody.
  ///
  /// In zh, this message translates to:
  /// **'{minutes} 分鐘後上課（{time}）'**
  String reminderBody(int minutes, String time);

  /// No description provided for @reminderBodyAt.
  ///
  /// In zh, this message translates to:
  /// **'{minutes} 分鐘後上課（{time}，{location}）'**
  String reminderBodyAt(int minutes, String time, String location);

  /// No description provided for @reminderChannelName.
  ///
  /// In zh, this message translates to:
  /// **'上課提醒'**
  String get reminderChannelName;

  /// No description provided for @reminderChannelDescription.
  ///
  /// In zh, this message translates to:
  /// **'每堂課開始前的提醒'**
  String get reminderChannelDescription;

  /// No description provided for @reminderPermissionDenied.
  ///
  /// In zh, this message translates to:
  /// **'沒有通知權限，請到系統設定允許 UniCou 傳送通知'**
  String get reminderPermissionDenied;

  /// No description provided for @reminderUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'上課提醒由手機 App 在裝置上排程，網頁版不支援。請在 iOS 或 Android 的 UniCou App 開啟。'**
  String get reminderUnsupported;

  /// No description provided for @pushChannelName.
  ///
  /// In zh, this message translates to:
  /// **'課程通知'**
  String get pushChannelName;

  /// No description provided for @pushChannelDescription.
  ///
  /// In zh, this message translates to:
  /// **'公告、題目開放作答等課程消息'**
  String get pushChannelDescription;

  /// No description provided for @notifyPermissionOff.
  ///
  /// In zh, this message translates to:
  /// **'UniCou 通知已於系統設定中關閉，即使開啟此處開關也無法接收通知。'**
  String get notifyPermissionOff;

  /// No description provided for @notifyOpenSettings.
  ///
  /// In zh, this message translates to:
  /// **'前往系統設定'**
  String get notifyOpenSettings;

  /// No description provided for @webPushTitle.
  ///
  /// In zh, this message translates to:
  /// **'瀏覽器通知'**
  String get webPushTitle;

  /// No description provided for @webPushHelp.
  ///
  /// In zh, this message translates to:
  /// **'公告、題目開放等通知將傳送至此瀏覽器（包含已安裝的網頁 App）。每個瀏覽器須分別開啟。'**
  String get webPushHelp;

  /// No description provided for @webPushEnable.
  ///
  /// In zh, this message translates to:
  /// **'開啟通知'**
  String get webPushEnable;

  /// No description provided for @webPushOn.
  ///
  /// In zh, this message translates to:
  /// **'此瀏覽器已開啟通知'**
  String get webPushOn;

  /// No description provided for @webPushBlocked.
  ///
  /// In zh, this message translates to:
  /// **'瀏覽器已封鎖 UniCou 的通知。請在網址列旁的網站設定允許通知，再重新整理頁面。'**
  String get webPushBlocked;

  /// No description provided for @webPushFailed.
  ///
  /// In zh, this message translates to:
  /// **'無法開啟通知，請稍後再試。'**
  String get webPushFailed;

  /// No description provided for @calendarFeedTitle.
  ///
  /// In zh, this message translates to:
  /// **'行事曆訂閱'**
  String get calendarFeedTitle;

  /// No description provided for @calendarFeedHelp.
  ///
  /// In zh, this message translates to:
  /// **'產生個人訂閱網址後，可在 Google 日曆、Apple 行事曆或 Outlook 訂閱課表（含自行新增的課程）。課表會顯示為每週重複的活動，並自動更新。'**
  String get calendarFeedHelp;

  /// No description provided for @calendarFeedEnable.
  ///
  /// In zh, this message translates to:
  /// **'產生訂閱網址'**
  String get calendarFeedEnable;

  /// No description provided for @calendarFeedUrl.
  ///
  /// In zh, this message translates to:
  /// **'訂閱網址'**
  String get calendarFeedUrl;

  /// No description provided for @calendarFeedCopy.
  ///
  /// In zh, this message translates to:
  /// **'複製網址'**
  String get calendarFeedCopy;

  /// No description provided for @calendarFeedSubscribe.
  ///
  /// In zh, this message translates to:
  /// **'加入行事曆'**
  String get calendarFeedSubscribe;

  /// No description provided for @calendarFeedPrivacy.
  ///
  /// In zh, this message translates to:
  /// **'任何取得此網址的人皆可查看你的課表，請勿公開分享。如網址外流，請重設網址。'**
  String get calendarFeedPrivacy;

  /// No description provided for @calendarFeedLastFetched.
  ///
  /// In zh, this message translates to:
  /// **'行事曆最近讀取：{time}'**
  String calendarFeedLastFetched(String time);

  /// No description provided for @calendarFeedAssignments.
  ///
  /// In zh, this message translates to:
  /// **'包含作業截止日'**
  String get calendarFeedAssignments;

  /// No description provided for @calendarFeedUrlHidden.
  ///
  /// In zh, this message translates to:
  /// **'基於安全考量，訂閱網址僅於產生或重設時顯示一次，已加入行事曆的訂閱可繼續使用。如需再次取得網址，請點選「重設網址」；重設後須重新訂閱。'**
  String get calendarFeedUrlHidden;

  /// No description provided for @calendarFeedReset.
  ///
  /// In zh, this message translates to:
  /// **'重設網址'**
  String get calendarFeedReset;

  /// No description provided for @calendarFeedResetConfirm.
  ///
  /// In zh, this message translates to:
  /// **'重設後，原網址將立即失效，已訂閱的行事曆須以新網址重新訂閱。確定要重設嗎？'**
  String get calendarFeedResetConfirm;

  /// No description provided for @calendarFeedDisable.
  ///
  /// In zh, this message translates to:
  /// **'停用訂閱'**
  String get calendarFeedDisable;

  /// No description provided for @calendarFeedDisableConfirm.
  ///
  /// In zh, this message translates to:
  /// **'停用後，網址將失效，行事曆不再更新。之後可重新產生網址。確定要停用嗎？'**
  String get calendarFeedDisableConfirm;

  /// No description provided for @calendarFeedOpenFailed.
  ///
  /// In zh, this message translates to:
  /// **'找不到可以開啟的行事曆 App，請複製網址後在行事曆中手動訂閱'**
  String get calendarFeedOpenFailed;

  /// No description provided for @err_calendar_errFeedNotFound.
  ///
  /// In zh, this message translates to:
  /// **'行事曆訂閱網址無效或已停用，請重新產生訂閱網址'**
  String get err_calendar_errFeedNotFound;

  /// No description provided for @gradingSourceAuto.
  ///
  /// In zh, this message translates to:
  /// **'自動'**
  String get gradingSourceAuto;

  /// No description provided for @gradingSourceManual.
  ///
  /// In zh, this message translates to:
  /// **'人工'**
  String get gradingSourceManual;

  /// No description provided for @examKeyLabel.
  ///
  /// In zh, this message translates to:
  /// **'正確答案（選填）'**
  String get examKeyLabel;

  /// No description provided for @examKeyHint.
  ///
  /// In zh, this message translates to:
  /// **'每行輸入一個可接受的答案。不分大小寫，忽略前後空白，中間空白須完全相同。留空則由教師人工批改。'**
  String get examKeyHint;

  /// No description provided for @examKeyEdit.
  ///
  /// In zh, this message translates to:
  /// **'設定正確答案'**
  String get examKeyEdit;

  /// No description provided for @examKeyNone.
  ///
  /// In zh, this message translates to:
  /// **'未設正確答案：人工批改'**
  String get examKeyNone;

  /// No description provided for @examKeyShown.
  ///
  /// In zh, this message translates to:
  /// **'正確答案：{answers}'**
  String examKeyShown(String answers);

  /// No description provided for @examKeyRegradeNote.
  ///
  /// In zh, this message translates to:
  /// **'儲存後將重新計算本輪所有自動計分的答案，人工評分不受影響。'**
  String get examKeyRegradeNote;

  /// No description provided for @examKeySaved.
  ///
  /// In zh, this message translates to:
  /// **'已重算 {regraded} 筆，保留 {kept} 筆人工分數'**
  String examKeySaved(int regraded, int kept);

  /// No description provided for @err_exam_errKeyWhileOpen.
  ///
  /// In zh, this message translates to:
  /// **'考試開放期間無法修改正確答案。請於考試結束後修改，系統將自動重新計算分數。'**
  String get err_exam_errKeyWhileOpen;

  /// No description provided for @v_exam_validation_keyText.
  ///
  /// In zh, this message translates to:
  /// **'正確答案格式不正確'**
  String get v_exam_validation_keyText;

  /// No description provided for @v_exam_validation_keyTooLong.
  ///
  /// In zh, this message translates to:
  /// **'正確答案長度超過上限，請縮短後再試'**
  String get v_exam_validation_keyTooLong;

  /// No description provided for @v_exam_validation_keyTextOnly.
  ///
  /// In zh, this message translates to:
  /// **'僅文字作答的問答題可設定正確答案'**
  String get v_exam_validation_keyTextOnly;

  /// No description provided for @v_exam_validation_keyTooManyAnswers.
  ///
  /// In zh, this message translates to:
  /// **'可接受答案最多 20 個'**
  String get v_exam_validation_keyTooManyAnswers;

  /// No description provided for @v_exam_validation_keyExamOnly.
  ///
  /// In zh, this message translates to:
  /// **'僅計分考卷的問答題可設定正確答案'**
  String get v_exam_validation_keyExamOnly;

  /// No description provided for @v_exam_validation_titleRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入考卷標題'**
  String get v_exam_validation_titleRequired;

  /// No description provided for @pickTitle.
  ///
  /// In zh, this message translates to:
  /// **'從其他課程加入題目'**
  String get pickTitle;

  /// No description provided for @pickSourceHint.
  ///
  /// In zh, this message translates to:
  /// **'僅列出同一學校中，你擔任教師或助教的課程（包含已封存課程）'**
  String get pickSourceHint;

  /// No description provided for @pickSourceArchived.
  ///
  /// In zh, this message translates to:
  /// **'已封存'**
  String get pickSourceArchived;

  /// No description provided for @pickNoSources.
  ///
  /// In zh, this message translates to:
  /// **'沒有可挑題的課程：需要是同一學校、你擔任教師或助教的其他課程'**
  String get pickNoSources;

  /// No description provided for @pickAllFolders.
  ///
  /// In zh, this message translates to:
  /// **'全部章節'**
  String get pickAllFolders;

  /// No description provided for @pickSearch.
  ///
  /// In zh, this message translates to:
  /// **'搜尋題目或標籤'**
  String get pickSearch;

  /// No description provided for @pickItemCount.
  ///
  /// In zh, this message translates to:
  /// **'{n} 題'**
  String pickItemCount(int n);

  /// No description provided for @pickHasPictures.
  ///
  /// In zh, this message translates to:
  /// **'含圖片（會複製到本課程）'**
  String get pickHasPictures;

  /// No description provided for @pickAdd.
  ///
  /// In zh, this message translates to:
  /// **'加入 {n} 題'**
  String pickAdd(int n);

  /// No description provided for @err_courses_errCrossSchool.
  ///
  /// In zh, this message translates to:
  /// **'僅能從同一學校的課程複製題目'**
  String get err_courses_errCrossSchool;

  /// No description provided for @v_courses_validation_pickItemNotFound.
  ///
  /// In zh, this message translates to:
  /// **'有題目已不存在，請重新選擇'**
  String get v_courses_validation_pickItemNotFound;

  /// No description provided for @v_courses_validation_pickSameCourse.
  ///
  /// In zh, this message translates to:
  /// **'請選擇其他課程'**
  String get v_courses_validation_pickSameCourse;

  /// No description provided for @v_courses_validation_copyTooManyFiles.
  ///
  /// In zh, this message translates to:
  /// **'一次複製的圖片與詳解檔過多（最多 100 個），請分次加入'**
  String get v_courses_validation_copyTooManyFiles;

  /// No description provided for @v_courses_validation_copyFilesTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'一次複製的圖片與詳解檔過大（最多 200 MB），請分次加入'**
  String get v_courses_validation_copyFilesTooLarge;

  /// No description provided for @notifyExamMakeup.
  ///
  /// In zh, this message translates to:
  /// **'我的考卷補考開始'**
  String get notifyExamMakeup;

  /// No description provided for @appUpdateMinVersion.
  ///
  /// In zh, this message translates to:
  /// **'最低版本：{version}'**
  String appUpdateMinVersion(String version);

  /// No description provided for @appUpdateLater.
  ///
  /// In zh, this message translates to:
  /// **'稍後'**
  String get appUpdateLater;

  /// No description provided for @appUpdateReload.
  ///
  /// In zh, this message translates to:
  /// **'重新整理'**
  String get appUpdateReload;

  /// No description provided for @updateNow.
  ///
  /// In zh, this message translates to:
  /// **'更新'**
  String get updateNow;

  /// No description provided for @updateNeededTitle.
  ///
  /// In zh, this message translates to:
  /// **'請更新 UniCou'**
  String get updateNeededTitle;

  /// No description provided for @updateNeededMessage.
  ///
  /// In zh, this message translates to:
  /// **'目前版本不支援此頁面，請更新 UniCou。'**
  String get updateNeededMessage;

  /// No description provided for @updateNeededWebMessage.
  ///
  /// In zh, this message translates to:
  /// **'目前版本不支援此頁面，請重新整理。'**
  String get updateNeededWebMessage;

  /// No description provided for @updateNeededHint.
  ///
  /// In zh, this message translates to:
  /// **'更新後仍看到這個畫面，表示連結可能有誤。'**
  String get updateNeededHint;

  /// No description provided for @updateGoHome.
  ///
  /// In zh, this message translates to:
  /// **'回首頁'**
  String get updateGoHome;

  /// No description provided for @updateRequiredMessage.
  ///
  /// In zh, this message translates to:
  /// **'這個版本已停止支援，請更新 UniCou。'**
  String get updateRequiredMessage;

  /// No description provided for @updateRequiredWebMessage.
  ///
  /// In zh, this message translates to:
  /// **'這個版本已停止支援，請重新整理。'**
  String get updateRequiredWebMessage;

  /// No description provided for @updateContinue.
  ///
  /// In zh, this message translates to:
  /// **'暫時繼續使用'**
  String get updateContinue;

  /// No description provided for @updateReady.
  ///
  /// In zh, this message translates to:
  /// **'新版本已下載完成'**
  String get updateReady;

  /// No description provided for @updateAvailable.
  ///
  /// In zh, this message translates to:
  /// **'有新版本 {version}'**
  String updateAvailable(String version);

  /// No description provided for @updateRestart.
  ///
  /// In zh, this message translates to:
  /// **'重新啟動'**
  String get updateRestart;

  /// No description provided for @actKindNeedsUpdate.
  ///
  /// In zh, this message translates to:
  /// **'這是新類型的活動，請更新 App（網頁版重新整理）後再開啟。'**
  String get actKindNeedsUpdate;

  /// No description provided for @examMakeupTag.
  ///
  /// In zh, this message translates to:
  /// **'補考時段'**
  String get examMakeupTag;

  /// No description provided for @examExtraIncluded.
  ///
  /// In zh, this message translates to:
  /// **'含延長 {minutes} 分鐘'**
  String examExtraIncluded(int minutes);

  /// No description provided for @examExtraAfterEnd.
  ///
  /// In zh, this message translates to:
  /// **'教師結束作答後，你仍有 {minutes} 分鐘作答時間'**
  String examExtraAfterEnd(int minutes);

  /// No description provided for @examMakeupTitle.
  ///
  /// In zh, this message translates to:
  /// **'補考時段'**
  String get examMakeupTitle;

  /// No description provided for @examMakeupStartsAt.
  ///
  /// In zh, this message translates to:
  /// **'補考開始時間：{time}'**
  String examMakeupStartsAt(String time);

  /// No description provided for @examMakeupHint.
  ///
  /// In zh, this message translates to:
  /// **'時間到會自動開放作答，屆時再開啟這份考卷即可。'**
  String get examMakeupHint;

  /// No description provided for @examTimeUpTitle.
  ///
  /// In zh, this message translates to:
  /// **'作答時間已結束'**
  String get examTimeUpTitle;

  /// No description provided for @examTimeUpNotHandedIn.
  ///
  /// In zh, this message translates to:
  /// **'你未於作答時間內交卷。結果公布後可在此查看。'**
  String get examTimeUpNotHandedIn;

  /// No description provided for @examWindowsTitle.
  ///
  /// In zh, this message translates to:
  /// **'個別時段'**
  String get examWindowsTitle;

  /// No description provided for @examMonitorOnlyMakeup.
  ///
  /// In zh, this message translates to:
  /// **'僅顯示補考中'**
  String get examMonitorOnlyMakeup;

  /// No description provided for @examMonitorStatWindowsActive.
  ///
  /// In zh, this message translates to:
  /// **'延時／補考中'**
  String get examMonitorStatWindowsActive;

  /// No description provided for @examMonitorStatWindowsPending.
  ///
  /// In zh, this message translates to:
  /// **'待補考'**
  String get examMonitorStatWindowsPending;

  /// No description provided for @examMonitorCapped.
  ///
  /// In zh, this message translates to:
  /// **'已達紀錄上限，之後的離開不再記錄'**
  String get examMonitorCapped;

  /// No description provided for @examWindowStateExtended.
  ///
  /// In zh, this message translates to:
  /// **'延時中'**
  String get examWindowStateExtended;

  /// No description provided for @examWindowStateMakeup.
  ///
  /// In zh, this message translates to:
  /// **'補考中'**
  String get examWindowStateMakeup;

  /// No description provided for @examWindowStatePending.
  ///
  /// In zh, this message translates to:
  /// **'待補考'**
  String get examWindowStatePending;

  /// No description provided for @examDrawGroups.
  ///
  /// In zh, this message translates to:
  /// **'抽題組'**
  String get examDrawGroups;

  /// No description provided for @examDrawGroupsHint.
  ///
  /// In zh, this message translates to:
  /// **'系統從同組題目中為每位學生隨機抽題，題目不同但總分相同。同組題目的配分必須相同；考卷開放後無法變更。'**
  String get examDrawGroupsHint;

  /// No description provided for @examDrawGroupTitle.
  ///
  /// In zh, this message translates to:
  /// **'組名（僅教師與助教可見）'**
  String get examDrawGroupTitle;

  /// No description provided for @examDrawGroupDefaultName.
  ///
  /// In zh, this message translates to:
  /// **'抽題組 {n}'**
  String examDrawGroupDefaultName(int n);

  /// No description provided for @examDrawGroupRemove.
  ///
  /// In zh, this message translates to:
  /// **'刪除抽題組'**
  String get examDrawGroupRemove;

  /// No description provided for @examDrawGroupPick.
  ///
  /// In zh, this message translates to:
  /// **'每人抽'**
  String get examDrawGroupPick;

  /// No description provided for @examDrawGroupFewer.
  ///
  /// In zh, this message translates to:
  /// **'少抽一題'**
  String get examDrawGroupFewer;

  /// No description provided for @examDrawGroupMore.
  ///
  /// In zh, this message translates to:
  /// **'多抽一題'**
  String get examDrawGroupMore;

  /// No description provided for @examDrawGroupSummary.
  ///
  /// In zh, this message translates to:
  /// **'抽 {pick}／{count} 題 · 每題 {points} 分'**
  String examDrawGroupSummary(int pick, int count, String points);

  /// No description provided for @examDrawGroupSummaryNoPoints.
  ///
  /// In zh, this message translates to:
  /// **'抽 {pick}／{count} 題'**
  String examDrawGroupSummaryNoPoints(int pick, int count);

  /// No description provided for @examDrawGroupEmpty.
  ///
  /// In zh, this message translates to:
  /// **'這組尚無題目：請在題目中選擇這個抽題組'**
  String get examDrawGroupEmpty;

  /// No description provided for @examDrawGroupWhole.
  ///
  /// In zh, this message translates to:
  /// **'抽題數等於整組題數，每位學生都會取得該組的所有題目'**
  String get examDrawGroupWhole;

  /// No description provided for @examDrawGroupMixed.
  ///
  /// In zh, this message translates to:
  /// **'這組的題型不同，抽到的題目難度可能有差異'**
  String get examDrawGroupMixed;

  /// No description provided for @examDrawGroupAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增抽題組'**
  String get examDrawGroupAdd;

  /// No description provided for @examItemDrawGroup.
  ///
  /// In zh, this message translates to:
  /// **'抽題組'**
  String get examItemDrawGroup;

  /// No description provided for @examItemFixed.
  ///
  /// In zh, this message translates to:
  /// **'固定題（所有學生皆作答）'**
  String get examItemFixed;

  /// No description provided for @examPerStudent.
  ///
  /// In zh, this message translates to:
  /// **'每人 {count} 題、總分 {points} 分'**
  String examPerStudent(int count, String points);

  /// No description provided for @examWindowsHint.
  ///
  /// In zh, this message translates to:
  /// **'為個別學生延長作答時間或安排補考時段。僅適用於本輪；清除紀錄後須重新設定。'**
  String get examWindowsHint;

  /// No description provided for @examWindowsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無個別時段'**
  String get examWindowsEmpty;

  /// No description provided for @examWindowsAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增個別時段'**
  String get examWindowsAdd;

  /// No description provided for @examWindowEdit.
  ///
  /// In zh, this message translates to:
  /// **'編輯個別時段'**
  String get examWindowEdit;

  /// No description provided for @examWindowDelete.
  ///
  /// In zh, this message translates to:
  /// **'刪除個別時段'**
  String get examWindowDelete;

  /// No description provided for @examWindowDeleteConfirm.
  ///
  /// In zh, this message translates to:
  /// **'確定要刪除 {name} 的個別時段嗎？'**
  String examWindowDeleteConfirm(String name);

  /// No description provided for @examWindowSaved.
  ///
  /// In zh, this message translates to:
  /// **'已儲存個別時段'**
  String get examWindowSaved;

  /// No description provided for @examWindowDeleted.
  ///
  /// In zh, this message translates to:
  /// **'已刪除個別時段'**
  String get examWindowDeleted;

  /// No description provided for @examWindowStudents.
  ///
  /// In zh, this message translates to:
  /// **'學生'**
  String get examWindowStudents;

  /// No description provided for @examWindowSearch.
  ///
  /// In zh, this message translates to:
  /// **'搜尋姓名、學號或 Email'**
  String get examWindowSearch;

  /// No description provided for @examWindowSelected.
  ///
  /// In zh, this message translates to:
  /// **'已選 {count} 位'**
  String examWindowSelected(int count);

  /// No description provided for @examWindowNoStudents.
  ///
  /// In zh, this message translates to:
  /// **'請至少選一位學生'**
  String get examWindowNoStudents;

  /// No description provided for @examWindowBulkOverwrite.
  ///
  /// In zh, this message translates to:
  /// **'一次設定多位學生時，會取代他們原有的個別時段。'**
  String get examWindowBulkOverwrite;

  /// No description provided for @examWindowHasOne.
  ///
  /// In zh, this message translates to:
  /// **'已有個別時段'**
  String get examWindowHasOne;

  /// No description provided for @examWindowExtra.
  ///
  /// In zh, this message translates to:
  /// **'延長時間'**
  String get examWindowExtra;

  /// No description provided for @examWindowExtraNone.
  ///
  /// In zh, this message translates to:
  /// **'不延長'**
  String get examWindowExtraNone;

  /// No description provided for @examWindowExtraMinutes.
  ///
  /// In zh, this message translates to:
  /// **'分鐘'**
  String get examWindowExtraMinutes;

  /// No description provided for @examWindowExtraMultiplier.
  ///
  /// In zh, this message translates to:
  /// **'倍率'**
  String get examWindowExtraMultiplier;

  /// No description provided for @examWindowMinutes.
  ///
  /// In zh, this message translates to:
  /// **'延長分鐘數（1～180）'**
  String get examWindowMinutes;

  /// No description provided for @examWindowMultiplierLabel.
  ///
  /// In zh, this message translates to:
  /// **'作答時間倍率 %（110～300，5 的倍數）'**
  String get examWindowMultiplierLabel;

  /// No description provided for @examWindowMinutesInvalid.
  ///
  /// In zh, this message translates to:
  /// **'請輸入 1～180 的整數'**
  String get examWindowMinutesInvalid;

  /// No description provided for @examWindowMultiplierInvalid.
  ///
  /// In zh, this message translates to:
  /// **'請輸入 110～300 之間 5 的倍數'**
  String get examWindowMultiplierInvalid;

  /// No description provided for @examWindowMakeup.
  ///
  /// In zh, this message translates to:
  /// **'安排補考時段'**
  String get examWindowMakeup;

  /// No description provided for @examWindowMakeupLength.
  ///
  /// In zh, this message translates to:
  /// **'補考長度（分鐘，最多 180）'**
  String get examWindowMakeupLength;

  /// No description provided for @examWindowReason.
  ///
  /// In zh, this message translates to:
  /// **'原因'**
  String get examWindowReason;

  /// No description provided for @examWindowReasonAccommodation.
  ///
  /// In zh, this message translates to:
  /// **'特殊需求'**
  String get examWindowReasonAccommodation;

  /// No description provided for @examWindowReasonLeave.
  ///
  /// In zh, this message translates to:
  /// **'請假'**
  String get examWindowReasonLeave;

  /// No description provided for @examWindowReasonOther.
  ///
  /// In zh, this message translates to:
  /// **'其他'**
  String get examWindowReasonOther;

  /// No description provided for @examWindowNote.
  ///
  /// In zh, this message translates to:
  /// **'備註（僅教師與助教可見，最多 200 字）'**
  String get examWindowNote;

  /// No description provided for @examWindowEmptyInput.
  ///
  /// In zh, this message translates to:
  /// **'請設定延長時間或補考時段'**
  String get examWindowEmptyInput;

  /// No description provided for @examWindowMakeupOpenHint.
  ///
  /// In zh, this message translates to:
  /// **'補考進行中：現在新增的延長時間不適用於本次補考，補考學生僅適用補考時段。'**
  String get examWindowMakeupOpenHint;

  /// No description provided for @examWindowExtraText.
  ///
  /// In zh, this message translates to:
  /// **'延長 {minutes} 分鐘'**
  String examWindowExtraText(int minutes);

  /// No description provided for @examWindowMultiplierText.
  ///
  /// In zh, this message translates to:
  /// **'時間 ×{pct}%'**
  String examWindowMultiplierText(int pct);

  /// No description provided for @examWindowMakeupText.
  ///
  /// In zh, this message translates to:
  /// **'補考 {range}'**
  String examWindowMakeupText(String range);

  /// No description provided for @examWindowEndsAt.
  ///
  /// In zh, this message translates to:
  /// **'到 {time}'**
  String examWindowEndsAt(String time);

  /// No description provided for @examWindowInactive.
  ///
  /// In zh, this message translates to:
  /// **'已不在課程中'**
  String get examWindowInactive;

  /// No description provided for @examWindowStateClass.
  ///
  /// In zh, this message translates to:
  /// **'班級時段'**
  String get examWindowStateClass;

  /// No description provided for @examWindowStateEnded.
  ///
  /// In zh, this message translates to:
  /// **'已結束'**
  String get examWindowStateEnded;

  /// No description provided for @examWindowsNamesTitle.
  ///
  /// In zh, this message translates to:
  /// **'無法完成'**
  String get examWindowsNamesTitle;

  /// No description provided for @examWindowsLatestEnd.
  ///
  /// In zh, this message translates to:
  /// **'最晚的時段在 {time} 結束。'**
  String examWindowsLatestEnd(String time);

  /// No description provided for @examStopTitle.
  ///
  /// In zh, this message translates to:
  /// **'結束考試'**
  String get examStopTitle;

  /// No description provided for @examStopConfirm.
  ///
  /// In zh, this message translates to:
  /// **'結束後，所有學生將立即停止作答，畫面上的答案會自動交卷。確定要結束嗎？'**
  String get examStopConfirm;

  /// No description provided for @formCheckFields.
  ///
  /// In zh, this message translates to:
  /// **'尚未儲存，請修正標示的欄位'**
  String get formCheckFields;

  /// No description provided for @attMinutesRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入分鐘數'**
  String get attMinutesRequired;

  /// No description provided for @examStopExtended.
  ///
  /// In zh, this message translates to:
  /// **'以下學生有延長時間。結束班級時段後，仍可繼續作答至各自的結束時間：'**
  String get examStopExtended;

  /// No description provided for @examStopClassPeriod.
  ///
  /// In zh, this message translates to:
  /// **'結束班級時段'**
  String get examStopClassPeriod;

  /// No description provided for @examStopEveryone.
  ///
  /// In zh, this message translates to:
  /// **'全部結束'**
  String get examStopEveryone;

  /// No description provided for @examStopEveryoneConfirm.
  ///
  /// In zh, this message translates to:
  /// **'延時中的學生也將立即結束作答，未交卷者將以目前內容交卷。確定要結束所有學生的作答嗎？'**
  String get examStopEveryoneConfirm;

  /// No description provided for @examStopForceOnly.
  ///
  /// In zh, this message translates to:
  /// **'班級時段已結束，仍有學生於延長時間作答。是否立即結束所有學生的作答？'**
  String get examStopForceOnly;

  /// No description provided for @examResetWindowsTitle.
  ///
  /// In zh, this message translates to:
  /// **'仍有個別時段未結束'**
  String get examResetWindowsTitle;

  /// No description provided for @examResetWindows.
  ///
  /// In zh, this message translates to:
  /// **'以下學生的延時或補考尚未結束。仍要清除紀錄嗎？'**
  String get examResetWindows;

  /// No description provided for @examRevealPendingTitle.
  ///
  /// In zh, this message translates to:
  /// **'尚無法公布結果'**
  String get examRevealPendingTitle;

  /// No description provided for @examRevealPending.
  ///
  /// In zh, this message translates to:
  /// **'以下學生的延時或補考尚未結束，結束後才能公布結果：'**
  String get examRevealPending;

  /// No description provided for @examConsoleExtended.
  ///
  /// In zh, this message translates to:
  /// **'延時中 {count}'**
  String examConsoleExtended(int count);

  /// No description provided for @examConsoleMakeup.
  ///
  /// In zh, this message translates to:
  /// **'補考中 {count}'**
  String examConsoleMakeup(int count);

  /// No description provided for @examConsolePending.
  ///
  /// In zh, this message translates to:
  /// **'未結束時段 {count}'**
  String examConsolePending(int count);

  /// No description provided for @examProjectorPending.
  ///
  /// In zh, this message translates to:
  /// **'部分學生仍在延時或補考，暫不顯示結果'**
  String get examProjectorPending;

  /// No description provided for @examStatsDrawn.
  ///
  /// In zh, this message translates to:
  /// **'{answered} 份作答／抽到 {drawn} 人'**
  String examStatsDrawn(int answered, int drawn);

  /// No description provided for @examStatsPendingWindows.
  ///
  /// In zh, this message translates to:
  /// **'仍有 {count} 位學生的延時或補考尚未結束'**
  String examStatsPendingWindows(int count);

  /// No description provided for @teacherApplyTitle.
  ///
  /// In zh, this message translates to:
  /// **'成為教師'**
  String get teacherApplyTitle;

  /// No description provided for @teacherApplyHint.
  ///
  /// In zh, this message translates to:
  /// **'啟用教師身分後，可建立與管理課程'**
  String get teacherApplyHint;

  /// No description provided for @teacherApplySchool.
  ///
  /// In zh, this message translates to:
  /// **'任教學校'**
  String get teacherApplySchool;

  /// No description provided for @teacherApplySchoolNotListed.
  ///
  /// In zh, this message translates to:
  /// **'不在清單中'**
  String get teacherApplySchoolNotListed;

  /// No description provided for @teacherApplySchoolNotListedHint.
  ///
  /// In zh, this message translates to:
  /// **'學校不在清單中時，由平台管理者審核'**
  String get teacherApplySchoolNotListedHint;

  /// No description provided for @teacherApplySchoolRequired.
  ///
  /// In zh, this message translates to:
  /// **'請選擇學校，或選「不在清單中」'**
  String get teacherApplySchoolRequired;

  /// No description provided for @teacherApplySubmit.
  ///
  /// In zh, this message translates to:
  /// **'送出申請'**
  String get teacherApplySubmit;

  /// No description provided for @teacherApplySubmitted.
  ///
  /// In zh, this message translates to:
  /// **'已送出教師申請，請等候審核'**
  String get teacherApplySubmitted;

  /// No description provided for @teacherApplyApproved.
  ///
  /// In zh, this message translates to:
  /// **'教師身分已啟用，現在可建立課程'**
  String get teacherApplyApproved;

  /// No description provided for @teacherApplyPendingTitle.
  ///
  /// In zh, this message translates to:
  /// **'教師申請審核中'**
  String get teacherApplyPendingTitle;

  /// No description provided for @teacherApplyPendingBody.
  ///
  /// In zh, this message translates to:
  /// **'審核通過後即可開課，結果會以推播通知'**
  String get teacherApplyPendingBody;

  /// No description provided for @teacherApplyRejectedTitle.
  ///
  /// In zh, this message translates to:
  /// **'教師申請未通過'**
  String get teacherApplyRejectedTitle;

  /// No description provided for @teacherApplyRejectedBody.
  ///
  /// In zh, this message translates to:
  /// **'可以依理由修改後重新申請'**
  String get teacherApplyRejectedBody;

  /// No description provided for @teacherApplyReapply.
  ///
  /// In zh, this message translates to:
  /// **'修改後重新申請'**
  String get teacherApplyReapply;

  /// No description provided for @teacherApplyWithdraw.
  ///
  /// In zh, this message translates to:
  /// **'撤回申請'**
  String get teacherApplyWithdraw;

  /// No description provided for @teacherApplyWithdrawConfirm.
  ///
  /// In zh, this message translates to:
  /// **'撤回後可以再重新申請。確定要撤回這筆教師申請嗎？'**
  String get teacherApplyWithdrawConfirm;

  /// No description provided for @teacherApplyWithdrawn.
  ///
  /// In zh, this message translates to:
  /// **'已撤回教師申請'**
  String get teacherApplyWithdrawn;

  /// No description provided for @teacherApplyView.
  ///
  /// In zh, this message translates to:
  /// **'查看'**
  String get teacherApplyView;

  /// No description provided for @teacherInviteInvited.
  ///
  /// In zh, this message translates to:
  /// **'受邀'**
  String get teacherInviteInvited;

  /// No description provided for @err_users_errTeacherInviteInvalid.
  ///
  /// In zh, this message translates to:
  /// **'此邀請連結無效，可能已結束或過期'**
  String get err_users_errTeacherInviteInvalid;

  /// No description provided for @err_users_errTeacherInviteOtherSchool.
  ///
  /// In zh, this message translates to:
  /// **'你的學校帳號屬於另一所學校，無法使用此邀請'**
  String get err_users_errTeacherInviteOtherSchool;

  /// No description provided for @teacherApplyNoSchool.
  ///
  /// In zh, this message translates to:
  /// **'未選學校（平台審核）'**
  String get teacherApplyNoSchool;

  /// No description provided for @welcomeTitle.
  ///
  /// In zh, this message translates to:
  /// **'歡迎使用 UniCou'**
  String get welcomeTitle;

  /// No description provided for @welcomeBody.
  ///
  /// In zh, this message translates to:
  /// **'課堂上的點名、作答與作業，都在同一個地方。'**
  String get welcomeBody;

  /// No description provided for @welcomeIAmTeacher.
  ///
  /// In zh, this message translates to:
  /// **'我是教師'**
  String get welcomeIAmTeacher;

  /// No description provided for @welcomeContinue.
  ///
  /// In zh, this message translates to:
  /// **'開始使用'**
  String get welcomeContinue;

  /// No description provided for @welcomeNext.
  ///
  /// In zh, this message translates to:
  /// **'下一步'**
  String get welcomeNext;

  /// No description provided for @welcomeProgress.
  ///
  /// In zh, this message translates to:
  /// **'第 {step} 步，共 {total} 步'**
  String welcomeProgress(int step, int total);

  /// No description provided for @welcomeDemoCheckedIn.
  ///
  /// In zh, this message translates to:
  /// **'簽到成功'**
  String get welcomeDemoCheckedIn;

  /// No description provided for @welcomeDemoCourseA.
  ///
  /// In zh, this message translates to:
  /// **'統計學'**
  String get welcomeDemoCourseA;

  /// No description provided for @welcomeDemoCourseB.
  ///
  /// In zh, this message translates to:
  /// **'英文寫作'**
  String get welcomeDemoCourseB;

  /// No description provided for @welcomeDemoCourseC.
  ///
  /// In zh, this message translates to:
  /// **'普通物理'**
  String get welcomeDemoCourseC;

  /// No description provided for @welcomeDemoWork.
  ///
  /// In zh, this message translates to:
  /// **'習題 3-2'**
  String get welcomeDemoWork;

  /// No description provided for @welcomeDemoDue.
  ///
  /// In zh, this message translates to:
  /// **'明天 23:59 截止'**
  String get welcomeDemoDue;

  /// No description provided for @welcomeDemoNext.
  ///
  /// In zh, this message translates to:
  /// **'下一節：{course}'**
  String welcomeDemoNext(String course);

  /// No description provided for @welcomeDemoRoom.
  ///
  /// In zh, this message translates to:
  /// **'理學院 201'**
  String get welcomeDemoRoom;

  /// No description provided for @welcomeDemoAnswered.
  ///
  /// In zh, this message translates to:
  /// **'{count} 人已作答'**
  String welcomeDemoAnswered(int count);

  /// No description provided for @welcomeDemoNow.
  ///
  /// In zh, this message translates to:
  /// **'現在'**
  String get welcomeDemoNow;

  /// No description provided for @welcomeDemoHourAgo.
  ///
  /// In zh, this message translates to:
  /// **'1 小時前'**
  String get welcomeDemoHourAgo;

  /// No description provided for @welcomeDemoAnnouncement.
  ///
  /// In zh, this message translates to:
  /// **'新公告：下週改到線上上課'**
  String get welcomeDemoAnnouncement;

  /// No description provided for @welcomeDemoGrades.
  ///
  /// In zh, this message translates to:
  /// **'期中考成績已公布'**
  String get welcomeDemoGrades;

  /// No description provided for @welcomeNotifyTitle.
  ///
  /// In zh, this message translates to:
  /// **'課程通知'**
  String get welcomeNotifyTitle;

  /// No description provided for @welcomeNotifyBody.
  ///
  /// In zh, this message translates to:
  /// **'公告、題目開放作答、作業快到期和成績公布時通知你。'**
  String get welcomeNotifyBody;

  /// No description provided for @welcomeNotifyEnable.
  ///
  /// In zh, this message translates to:
  /// **'開啟通知'**
  String get welcomeNotifyEnable;

  /// No description provided for @welcomeNotifyLater.
  ///
  /// In zh, this message translates to:
  /// **'稍後再說'**
  String get welcomeNotifyLater;

  /// No description provided for @welcomeNotifyLaterWeb.
  ///
  /// In zh, this message translates to:
  /// **'之後可在「帳號 › 通知」開啟。'**
  String get welcomeNotifyLaterWeb;

  /// No description provided for @welcomeNotifyLaterSystem.
  ///
  /// In zh, this message translates to:
  /// **'之後可在系統設定中開啟。'**
  String get welcomeNotifyLaterSystem;

  /// No description provided for @welcomeNotifyBlocked.
  ///
  /// In zh, this message translates to:
  /// **'UniCou 的通知目前是關閉的，可到系統設定中開啟。'**
  String get welcomeNotifyBlocked;

  /// No description provided for @welcomeRoleTitle.
  ///
  /// In zh, this message translates to:
  /// **'你是學生還是教師？'**
  String get welcomeRoleTitle;

  /// No description provided for @welcomeStudentTitle.
  ///
  /// In zh, this message translates to:
  /// **'我是學生'**
  String get welcomeStudentTitle;

  /// No description provided for @welcomeStudentBody.
  ///
  /// In zh, this message translates to:
  /// **'加入課程、簽到、作答與繳交作業'**
  String get welcomeStudentBody;

  /// No description provided for @welcomeTeacherBody.
  ///
  /// In zh, this message translates to:
  /// **'建立課程、點名、出題與評分'**
  String get welcomeTeacherBody;

  /// No description provided for @teacherConsequences.
  ///
  /// In zh, this message translates to:
  /// **'啟用後可建立與管理課程，其他人會看到你是教師。若 {days} 天內沒有建立任何課程，帳號會改回學生身分，改回前 {notice} 天會通知你。'**
  String teacherConsequences(int days, int notice);

  /// No description provided for @teacherConfirmTick.
  ///
  /// In zh, this message translates to:
  /// **'我確實是教師'**
  String get teacherConfirmTick;

  /// No description provided for @notifyTeacherApplication.
  ///
  /// In zh, this message translates to:
  /// **'教師申請結果'**
  String get notifyTeacherApplication;

  /// No description provided for @teacherApplySentAt.
  ///
  /// In zh, this message translates to:
  /// **'{date} 送出'**
  String teacherApplySentAt(String date);

  /// No description provided for @teacherApplyReviewedAt.
  ///
  /// In zh, this message translates to:
  /// **'{date} 審核'**
  String teacherApplyReviewedAt(String date);

  /// No description provided for @teacherApplyReason.
  ///
  /// In zh, this message translates to:
  /// **'退回理由：{reason}'**
  String teacherApplyReason(String reason);

  /// No description provided for @sebTitle.
  ///
  /// In zh, this message translates to:
  /// **'考試防護設定'**
  String get sebTitle;

  /// No description provided for @sebManage.
  ///
  /// In zh, this message translates to:
  /// **'考試防護設定'**
  String get sebManage;

  /// No description provided for @sebIntro.
  ///
  /// In zh, this message translates to:
  /// **'設定本次考試採用的考試防護。這些機制可提高作弊難度並留下紀錄供查核，但無法完全防止作弊；重要考試仍需現場監考。設定僅適用於本份考卷。'**
  String get sebIntro;

  /// No description provided for @secLevelLabel.
  ///
  /// In zh, this message translates to:
  /// **'安全等級'**
  String get secLevelLabel;

  /// No description provided for @secLevelOff.
  ///
  /// In zh, this message translates to:
  /// **'關閉'**
  String get secLevelOff;

  /// No description provided for @secLevelStandard.
  ///
  /// In zh, this message translates to:
  /// **'標準'**
  String get secLevelStandard;

  /// No description provided for @secLevelFull.
  ///
  /// In zh, this message translates to:
  /// **'完整'**
  String get secLevelFull;

  /// No description provided for @secLevelStrict.
  ///
  /// In zh, this message translates to:
  /// **'嚴格'**
  String get secLevelStrict;

  /// No description provided for @secLevelOffHelp.
  ///
  /// In zh, this message translates to:
  /// **'不限制考生作答時使用的瀏覽器或裝置環境。'**
  String get secLevelOffHelp;

  /// No description provided for @secLevelStandardHelp.
  ///
  /// In zh, this message translates to:
  /// **'使用 UniCou 內建的作答監控，適用於網頁版與各平台 App，無須安裝其他程式。記錄離開作答畫面、多裝置開啟與監控資料中斷；網頁版另記錄複製貼上與視窗失焦，Android 與 iOS App 另記錄分割畫面、截圖與錄影（依系統支援），電腦版 App 另記錄視窗失焦。供教師事後查閱，不會自動處置。無法防範使用第二台裝置或以手機拍攝螢幕。'**
  String get secLevelStandardHelp;

  /// No description provided for @secLevelFullHelp.
  ///
  /// In zh, this message translates to:
  /// **'要求考生使用 Safe Exam Browser 或 Windows Take a Test 作答。未附相符金鑰的請求會被拒絕並留下紀錄。金鑰仍可能遭偽造，因此僅能提高作弊難度，無法完全防止。同時保留作答監控，並停用拼字檢查與文字建議等輔助功能。'**
  String get secLevelFullHelp;

  /// No description provided for @secLevelStrictHelp.
  ///
  /// In zh, this message translates to:
  /// **'在完整等級之上，進一步停用結束程式、上一頁與下一頁、重新整理，每次啟動清除 Cookie，並要求全螢幕。僅適用於 Safe Exam Browser。'**
  String get secLevelStrictHelp;

  /// No description provided for @secPresetNote.
  ///
  /// In zh, this message translates to:
  /// **'所選等級會套用對應的預設設定，細項仍可於下方調整。'**
  String get secPresetNote;

  /// No description provided for @secTitle.
  ///
  /// In zh, this message translates to:
  /// **'安全機制'**
  String get secTitle;

  /// No description provided for @secMethodSeb.
  ///
  /// In zh, this message translates to:
  /// **'Safe Exam Browser'**
  String get secMethodSeb;

  /// No description provided for @secMethodTat.
  ///
  /// In zh, this message translates to:
  /// **'Windows Take a Test'**
  String get secMethodTat;

  /// No description provided for @secSebHelp.
  ///
  /// In zh, this message translates to:
  /// **'考生須以 Safe Exam Browser（SEB）開啟考試，並須事先安裝。系統會檢查每個請求附帶的設定金鑰，拒絕未附或不符的請求並留下紀錄。金鑰由考生電腦計算，仍可能在一般瀏覽器中偽造，因此無法保證考生確實在 SEB 內作答。從 UniCou 點選「以 SEB 開啟」會自動登入。'**
  String get secSebHelp;

  /// No description provided for @secTatHelp.
  ///
  /// In zh, this message translates to:
  /// **'考生須以 Windows 內建的 Take a Test 開啟考試，僅適用於 Windows。伺服器無法驗證其鎖定狀態，僅能採計頁面自行回報的結果，故屬於提醒與紀錄性質，不具強制效力。需要伺服器端驗證時，請選用 Safe Exam Browser。'**
  String get secTatHelp;

  /// No description provided for @sebVerifyLabel.
  ///
  /// In zh, this message translates to:
  /// **'驗證方式'**
  String get sebVerifyLabel;

  /// No description provided for @sebVerifyConfigKey.
  ///
  /// In zh, this message translates to:
  /// **'設定金鑰'**
  String get sebVerifyConfigKey;

  /// No description provided for @sebVerifyBek.
  ///
  /// In zh, this message translates to:
  /// **'瀏覽器考試金鑰'**
  String get sebVerifyBek;

  /// No description provided for @sebVerifyEither.
  ///
  /// In zh, this message translates to:
  /// **'任一個符合'**
  String get sebVerifyEither;

  /// No description provided for @sebVerifyBoth.
  ///
  /// In zh, this message translates to:
  /// **'兩個都要符合（高風險考試）'**
  String get sebVerifyBoth;

  /// No description provided for @sebVerifyBothHelp.
  ///
  /// In zh, this message translates to:
  /// **'適用於高風險考試。此模式的設定檔無法自動登入，學生須在 SEB 中輸入考試登入碼（可由其他已登入的裝置，或於開啟 SEB 前從考試頁面取得）。一般考試建議使用「設定金鑰」。'**
  String get sebVerifyBothHelp;

  /// No description provided for @sebConfigKeyLabel.
  ///
  /// In zh, this message translates to:
  /// **'設定金鑰（依下方設定自動產生）'**
  String get sebConfigKeyLabel;

  /// No description provided for @sebBekLabel.
  ///
  /// In zh, this message translates to:
  /// **'瀏覽器考試金鑰'**
  String get sebBekLabel;

  /// No description provided for @sebBekHelp.
  ///
  /// In zh, this message translates to:
  /// **'從 SEB Config Tool 複製，一行一個。不同系統與版本各有一個金鑰。'**
  String get sebBekHelp;

  /// No description provided for @sebBekInvalid.
  ///
  /// In zh, this message translates to:
  /// **'每個金鑰須為 64 個十六進位字元，請修正後再試'**
  String get sebBekInvalid;

  /// No description provided for @sebBekNeeded.
  ///
  /// In zh, this message translates to:
  /// **'此驗證方式至少須填入一個瀏覽器考試金鑰'**
  String get sebBekNeeded;

  /// No description provided for @sebFeaturesTitle.
  ///
  /// In zh, this message translates to:
  /// **'SEB 功能'**
  String get sebFeaturesTitle;

  /// No description provided for @sebFeatureDefault.
  ///
  /// In zh, this message translates to:
  /// **'預設'**
  String get sebFeatureDefault;

  /// No description provided for @sebFeatureOn.
  ///
  /// In zh, this message translates to:
  /// **'開啟'**
  String get sebFeatureOn;

  /// No description provided for @sebFeatureOff.
  ///
  /// In zh, this message translates to:
  /// **'關閉'**
  String get sebFeatureOff;

  /// No description provided for @sebOptAllowQuit.
  ///
  /// In zh, this message translates to:
  /// **'允許學生結束 SEB'**
  String get sebOptAllowQuit;

  /// No description provided for @sebOptSpellcheck.
  ///
  /// In zh, this message translates to:
  /// **'拼字檢查'**
  String get sebOptSpellcheck;

  /// No description provided for @sebOptBackForward.
  ///
  /// In zh, this message translates to:
  /// **'上一頁與下一頁'**
  String get sebOptBackForward;

  /// No description provided for @sebOptReload.
  ///
  /// In zh, this message translates to:
  /// **'重新整理'**
  String get sebOptReload;

  /// No description provided for @sebOptTaskbar.
  ///
  /// In zh, this message translates to:
  /// **'顯示工作列'**
  String get sebOptTaskbar;

  /// No description provided for @sebOptAudio.
  ///
  /// In zh, this message translates to:
  /// **'音量控制'**
  String get sebOptAudio;

  /// No description provided for @sebOptClearCookies.
  ///
  /// In zh, this message translates to:
  /// **'每次啟動清除 Cookie'**
  String get sebOptClearCookies;

  /// No description provided for @sebHostsLabel.
  ///
  /// In zh, this message translates to:
  /// **'允許連線的其他網站'**
  String get sebHostsLabel;

  /// No description provided for @sebHostsHelp.
  ///
  /// In zh, this message translates to:
  /// **'一行一個網域，例如單一登入用的 accounts.google.com。本站已自動允許。'**
  String get sebHostsHelp;

  /// No description provided for @sebProgramsTitle.
  ///
  /// In zh, this message translates to:
  /// **'應用程式限制'**
  String get sebProgramsTitle;

  /// No description provided for @sebProgramsHelp.
  ///
  /// In zh, this message translates to:
  /// **'限制考生在考試期間可以執行的程式，僅適用於 Safe Exam Browser。名單會加入範本原有的名單，不會取代。'**
  String get sebProgramsHelp;

  /// No description provided for @sebProhibitedLabel.
  ///
  /// In zh, this message translates to:
  /// **'禁止執行的程式（黑名單）'**
  String get sebProhibitedLabel;

  /// No description provided for @sebProhibitedHelp.
  ///
  /// In zh, this message translates to:
  /// **'一行一個。Windows 填執行檔名稱，例如 TeamViewer.exe；macOS 填程式識別碼（如 com.example.App）或程序名稱。SEB 偵測到時會要求關閉。'**
  String get sebProhibitedHelp;

  /// No description provided for @sebPermittedLabel.
  ///
  /// In zh, this message translates to:
  /// **'允許並行的程式（白名單）'**
  String get sebPermittedLabel;

  /// No description provided for @sebPermittedHelp.
  ///
  /// In zh, this message translates to:
  /// **'一行一個，格式同上，例如 calc.exe。僅供考試中需要使用的程式，例如計算機。'**
  String get sebPermittedHelp;

  /// No description provided for @sebQuitPasswordLabel.
  ///
  /// In zh, this message translates to:
  /// **'結束密碼'**
  String get sebQuitPasswordLabel;

  /// No description provided for @sebQuitPasswordSet.
  ///
  /// In zh, this message translates to:
  /// **'已設定。留空表示不變。'**
  String get sebQuitPasswordSet;

  /// No description provided for @sebQuitPasswordClear.
  ///
  /// In zh, this message translates to:
  /// **'移除結束密碼'**
  String get sebQuitPasswordClear;

  /// No description provided for @sebTemplateTitle.
  ///
  /// In zh, this message translates to:
  /// **'設定檔範本'**
  String get sebTemplateTitle;

  /// No description provided for @sebTemplateHelp.
  ///
  /// In zh, this message translates to:
  /// **'上傳 SEB Config Tool 匯出的 .seb 當作基礎，沒有在這裡設定的項目沿用範本。'**
  String get sebTemplateHelp;

  /// No description provided for @sebTemplateUpload.
  ///
  /// In zh, this message translates to:
  /// **'上傳 .seb'**
  String get sebTemplateUpload;

  /// No description provided for @sebTemplateRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除範本'**
  String get sebTemplateRemove;

  /// No description provided for @sebTemplatePresent.
  ///
  /// In zh, this message translates to:
  /// **'已使用範本'**
  String get sebTemplatePresent;

  /// No description provided for @sebTemplateAsIs.
  ///
  /// In zh, this message translates to:
  /// **'直接使用範本，不套用上方的選項'**
  String get sebTemplateAsIs;

  /// No description provided for @sebTemplatePasswordTitle.
  ///
  /// In zh, this message translates to:
  /// **'這個設定檔有密碼'**
  String get sebTemplatePasswordTitle;

  /// No description provided for @sebTemplatePasswordLabel.
  ///
  /// In zh, this message translates to:
  /// **'設定檔密碼'**
  String get sebTemplatePasswordLabel;

  /// No description provided for @sebTemplateBad.
  ///
  /// In zh, this message translates to:
  /// **'這不是有效的 SEB 設定檔'**
  String get sebTemplateBad;

  /// No description provided for @sebTemplateWrongPassword.
  ///
  /// In zh, this message translates to:
  /// **'密碼不正確'**
  String get sebTemplateWrongPassword;

  /// No description provided for @sebTemplateUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'不支援以憑證加密的設定檔'**
  String get sebTemplateUnsupported;

  /// No description provided for @sebSave.
  ///
  /// In zh, this message translates to:
  /// **'儲存'**
  String get sebSave;

  /// No description provided for @sebSaved.
  ///
  /// In zh, this message translates to:
  /// **'已儲存'**
  String get sebSaved;

  /// No description provided for @sebDownload.
  ///
  /// In zh, this message translates to:
  /// **'下載 .seb 設定檔'**
  String get sebDownload;

  /// No description provided for @sebDownloadHint.
  ///
  /// In zh, this message translates to:
  /// **'此共用設定檔僅供教師與助教測試，學生無法使用。學生請從考試頁面的按鈕開啟個人設定檔。'**
  String get sebDownloadHint;

  /// No description provided for @sebEventsTitle.
  ///
  /// In zh, this message translates to:
  /// **'封鎖紀錄'**
  String get sebEventsTitle;

  /// No description provided for @sebEventsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有紀錄'**
  String get sebEventsEmpty;

  /// No description provided for @sebEventRequired.
  ///
  /// In zh, this message translates to:
  /// **'沒有使用 SEB'**
  String get sebEventRequired;

  /// No description provided for @sebEventInvalid.
  ///
  /// In zh, this message translates to:
  /// **'SEB 設定不符'**
  String get sebEventInvalid;

  /// No description provided for @sebEventEnforced.
  ///
  /// In zh, this message translates to:
  /// **'已封鎖'**
  String get sebEventEnforced;

  /// No description provided for @sebEventRecorded.
  ///
  /// In zh, this message translates to:
  /// **'僅記錄'**
  String get sebEventRecorded;

  /// No description provided for @sebEventNetwork.
  ///
  /// In zh, this message translates to:
  /// **'不在考場網路範圍內'**
  String get sebEventNetwork;

  /// No description provided for @sebEventNonce.
  ///
  /// In zh, this message translates to:
  /// **'缺少或過期的短效驗證值（可能是複製或重送的請求）'**
  String get sebEventNonce;

  /// No description provided for @sebEventUserAgent.
  ///
  /// In zh, this message translates to:
  /// **'金鑰正確，但瀏覽器未識別為 SEB（金鑰可能遭複製至一般瀏覽器）'**
  String get sebEventUserAgent;

  /// No description provided for @sebPassConfigKey.
  ///
  /// In zh, this message translates to:
  /// **'首次通過：用 Config Key 進入'**
  String get sebPassConfigKey;

  /// No description provided for @sebPassBek.
  ///
  /// In zh, this message translates to:
  /// **'首次通過：用 Browser Exam Key 進入'**
  String get sebPassBek;

  /// No description provided for @sebPassBoth.
  ///
  /// In zh, this message translates to:
  /// **'首次通過：用 Config Key 與 Browser Exam Key 進入'**
  String get sebPassBoth;

  /// No description provided for @sebPassTat.
  ///
  /// In zh, this message translates to:
  /// **'首次通過：用 Take a Test 進入（網頁自行回報）'**
  String get sebPassTat;

  /// No description provided for @sebLiveSyncFailed.
  ///
  /// In zh, this message translates to:
  /// **'設定已儲存，但尚未同步至進行中的考試，學生的即時頁面暫時不會顯示題目。請再次點選「儲存」。'**
  String get sebLiveSyncFailed;

  /// No description provided for @secExtraTitle.
  ///
  /// In zh, this message translates to:
  /// **'額外限制（選用）'**
  String get secExtraTitle;

  /// No description provided for @secIpAllowLabel.
  ///
  /// In zh, this message translates to:
  /// **'僅允許這些網路（CIDR）'**
  String get secIpAllowLabel;

  /// No description provided for @secIpAllowHelp.
  ///
  /// In zh, this message translates to:
  /// **'每行輸入一個，例如 10.0.0.0/8 或 2001:db8::/32。留空表示不限制。僅檢查需要考試防護的學生請求，不記錄 IP 位址。'**
  String get secIpAllowHelp;

  /// No description provided for @secIpAllowInvalid.
  ///
  /// In zh, this message translates to:
  /// **'有一行不是有效的網路範圍（例如 10.0.0.0/8）'**
  String get secIpAllowInvalid;

  /// No description provided for @sebStrictNonce.
  ///
  /// In zh, this message translates to:
  /// **'每個請求皆須附帶近期的驗證值'**
  String get sebStrictNonce;

  /// No description provided for @sebStrictNonceHelp.
  ///
  /// In zh, this message translates to:
  /// **'拒絕固定值或逾時重送的 SEB 標頭（例如以瀏覽器擴充套件偽造）。驗證值約一分鐘內有效，期間仍可能被重送。此功能尚未以 SEB 完整測試，正式考試前請先自行試考。'**
  String get sebStrictNonceHelp;

  /// No description provided for @sebStrictNonceTatOff.
  ///
  /// In zh, this message translates to:
  /// **'允許使用 Take a Test 時無法啟用，因為 Take a Test 無法附帶驗證值。'**
  String get sebStrictNonceTatOff;

  /// No description provided for @sebTemplateStartWarn.
  ///
  /// In zh, this message translates to:
  /// **'此範本的起始網址不是本次考試的頁面（{url}），學生開啟後須自行從課程進入考試。建議將起始網址改為考試頁面，或取消「直接使用範本」。'**
  String sebTemplateStartWarn(String url);

  /// No description provided for @sebGateOutsideNetwork.
  ///
  /// In zh, this message translates to:
  /// **'目前未連線至考場網路。請連線後點選「重新檢查」。'**
  String get sebGateOutsideNetwork;

  /// No description provided for @sebExemptTitle.
  ///
  /// In zh, this message translates to:
  /// **'豁免名單'**
  String get sebExemptTitle;

  /// No description provided for @sebExemptHelp.
  ///
  /// In zh, this message translates to:
  /// **'名單內的學生不受考試防護限制，例如補考，或無法安裝所需程式的學生。'**
  String get sebExemptHelp;

  /// No description provided for @sebExemptAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增豁免'**
  String get sebExemptAdd;

  /// No description provided for @sebExemptRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除豁免'**
  String get sebExemptRemove;

  /// No description provided for @sebExemptNone.
  ///
  /// In zh, this message translates to:
  /// **'沒有學生可以新增'**
  String get sebExemptNone;

  /// No description provided for @sebGateTitle.
  ///
  /// In zh, this message translates to:
  /// **'這份考試需要 Safe Exam Browser'**
  String get sebGateTitle;

  /// No description provided for @sebGateBody.
  ///
  /// In zh, this message translates to:
  /// **'請先安裝 SEB，再用下方按鈕開啟考試。'**
  String get sebGateBody;

  /// No description provided for @sebOpenInSeb.
  ///
  /// In zh, this message translates to:
  /// **'以 SEB 開啟'**
  String get sebOpenInSeb;

  /// No description provided for @sebGetSeb.
  ///
  /// In zh, this message translates to:
  /// **'下載 SEB'**
  String get sebGetSeb;

  /// No description provided for @sebGateDownload.
  ///
  /// In zh, this message translates to:
  /// **'下載設定檔'**
  String get sebGateDownload;

  /// No description provided for @sebGateRecheck.
  ///
  /// In zh, this message translates to:
  /// **'重新檢查'**
  String get sebGateRecheck;

  /// No description provided for @sebLaunchFailed.
  ///
  /// In zh, this message translates to:
  /// **'無法開啟 SEB，請確認已安裝，或改為下載設定檔後用 SEB 開啟。'**
  String get sebLaunchFailed;

  /// No description provided for @examSessionEndedTitle.
  ///
  /// In zh, this message translates to:
  /// **'考試已結束'**
  String get examSessionEndedTitle;

  /// No description provided for @examSessionEndedBody.
  ///
  /// In zh, this message translates to:
  /// **'本次考試的專用登入已失效，請離開 SEB（Safe Exam Browser）。若使用 Take a Test，請依畫面指示結束。'**
  String get examSessionEndedBody;

  /// No description provided for @examSessionQuit.
  ///
  /// In zh, this message translates to:
  /// **'離開 SEB'**
  String get examSessionQuit;

  /// No description provided for @examSessionNoPending.
  ///
  /// In zh, this message translates to:
  /// **'此裝置沒有待傳送的交卷紀錄。'**
  String get examSessionNoPending;

  /// No description provided for @examSessionToLogin.
  ///
  /// In zh, this message translates to:
  /// **'回到登入畫面'**
  String get examSessionToLogin;

  /// No description provided for @examCodeTitle.
  ///
  /// In zh, this message translates to:
  /// **'輸入考試登入碼'**
  String get examCodeTitle;

  /// No description provided for @examCodeBody.
  ///
  /// In zh, this message translates to:
  /// **'請於已登入 UniCou 的手機或其他裝置上開啟本考試，點選「取得考試登入碼」，並於 5 分鐘內在此輸入 8 位登入碼。'**
  String get examCodeBody;

  /// No description provided for @examCodeLabel.
  ///
  /// In zh, this message translates to:
  /// **'考試登入碼'**
  String get examCodeLabel;

  /// No description provided for @examCodeWrong.
  ///
  /// In zh, this message translates to:
  /// **'登入碼錯誤或已過期，請重新取得'**
  String get examCodeWrong;

  /// No description provided for @examCodeSubmit.
  ///
  /// In zh, this message translates to:
  /// **'登入考試'**
  String get examCodeSubmit;

  /// No description provided for @examCodeUseAccount.
  ///
  /// In zh, this message translates to:
  /// **'改用帳號登入'**
  String get examCodeUseAccount;

  /// No description provided for @examShortCodeGet.
  ///
  /// In zh, this message translates to:
  /// **'取得考試登入碼'**
  String get examShortCodeGet;

  /// No description provided for @examShortCodeTitle.
  ///
  /// In zh, this message translates to:
  /// **'考試登入碼'**
  String get examShortCodeTitle;

  /// No description provided for @examShortCodeHelp.
  ///
  /// In zh, this message translates to:
  /// **'在 SEB 或 Take a Test 的考試畫面輸入此登入碼即可登入。{minutes} 分鐘內有效，僅能使用一次，且僅能作答本次考試。'**
  String examShortCodeHelp(int minutes);

  /// No description provided for @examShortCodeDone.
  ///
  /// In zh, this message translates to:
  /// **'完成'**
  String get examShortCodeDone;

  /// No description provided for @tatTitle.
  ///
  /// In zh, this message translates to:
  /// **'Take a Test 選項'**
  String get tatTitle;

  /// No description provided for @tatTextSuggestions.
  ///
  /// In zh, this message translates to:
  /// **'文字建議'**
  String get tatTextSuggestions;

  /// No description provided for @tatPrinting.
  ///
  /// In zh, this message translates to:
  /// **'允許列印'**
  String get tatPrinting;

  /// No description provided for @tatScreenCapture.
  ///
  /// In zh, this message translates to:
  /// **'允許螢幕擷取'**
  String get tatScreenCapture;

  /// No description provided for @tatLink.
  ///
  /// In zh, this message translates to:
  /// **'連結（可供測試）'**
  String get tatLink;

  /// No description provided for @tatOpen.
  ///
  /// In zh, this message translates to:
  /// **'以 Take a Test 開啟'**
  String get tatOpen;

  /// No description provided for @tatGateBody.
  ///
  /// In zh, this message translates to:
  /// **'請用下方按鈕在 Take a Test 開啟考試。'**
  String get tatGateBody;

  /// No description provided for @tatLaunchFailed.
  ///
  /// In zh, this message translates to:
  /// **'無法開啟 Take a Test。此功能僅支援 Windows。'**
  String get tatLaunchFailed;

  /// No description provided for @tatEventRequired.
  ///
  /// In zh, this message translates to:
  /// **'沒有使用 Take a Test'**
  String get tatEventRequired;

  /// No description provided for @tatEventInsecure.
  ///
  /// In zh, this message translates to:
  /// **'Take a Test 回報環境未鎖定'**
  String get tatEventInsecure;

  /// No description provided for @tatGateTitle.
  ///
  /// In zh, this message translates to:
  /// **'這份考試需要 Take a Test'**
  String get tatGateTitle;

  /// No description provided for @secGateTitle.
  ///
  /// In zh, this message translates to:
  /// **'這份考試需要在電腦上作答'**
  String get secGateTitle;

  /// No description provided for @secGateNeedComputer.
  ///
  /// In zh, this message translates to:
  /// **'此裝置無法開啟這份考試，請改用 Windows 或 Mac 電腦。'**
  String get secGateNeedComputer;

  /// No description provided for @deferredLoadingSecurity.
  ///
  /// In zh, this message translates to:
  /// **'正在載入考試防護…'**
  String get deferredLoadingSecurity;

  /// No description provided for @secMethodEither.
  ///
  /// In zh, this message translates to:
  /// **'SEB 或 Take a Test（學生任選）'**
  String get secMethodEither;

  /// No description provided for @secEitherHelp.
  ///
  /// In zh, this message translates to:
  /// **'學生可選用 Safe Exam Browser 或 Windows Take a Test，通過任一項即可作答。整體防護強度等同 Take a Test：其狀態由頁面自行回報，一般瀏覽器可能偽造。嚴格等級的額外限制僅適用於 SEB。'**
  String get secEitherHelp;

  /// No description provided for @tatGateNeedWindows.
  ///
  /// In zh, this message translates to:
  /// **'此裝置無法開啟這份考試，請改用 Windows 電腦。'**
  String get tatGateNeedWindows;

  /// No description provided for @secGateNeedWindowsTitle.
  ///
  /// In zh, this message translates to:
  /// **'這份考試需要使用 Windows 電腦'**
  String get secGateNeedWindowsTitle;

  /// No description provided for @examProtectionLabel.
  ///
  /// In zh, this message translates to:
  /// **'考試防護：{level}'**
  String examProtectionLabel(String level);

  /// No description provided for @examProtectionHelp.
  ///
  /// In zh, this message translates to:
  /// **'考試防護說明'**
  String get examProtectionHelp;

  /// No description provided for @examProtectionFull.
  ///
  /// In zh, this message translates to:
  /// **'這份考試需在鎖定的考試環境中作答。'**
  String get examProtectionFull;

  /// No description provided for @examProtectionRecords.
  ///
  /// In zh, this message translates to:
  /// **'作答期間，教師可查看以下紀錄：'**
  String get examProtectionRecords;

  /// No description provided for @examProtectionOk.
  ///
  /// In zh, this message translates to:
  /// **'關閉'**
  String get examProtectionOk;

  /// No description provided for @sebQuitPasswordWarn.
  ///
  /// In zh, this message translates to:
  /// **'設定檔僅儲存此密碼未加鹽的 SHA-256 雜湊值（SEB 格式），取得檔案者可進行離線猜測。請勿使用已於其他服務使用的密碼。'**
  String get sebQuitPasswordWarn;

  /// No description provided for @sebTemplateEncryptionNotKept.
  ///
  /// In zh, this message translates to:
  /// **'範本的密碼加密不會套用至學生的設定檔。如需加密，請在「額外限制（選用）」設定監考密碼。'**
  String get sebTemplateEncryptionNotKept;

  /// No description provided for @sebOptOpenBook.
  ///
  /// In zh, this message translates to:
  /// **'開書考：允許在 SEB 中查看課程公告'**
  String get sebOptOpenBook;

  /// No description provided for @sebOptOpenBookHelp.
  ///
  /// In zh, this message translates to:
  /// **'預設僅能停留在考試頁面。開啟後，學生可在 SEB 中開啟本課程的公告與附件（課程教材）。'**
  String get sebOptOpenBookHelp;

  /// No description provided for @sebOptNarrowFilter.
  ///
  /// In zh, this message translates to:
  /// **'僅允許考試需要的網址'**
  String get sebOptNarrowFilter;

  /// No description provided for @sebOptNarrowFilterHelp.
  ///
  /// In zh, this message translates to:
  /// **'預設允許本站所有網址。開啟後，僅允許考試頁面、登入、本站 API、App 檔案（開書考另含課程公告）與上方允許的其他網站。此功能尚未以實機 SEB 驗證，使用前請先在 Windows 與 macOS 的 SEB 自行試考。'**
  String get sebOptNarrowFilterHelp;

  /// No description provided for @sebProctorPasswordLabel.
  ///
  /// In zh, this message translates to:
  /// **'監考密碼（加密設定檔）'**
  String get sebProctorPasswordLabel;

  /// No description provided for @sebProctorPasswordHelp.
  ///
  /// In zh, this message translates to:
  /// **'設定後，所有 .seb 設定檔皆以此密碼加密，學生開啟時須由監考人員輸入密碼。限英文字母、數字與一般符號，至少 4 個字元。'**
  String get sebProctorPasswordHelp;

  /// No description provided for @sebProctorPasswordSet.
  ///
  /// In zh, this message translates to:
  /// **'已設定。留空表示不變。'**
  String get sebProctorPasswordSet;

  /// No description provided for @sebProctorPasswordClear.
  ///
  /// In zh, this message translates to:
  /// **'移除監考密碼'**
  String get sebProctorPasswordClear;

  /// No description provided for @sebProctorPasswordInvalid.
  ///
  /// In zh, this message translates to:
  /// **'請用至少 4 個英文字母、數字或一般符號'**
  String get sebProctorPasswordInvalid;

  /// No description provided for @sebLeaveTitle.
  ///
  /// In zh, this message translates to:
  /// **'離開 Safe Exam Browser？'**
  String get sebLeaveTitle;

  /// No description provided for @sebLeaveBody.
  ///
  /// In zh, this message translates to:
  /// **'SEB 中僅能使用本次考試。離開後將結束 SEB；如需繼續作答，須從考試頁面重新以 SEB 開啟。'**
  String get sebLeaveBody;

  /// No description provided for @sebLeaveConfirm.
  ///
  /// In zh, this message translates to:
  /// **'離開 SEB'**
  String get sebLeaveConfirm;

  /// No description provided for @sebLeavePageTitle.
  ///
  /// In zh, this message translates to:
  /// **'結束 Safe Exam Browser'**
  String get sebLeavePageTitle;

  /// No description provided for @sebLeavePageBody.
  ///
  /// In zh, this message translates to:
  /// **'請直接關閉 Safe Exam Browser。如果 SEB 要求結束密碼，請向監考人員詢問。'**
  String get sebLeavePageBody;

  /// No description provided for @sebLeaveBackToExam.
  ///
  /// In zh, this message translates to:
  /// **'回到考試'**
  String get sebLeaveBackToExam;

  /// No description provided for @sebOpenBookMaterials.
  ///
  /// In zh, this message translates to:
  /// **'課程教材'**
  String get sebOpenBookMaterials;

  /// No description provided for @examPageTitle.
  ///
  /// In zh, this message translates to:
  /// **'考試'**
  String get examPageTitle;

  /// No description provided for @liveExamInProgress.
  ///
  /// In zh, this message translates to:
  /// **'考試進行中'**
  String get liveExamInProgress;

  /// No description provided for @liveExamOpen.
  ///
  /// In zh, this message translates to:
  /// **'進入考試'**
  String get liveExamOpen;

  /// No description provided for @liveReconnecting.
  ///
  /// In zh, this message translates to:
  /// **'即時連線中斷，正在重新連線…'**
  String get liveReconnecting;

  /// No description provided for @liveRetry.
  ///
  /// In zh, this message translates to:
  /// **'重試'**
  String get liveRetry;

  /// No description provided for @examsToday.
  ///
  /// In zh, this message translates to:
  /// **'今天的考試'**
  String get examsToday;

  /// No description provided for @examsView.
  ///
  /// In zh, this message translates to:
  /// **'查看'**
  String get examsView;

  /// No description provided for @examsTitle.
  ///
  /// In zh, this message translates to:
  /// **'考試'**
  String get examsTitle;

  /// No description provided for @examsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有考試'**
  String get examsEmpty;

  /// No description provided for @errorGoSignIn.
  ///
  /// In zh, this message translates to:
  /// **'前往登入'**
  String get errorGoSignIn;

  /// No description provided for @drawCountDecrease.
  ///
  /// In zh, this message translates to:
  /// **'減少抽取數量'**
  String get drawCountDecrease;

  /// No description provided for @drawCountIncrease.
  ///
  /// In zh, this message translates to:
  /// **'增加抽取數量'**
  String get drawCountIncrease;

  /// No description provided for @projectorReconnecting.
  ///
  /// In zh, this message translates to:
  /// **'重新連線中…'**
  String get projectorReconnecting;

  /// No description provided for @projectorDisconnected.
  ///
  /// In zh, this message translates to:
  /// **'連線已中斷'**
  String get projectorDisconnected;

  /// No description provided for @projectorRefreshFailed.
  ///
  /// In zh, this message translates to:
  /// **'更新失敗，稍後重試'**
  String get projectorRefreshFailed;

  /// No description provided for @projectorLastUpdated.
  ///
  /// In zh, this message translates to:
  /// **'最後更新 {time}'**
  String projectorLastUpdated(String time);

  /// No description provided for @peerProjectorResultsLater.
  ///
  /// In zh, this message translates to:
  /// **'評分進行中，名次與分數於結束後公布'**
  String get peerProjectorResultsLater;

  /// No description provided for @peerProjectorMember.
  ///
  /// In zh, this message translates to:
  /// **'成員 {n}'**
  String peerProjectorMember(int n);

  /// No description provided for @liveProjectorWaiting.
  ///
  /// In zh, this message translates to:
  /// **'等待作答…'**
  String get liveProjectorWaiting;

  /// No description provided for @liveProjectorWaitingHint.
  ///
  /// In zh, this message translates to:
  /// **'請以手機或電腦開啟 UniCou，進入本課程作答'**
  String get liveProjectorWaitingHint;

  /// No description provided for @actUnsavedTitle.
  ///
  /// In zh, this message translates to:
  /// **'有未儲存的變更'**
  String get actUnsavedTitle;

  /// No description provided for @actUnsavedMessage.
  ///
  /// In zh, this message translates to:
  /// **'離開後，此題尚未儲存的內容將會遺失。確定要離開嗎？'**
  String get actUnsavedMessage;

  /// No description provided for @unsavedChangesMessage.
  ///
  /// In zh, this message translates to:
  /// **'離開後，尚未儲存的內容將會遺失。確定要離開嗎？'**
  String get unsavedChangesMessage;

  /// No description provided for @actDiscard.
  ///
  /// In zh, this message translates to:
  /// **'放棄變更'**
  String get actDiscard;

  /// No description provided for @feedbackResetConfirm.
  ///
  /// In zh, this message translates to:
  /// **'重新統計將清除目前所有學生的回饋，且無法復原。確定要重新統計嗎？'**
  String get feedbackResetConfirm;

  /// No description provided for @liveStopConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'結束作答？'**
  String get liveStopConfirmTitle;

  /// No description provided for @liveStopConfirmMessage.
  ///
  /// In zh, this message translates to:
  /// **'結束後，學生將無法繼續作答。'**
  String get liveStopConfirmMessage;

  /// No description provided for @liveStopDone.
  ///
  /// In zh, this message translates to:
  /// **'已結束作答'**
  String get liveStopDone;

  /// No description provided for @liveStopUndo.
  ///
  /// In zh, this message translates to:
  /// **'復原（重新開放）'**
  String get liveStopUndo;

  /// No description provided for @liveAttendanceRunning.
  ///
  /// In zh, this message translates to:
  /// **'點名進行中'**
  String get liveAttendanceRunning;

  /// No description provided for @liveGoAttendance.
  ///
  /// In zh, this message translates to:
  /// **'前往點名'**
  String get liveGoAttendance;

  /// No description provided for @projectorTimeUp.
  ///
  /// In zh, this message translates to:
  /// **'時間到'**
  String get projectorTimeUp;

  /// No description provided for @projectorFullscreen.
  ///
  /// In zh, this message translates to:
  /// **'全螢幕'**
  String get projectorFullscreen;

  /// No description provided for @projectorHintStep.
  ///
  /// In zh, this message translates to:
  /// **'空白鍵、→、PageDown：下一步；←、PageUp：上一步'**
  String get projectorHintStep;

  /// No description provided for @projectorHintScroll.
  ///
  /// In zh, this message translates to:
  /// **'空白鍵、→、PageDown：往下；←、PageUp：往上'**
  String get projectorHintScroll;

  /// No description provided for @projectorHintFullscreen.
  ///
  /// In zh, this message translates to:
  /// **'F 全螢幕'**
  String get projectorHintFullscreen;

  /// No description provided for @projectorHintExit.
  ///
  /// In zh, this message translates to:
  /// **'Esc 退出'**
  String get projectorHintExit;

  /// No description provided for @projectorHintLandscape.
  ///
  /// In zh, this message translates to:
  /// **'橫向擺放可顯示更多內容'**
  String get projectorHintLandscape;

  /// No description provided for @projectorScanToJoin.
  ///
  /// In zh, this message translates to:
  /// **'掃描 QR code 加入課程，將自動填入加課碼'**
  String get projectorScanToJoin;

  /// No description provided for @projectorScanToCheckIn.
  ///
  /// In zh, this message translates to:
  /// **'掃描 QR code 直接簽到'**
  String get projectorScanToCheckIn;

  /// No description provided for @projectorQrCheckInLabel.
  ///
  /// In zh, this message translates to:
  /// **'簽到頁面的 QR code'**
  String get projectorQrCheckInLabel;

  /// No description provided for @projectorQrJoinLabel.
  ///
  /// In zh, this message translates to:
  /// **'加入課程頁面的 QR code，加課碼 {code}'**
  String projectorQrJoinLabel(String code);

  /// No description provided for @courseCopyTitle.
  ///
  /// In zh, this message translates to:
  /// **'複製課程至新學期'**
  String get courseCopyTitle;

  /// No description provided for @courseCopyHint.
  ///
  /// In zh, this message translates to:
  /// **'使用本課程的題目與作業建立新課程，本課程不受影響。'**
  String get courseCopyHint;

  /// No description provided for @courseCopyOpen.
  ///
  /// In zh, this message translates to:
  /// **'複製課程'**
  String get courseCopyOpen;

  /// No description provided for @courseCopyView.
  ///
  /// In zh, this message translates to:
  /// **'查看複製狀態'**
  String get courseCopyView;

  /// No description provided for @courseCopyNewTitle.
  ///
  /// In zh, this message translates to:
  /// **'新課程名稱'**
  String get courseCopyNewTitle;

  /// No description provided for @courseCopyStart.
  ///
  /// In zh, this message translates to:
  /// **'開始複製'**
  String get courseCopyStart;

  /// No description provided for @courseCopyIncludesTitle.
  ///
  /// In zh, this message translates to:
  /// **'將複製至新課程'**
  String get courseCopyIncludesTitle;

  /// No description provided for @courseCopyIncludesContent.
  ///
  /// In zh, this message translates to:
  /// **'章節、所有題目與考卷（含圖片與附件）'**
  String get courseCopyIncludesContent;

  /// No description provided for @courseCopyIncludesAssignments.
  ///
  /// In zh, this message translates to:
  /// **'作業（皆設為草稿，並清除截止時間）'**
  String get courseCopyIncludesAssignments;

  /// No description provided for @courseCopyIncludesSettings.
  ///
  /// In zh, this message translates to:
  /// **'課程說明與設定、節次表、成績加權、學習預警規則'**
  String get courseCopyIncludesSettings;

  /// No description provided for @courseCopyExcludesTitle.
  ///
  /// In zh, this message translates to:
  /// **'不會複製'**
  String get courseCopyExcludesTitle;

  /// No description provided for @courseCopyExcludesPeople.
  ///
  /// In zh, this message translates to:
  /// **'學生、助教、共同教師與分組（將重新產生加課碼）'**
  String get courseCopyExcludesPeople;

  /// No description provided for @courseCopyExcludesRecords.
  ///
  /// In zh, this message translates to:
  /// **'作答、成績、出缺席、公告與討論'**
  String get courseCopyExcludesRecords;

  /// No description provided for @courseCopyExcludesSchedule.
  ///
  /// In zh, this message translates to:
  /// **'每週上課時間、點名排程、依日期自動建立的章節'**
  String get courseCopyExcludesSchedule;

  /// No description provided for @courseCopyExcludesSeb.
  ///
  /// In zh, this message translates to:
  /// **'考試防護設定（Safe Exam Browser 等），需在新課程重新設定'**
  String get courseCopyExcludesSeb;

  /// No description provided for @courseCopyCrossSchool.
  ///
  /// In zh, this message translates to:
  /// **'這門課屬於另一所學校，無法複製到你目前的學校。'**
  String get courseCopyCrossSchool;

  /// No description provided for @courseCopyRunning.
  ///
  /// In zh, this message translates to:
  /// **'正在複製課程…'**
  String get courseCopyRunning;

  /// No description provided for @courseCopyRunningHint.
  ///
  /// In zh, this message translates to:
  /// **'關閉此視窗後，複製仍將繼續進行。完成前請勿結束或重新整理 UniCou。'**
  String get courseCopyRunningHint;

  /// No description provided for @courseCopyFiles.
  ///
  /// In zh, this message translates to:
  /// **'正在複製檔案：{done} / {total}'**
  String courseCopyFiles(int done, int total);

  /// No description provided for @courseCopyInterrupted.
  ///
  /// In zh, this message translates to:
  /// **'複製已中斷，尚未完成。'**
  String get courseCopyInterrupted;

  /// No description provided for @courseCopyResumeHint.
  ///
  /// In zh, this message translates to:
  /// **'點選「繼續複製」將接續上次進度，不會建立第二門課程。'**
  String get courseCopyResumeHint;

  /// No description provided for @courseCopyResume.
  ///
  /// In zh, this message translates to:
  /// **'繼續複製'**
  String get courseCopyResume;

  /// No description provided for @courseCopyAbandon.
  ///
  /// In zh, this message translates to:
  /// **'放棄本次複製'**
  String get courseCopyAbandon;

  /// No description provided for @courseCopyDone.
  ///
  /// In zh, this message translates to:
  /// **'已建立新課程「{title}」'**
  String courseCopyDone(String title);

  /// No description provided for @courseCopyCounts.
  ///
  /// In zh, this message translates to:
  /// **'章節 {folders}、題目 {activities}、作業 {assignments}、檔案 {files}'**
  String courseCopyCounts(int folders, int activities, int assignments, int files);

  /// No description provided for @courseCopyNext.
  ///
  /// In zh, this message translates to:
  /// **'接下來可以邀請學生、設定上課時間，並為作業設定截止時間後發布。'**
  String get courseCopyNext;

  /// No description provided for @courseCopySebWarning.
  ///
  /// In zh, this message translates to:
  /// **'{n} 份考卷的考試防護設定未複製，請於開考前在新課程重新設定。'**
  String courseCopySebWarning(int n);

  /// No description provided for @courseCopyFilesMissing.
  ///
  /// In zh, this message translates to:
  /// **'{n} 個檔案的原始內容已不存在，因此未複製。請檢查新課程的題目圖片與作業附件。'**
  String courseCopyFilesMissing(int n);

  /// No description provided for @courseCopyGo.
  ///
  /// In zh, this message translates to:
  /// **'前往新課程'**
  String get courseCopyGo;

  /// No description provided for @itemAnalysisTitle.
  ///
  /// In zh, this message translates to:
  /// **'題目品質檢查'**
  String get itemAnalysisTitle;

  /// No description provided for @itemAnalysisStillOpen.
  ///
  /// In zh, this message translates to:
  /// **'此題目仍在作答中。結束作答後即可查看題目品質檢查。'**
  String get itemAnalysisStillOpen;

  /// No description provided for @itemAnalysisSettling.
  ///
  /// In zh, this message translates to:
  /// **'正在整理作答結果，請稍後再重新整理。'**
  String get itemAnalysisSettling;

  /// No description provided for @itemAnalysisNotClosed.
  ///
  /// In zh, this message translates to:
  /// **'此題目尚無已結束的作答。開放並結束作答後，結果將顯示於此。'**
  String get itemAnalysisNotClosed;

  /// No description provided for @itemAnalysisNoItems.
  ///
  /// In zh, this message translates to:
  /// **'此題目沒有題目內容。'**
  String get itemAnalysisNoItems;

  /// No description provided for @itemAnalysisToCheck.
  ///
  /// In zh, this message translates to:
  /// **'{total} 題中有 {n} 題建議檢查'**
  String itemAnalysisToCheck(int n, int total);

  /// No description provided for @itemAnalysisAllFine.
  ///
  /// In zh, this message translates to:
  /// **'沒有發現需要檢查的題目'**
  String get itemAnalysisAllFine;

  /// No description provided for @itemAnalysisCannotJudge.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有可評估的題目'**
  String get itemAnalysisCannotJudge;

  /// No description provided for @itemAnalysisBasis.
  ///
  /// In zh, this message translates to:
  /// **'依 {n} 人的作答自動比對，僅供參考。'**
  String itemAnalysisBasis(int n);

  /// No description provided for @itemAnalysisTooFewItems.
  ///
  /// In zh, this message translates to:
  /// **'另有 {n} 題作答人數不足。'**
  String itemAnalysisTooFewItems(int n);

  /// No description provided for @itemAnalysisFilterFlagged.
  ///
  /// In zh, this message translates to:
  /// **'僅顯示建議檢查的 {n} 題'**
  String itemAnalysisFilterFlagged(int n);

  /// No description provided for @itemCorrectRate.
  ///
  /// In zh, this message translates to:
  /// **'答對率 {rate}（{total} 人中 {correct} 人答對）'**
  String itemCorrectRate(String rate, int total, int correct);

  /// No description provided for @itemFlagMiskey.
  ///
  /// In zh, this message translates to:
  /// **'正確答案可能設定有誤'**
  String get itemFlagMiskey;

  /// No description provided for @itemFlagMiskeyWhy.
  ///
  /// In zh, this message translates to:
  /// **'整體表現較佳的學生較常選擇另一個選項。請核對正確答案。'**
  String get itemFlagMiskeyWhy;

  /// No description provided for @itemFlagNegative.
  ///
  /// In zh, this message translates to:
  /// **'表現較佳的學生答錯比例較高'**
  String get itemFlagNegative;

  /// No description provided for @itemFlagNegativeWhy.
  ///
  /// In zh, this message translates to:
  /// **'其他題表現較佳的學生，本題答對率低於表現較差的學生。題意可能造成誤解，或正確答案設定有誤。'**
  String get itemFlagNegativeWhy;

  /// No description provided for @itemFlagTooHard.
  ///
  /// In zh, this message translates to:
  /// **'難度偏高：答對率低於 30%'**
  String get itemFlagTooHard;

  /// No description provided for @itemFlagTooHardWhy.
  ///
  /// In zh, this message translates to:
  /// **'可能為相關內容尚未充分教授，或題目敘述不清楚，建議於課堂中再次說明。'**
  String get itemFlagTooHardWhy;

  /// No description provided for @itemFlagLow.
  ///
  /// In zh, this message translates to:
  /// **'無法區分理解程度'**
  String get itemFlagLow;

  /// No description provided for @itemFlagLowWhy.
  ///
  /// In zh, this message translates to:
  /// **'其他題表現較佳與較差的學生，本題答對率相近。'**
  String get itemFlagLowWhy;

  /// No description provided for @itemFlagUnused.
  ///
  /// In zh, this message translates to:
  /// **'部分錯誤選項極少被選擇'**
  String get itemFlagUnused;

  /// No description provided for @itemFlagUnusedWhy.
  ///
  /// In zh, this message translates to:
  /// **'選擇比例低於 5%，無法發揮鑑別作用。建議改為更具混淆性的內容。'**
  String get itemFlagUnusedWhy;

  /// No description provided for @itemFlagTooEasy.
  ///
  /// In zh, this message translates to:
  /// **'難度偏低：答對率高於 90%'**
  String get itemFlagTooEasy;

  /// No description provided for @itemFlagTooEasyWhy.
  ///
  /// In zh, this message translates to:
  /// **'若用於確認基本觀念，可予保留；若要區分理解程度，建議提高難度。'**
  String get itemFlagTooEasyWhy;

  /// No description provided for @itemNoProblem.
  ///
  /// In zh, this message translates to:
  /// **'沒有發現問題'**
  String get itemNoProblem;

  /// No description provided for @itemInsufficient.
  ///
  /// In zh, this message translates to:
  /// **'作答人數不足：至少需要 {min} 人，本題僅 {n} 人，無法評估。'**
  String itemInsufficient(int min, int n);

  /// No description provided for @itemNotScored.
  ///
  /// In zh, this message translates to:
  /// **'本題未設定正確答案，無法評估。'**
  String get itemNotScored;

  /// No description provided for @itemDistributionHidden.
  ///
  /// In zh, this message translates to:
  /// **'作答人數少於 {min} 人（目前 {n} 人），不顯示作答分布。'**
  String itemDistributionHidden(int min, int n);

  /// No description provided for @itemNoCompareRespondents.
  ///
  /// In zh, this message translates to:
  /// **'無法比較高分組與低分組：至少需要 {min} 人作答，目前 {n} 人。'**
  String itemNoCompareRespondents(int min, int n);

  /// No description provided for @itemNoCompareItems.
  ///
  /// In zh, this message translates to:
  /// **'無法比較高分組與低分組：分組依其他題的成績計算，每人至少須有 {min} 題設有正確答案的題目。'**
  String itemNoCompareItems(int min);

  /// No description provided for @itemNoCompareSpread.
  ///
  /// In zh, this message translates to:
  /// **'無法比較高分組與低分組：所有學生在其他題的成績相同。'**
  String get itemNoCompareSpread;

  /// No description provided for @itemShowDetail.
  ///
  /// In zh, this message translates to:
  /// **'檢視詳細作答情形'**
  String get itemShowDetail;

  /// No description provided for @itemHideDetail.
  ///
  /// In zh, this message translates to:
  /// **'收合詳細作答情形'**
  String get itemHideDetail;

  /// No description provided for @itemGroupsExplained.
  ///
  /// In zh, this message translates to:
  /// **'高分組、低分組：依其他題的答對比例排序，最高和最低的各 {n} 人。'**
  String itemGroupsExplained(int n);

  /// No description provided for @itemGroupsUpperHigher.
  ///
  /// In zh, this message translates to:
  /// **'高分組的答對率比低分組高 {points} 個百分點。'**
  String itemGroupsUpperHigher(int points);

  /// No description provided for @itemGroupsUpperLower.
  ///
  /// In zh, this message translates to:
  /// **'高分組的答對率比低分組低 {points} 個百分點。'**
  String itemGroupsUpperLower(int points);

  /// No description provided for @itemGroupsSame.
  ///
  /// In zh, this message translates to:
  /// **'高分組與低分組的答對率相同。'**
  String get itemGroupsSame;

  /// No description provided for @itemMultiShares.
  ///
  /// In zh, this message translates to:
  /// **'多選題可選擇多個選項，各選項比例合計可能超過 100%。'**
  String get itemMultiShares;

  /// No description provided for @itemOptionNumber.
  ///
  /// In zh, this message translates to:
  /// **'選項 {n}'**
  String itemOptionNumber(int n);

  /// No description provided for @itemCorrectOption.
  ///
  /// In zh, this message translates to:
  /// **'正確答案'**
  String get itemCorrectOption;

  /// No description provided for @itemOptionShare.
  ///
  /// In zh, this message translates to:
  /// **'全班 {rate} 選擇此選項（{n} 人）'**
  String itemOptionShare(String rate, int n);

  /// No description provided for @itemOptionGroups.
  ///
  /// In zh, this message translates to:
  /// **'高分組 {upper}、低分組 {lower}'**
  String itemOptionGroups(String upper, String lower);

  /// No description provided for @itemOptionMiskey.
  ///
  /// In zh, this message translates to:
  /// **'高分組選擇此選項的人數多於正確答案'**
  String get itemOptionMiskey;

  /// No description provided for @itemOptionAttractsStrong.
  ///
  /// In zh, this message translates to:
  /// **'高分組選擇此錯誤選項的比例高於低分組'**
  String get itemOptionAttractsStrong;

  /// No description provided for @itemOptionUnused.
  ///
  /// In zh, this message translates to:
  /// **'選取率極低'**
  String get itemOptionUnused;

  /// No description provided for @itemBlank.
  ///
  /// In zh, this message translates to:
  /// **'沒有作答：{n} 人'**
  String itemBlank(int n);

  /// No description provided for @itemOther.
  ///
  /// In zh, this message translates to:
  /// **'選「其他」：{n} 人'**
  String itemOther(int n);

  /// No description provided for @inviteExpiresOn.
  ///
  /// In zh, this message translates to:
  /// **'邀請效期至 {date}'**
  String inviteExpiresOn(String date);

  /// No description provided for @inviteExpiringOn.
  ///
  /// In zh, this message translates to:
  /// **'即將到期：邀請期限至 {date}'**
  String inviteExpiringOn(String date);

  /// No description provided for @inviteExpiredOn.
  ///
  /// In zh, this message translates to:
  /// **'邀請已於 {date} 過期'**
  String inviteExpiredOn(String date);

  /// No description provided for @inviteRenew.
  ///
  /// In zh, this message translates to:
  /// **'續期邀請'**
  String get inviteRenew;

  /// No description provided for @inviteRenewAll.
  ///
  /// In zh, this message translates to:
  /// **'全部邀請續期'**
  String get inviteRenewAll;

  /// No description provided for @inviteExpiringSummary.
  ///
  /// In zh, this message translates to:
  /// **'{n} 份邀請將在 {days} 天內到期。到期未認領的成員會從名單移除。'**
  String inviteExpiringSummary(int n, int days);

  /// No description provided for @inviteRenewed.
  ///
  /// In zh, this message translates to:
  /// **'已續期 {n} 份邀請，效期至 {date}。'**
  String inviteRenewed(int n, String date);

  /// No description provided for @inviteRenewActivated.
  ///
  /// In zh, this message translates to:
  /// **'{n} 人已經登入啟用，不需要續期。'**
  String inviteRenewActivated(int n);

  /// No description provided for @inviteRenewFailed.
  ///
  /// In zh, this message translates to:
  /// **'{n} 份無法續期：帳號服務找不到。到期移除後請重新匯入。'**
  String inviteRenewFailed(int n);

  /// No description provided for @inviteRenewNone.
  ///
  /// In zh, this message translates to:
  /// **'沒有待認領的邀請'**
  String get inviteRenewNone;

  /// No description provided for @studentNoStateClaimed.
  ///
  /// In zh, this message translates to:
  /// **'自填學號，待確認'**
  String get studentNoStateClaimed;

  /// No description provided for @studentNoStateConflict.
  ///
  /// In zh, this message translates to:
  /// **'學號衝突'**
  String get studentNoStateConflict;

  /// No description provided for @studentNoConflictsSummary.
  ///
  /// In zh, this message translates to:
  /// **'{n, plural, =0{學號衝突皆已處理。} other{{n} 位學生的學號衝突，請確認學號歸屬。}}'**
  String studentNoConflictsSummary(int n);

  /// No description provided for @studentNoConflictsOnly.
  ///
  /// In zh, this message translates to:
  /// **'僅顯示學號衝突'**
  String get studentNoConflictsOnly;

  /// No description provided for @rosterFilterAll.
  ///
  /// In zh, this message translates to:
  /// **'顯示全部'**
  String get rosterFilterAll;

  /// No description provided for @studentNoConfirm.
  ///
  /// In zh, this message translates to:
  /// **'確認這個學號'**
  String get studentNoConfirm;

  /// No description provided for @studentNoChange.
  ///
  /// In zh, this message translates to:
  /// **'改成其他學號'**
  String get studentNoChange;

  /// No description provided for @studentNoSet.
  ///
  /// In zh, this message translates to:
  /// **'設定學號'**
  String get studentNoSet;

  /// No description provided for @studentNoClear.
  ///
  /// In zh, this message translates to:
  /// **'清除學號'**
  String get studentNoClear;

  /// No description provided for @studentNoTakenAtJoin.
  ///
  /// In zh, this message translates to:
  /// **'加入時填的學號 {no} 已有人使用'**
  String studentNoTakenAtJoin(String no);

  /// No description provided for @studentNoTakenDismiss.
  ///
  /// In zh, this message translates to:
  /// **'略過這個衝突'**
  String get studentNoTakenDismiss;

  /// No description provided for @studentNoTakenDismissMessage.
  ///
  /// In zh, this message translates to:
  /// **'「{name}」將維持沒有學號，名單不再提示學號 {no} 已有人使用。之後仍可設定學號。確定略過嗎？'**
  String studentNoTakenDismissMessage(String name, String no);

  /// No description provided for @studentNoConfirmMessage.
  ///
  /// In zh, this message translates to:
  /// **'確認後，其他自行填寫或衝突中使用此學號的學生，其學號將被清除。確定學號 {no} 屬於「{name}」嗎？'**
  String studentNoConfirmMessage(String name, String no);

  /// No description provided for @studentNoClearMessage.
  ///
  /// In zh, this message translates to:
  /// **'清除後可重新填寫學號。確定要清除「{name}」的學號嗎？'**
  String studentNoClearMessage(String name);

  /// No description provided for @studentNoSaved.
  ///
  /// In zh, this message translates to:
  /// **'學號已更新'**
  String get studentNoSaved;

  /// No description provided for @importStudentNoConflicts.
  ///
  /// In zh, this message translates to:
  /// **'學號衝突 {n}'**
  String importStudentNoConflicts(int n);

  /// No description provided for @importConflictsNote.
  ///
  /// In zh, this message translates to:
  /// **'學號衝突的資料列仍會匯入，名單中雙方都會標示「學號衝突」。匯入後，請在名單中確認學號歸屬。'**
  String get importConflictsNote;

  /// No description provided for @importClaimConflict.
  ///
  /// In zh, this message translates to:
  /// **'與「{name}」自填的學號相同'**
  String importClaimConflict(String name);

  /// No description provided for @importConflictsDone.
  ///
  /// In zh, this message translates to:
  /// **'其中 {n} 位的學號與學生自填的相同，請在名單確認。'**
  String importConflictsDone(int n);

  /// No description provided for @dupTag.
  ///
  /// In zh, this message translates to:
  /// **'可能重複，查看說明'**
  String get dupTag;

  /// No description provided for @dupTitle.
  ///
  /// In zh, this message translates to:
  /// **'可能是重複的帳號'**
  String get dupTitle;

  /// No description provided for @dupIntro.
  ///
  /// In zh, this message translates to:
  /// **'下列帳號可能與「{name}」（{email}）為同一人。此為系統推測，不會自動處理。'**
  String dupIntro(String name, String email);

  /// No description provided for @dupReasonStudentNo.
  ///
  /// In zh, this message translates to:
  /// **'學號相同'**
  String get dupReasonStudentNo;

  /// No description provided for @dupReasonName.
  ///
  /// In zh, this message translates to:
  /// **'姓名相同，且至少一方沒有學號（也可能為同名的不同人）'**
  String get dupReasonName;

  /// No description provided for @dupActivated.
  ///
  /// In zh, this message translates to:
  /// **'已啟用'**
  String get dupActivated;

  /// No description provided for @dupAdviceRemoveSelfJoined.
  ///
  /// In zh, this message translates to:
  /// **'此帳號以加課碼自行加入，{email} 則是名單中尚未認領的邀請。與學生確認為同一人後，請學生以 {email} 登入認領，再自行合併兩個帳號。也可直接移除此帳號，但未合併時，其在本課程的紀錄不會轉移。'**
  String dupAdviceRemoveSelfJoined(String email);

  /// No description provided for @dupAdviceTwinActivated.
  ///
  /// In zh, this message translates to:
  /// **'此邀請尚未認領，而 {email} 已在使用中。若該帳號是以加課碼加入，請至該列查看說明。'**
  String dupAdviceTwinActivated(String email);

  /// No description provided for @dupAdviceBothActivated.
  ///
  /// In zh, this message translates to:
  /// **'兩個帳號皆已啟用。與學生確認為同一人後，請學生自行合併帳號。僅移除其中一個帳號，不會轉移其紀錄。'**
  String get dupAdviceBothActivated;

  /// No description provided for @dupAdviceCheck.
  ///
  /// In zh, this message translates to:
  /// **'請與學生確認使用的信箱。若為同一人，認領邀請後可由學生自行合併；僅移除帳號不會轉移其紀錄。'**
  String get dupAdviceCheck;

  /// No description provided for @dupRemoveSelfJoined.
  ///
  /// In zh, this message translates to:
  /// **'移除這個自行加入的帳號'**
  String get dupRemoveSelfJoined;

  /// No description provided for @dupAccountCenter.
  ///
  /// In zh, this message translates to:
  /// **'合併須由學生本人在帳號中心操作。出缺席與成績將合併；同一筆紀錄重複時，保留學校信箱帳號的紀錄，並刪除另一筆，無法復原。兩個帳號在同一課程中分別為教職員與學生時，無法合併。'**
  String get dupAccountCenter;

  /// No description provided for @dupCopyAccountCenter.
  ///
  /// In zh, this message translates to:
  /// **'複製帳號中心網址'**
  String get dupCopyAccountCenter;

  /// No description provided for @mergeRefused.
  ///
  /// In zh, this message translates to:
  /// **'帳號合併未成功（{date}）：{reason}'**
  String mergeRefused(String date, String reason);

  /// No description provided for @mergeRefusedRole.
  ///
  /// In zh, this message translates to:
  /// **'兩個帳號在某課程中分別為教師或助教與學生，無法合併。'**
  String get mergeRefusedRole;

  /// No description provided for @mergeRefusedBusy.
  ///
  /// In zh, this message translates to:
  /// **'課程當時正在點名或作答，或有尚未結束的考試時段。請學生於結束後重新合併。'**
  String get mergeRefusedBusy;

  /// No description provided for @mergeRefusedSuspended.
  ///
  /// In zh, this message translates to:
  /// **'這兩個帳號目前無法合併，請學生聯絡 UniCou 管理員。'**
  String get mergeRefusedSuspended;

  /// No description provided for @mergeRefusedOther.
  ///
  /// In zh, this message translates to:
  /// **'系統未接受此次合併。請學生重新操作。'**
  String get mergeRefusedOther;

  /// No description provided for @joinStudentNo.
  ///
  /// In zh, this message translates to:
  /// **'學號'**
  String get joinStudentNo;

  /// No description provided for @joinStudentNoHelp.
  ///
  /// In zh, this message translates to:
  /// **'教師以學號核對名單，請填寫學校核發的學號。'**
  String get joinStudentNoHelp;

  /// No description provided for @claimTitle.
  ///
  /// In zh, this message translates to:
  /// **'請先確認學號'**
  String get claimTitle;

  /// No description provided for @claimCheck.
  ///
  /// In zh, this message translates to:
  /// **'本課程名單中，學號「{no}」已有一份尚未認領的邀請。為避免誤認他人的邀請，請先確認學號是否正確。'**
  String claimCheck(String no);

  /// No description provided for @claimCheckNoNumber.
  ///
  /// In zh, this message translates to:
  /// **'本課程名單中，你的學號已有一份尚未認領的邀請。請先確認帳號中的學號是否正確。'**
  String get claimCheckNoNumber;

  /// No description provided for @claimSignIn.
  ///
  /// In zh, this message translates to:
  /// **'若學號正確，請登出後改用學校信箱（@{domain} 結尾）登入，即可進入課程，無須再輸入加課碼。'**
  String claimSignIn(String domain);

  /// No description provided for @claimSignInNoDomain.
  ///
  /// In zh, this message translates to:
  /// **'若學號正確，請登出後改用學校信箱登入，即可進入課程，無須再輸入加課碼。'**
  String get claimSignInNoDomain;

  /// No description provided for @claimAskTeacher.
  ///
  /// In zh, this message translates to:
  /// **'若無此信箱，或登入後仍未顯示課程，請聯絡教師。'**
  String get claimAskTeacher;

  /// No description provided for @claimEdit.
  ///
  /// In zh, this message translates to:
  /// **'返回檢查學號'**
  String get claimEdit;

  /// No description provided for @claimSignOut.
  ///
  /// In zh, this message translates to:
  /// **'登出，改用學校信箱登入'**
  String get claimSignOut;

  /// No description provided for @actMisconceptionToggle.
  ///
  /// In zh, this message translates to:
  /// **'標記錯誤選項的迷思概念（選填）'**
  String get actMisconceptionToggle;

  /// No description provided for @actMisconceptionHint.
  ///
  /// In zh, this message translates to:
  /// **'填寫選擇此選項的學生可能有的誤解，結果會納入題目品質檢查。僅教師與助教可查看。'**
  String get actMisconceptionHint;

  /// No description provided for @actMisconceptionLabel.
  ///
  /// In zh, this message translates to:
  /// **'選項 {letter} 的迷思概念'**
  String actMisconceptionLabel(String letter);

  /// No description provided for @qimpMisconceptions.
  ///
  /// In zh, this message translates to:
  /// **'迷思概念：{list}'**
  String qimpMisconceptions(String list);

  /// No description provided for @qimpFieldMisconception.
  ///
  /// In zh, this message translates to:
  /// **'迷思概念'**
  String get qimpFieldMisconception;

  /// No description provided for @misconTitle.
  ///
  /// In zh, this message translates to:
  /// **'全班最常見的迷思概念'**
  String get misconTitle;

  /// No description provided for @misconShare.
  ///
  /// In zh, this message translates to:
  /// **'{n} 人（{rate}）選擇此類答案，共 {total} 人作答'**
  String misconShare(int n, String rate, int total);

  /// No description provided for @misconWhere.
  ///
  /// In zh, this message translates to:
  /// **'出現在{list}'**
  String misconWhere(String list);

  /// No description provided for @misconTooFew.
  ///
  /// In zh, this message translates to:
  /// **'作答人數未達 {min} 人，暫不統計迷思概念。'**
  String misconTooFew(int min);

  /// No description provided for @misconNobody.
  ///
  /// In zh, this message translates to:
  /// **'沒有學生選擇已標記迷思概念的答案。'**
  String get misconNobody;

  /// No description provided for @itemOptionMisconception.
  ///
  /// In zh, this message translates to:
  /// **'迷思概念：{label}'**
  String itemOptionMisconception(String label);

  /// No description provided for @v_activities_validation_misconceptionTooLong.
  ///
  /// In zh, this message translates to:
  /// **'迷思概念最多 60 個字'**
  String get v_activities_validation_misconceptionTooLong;

  /// No description provided for @v_activities_validation_sectionTooLong.
  ///
  /// In zh, this message translates to:
  /// **'部分標題最多 100 個字'**
  String get v_activities_validation_sectionTooLong;

  /// No description provided for @v_activities_validation_sectionInvalid.
  ///
  /// In zh, this message translates to:
  /// **'部分標題僅能有一行，且不可包含換行或控制字元'**
  String get v_activities_validation_sectionInvalid;

  /// No description provided for @v_activities_validation_sectionKind.
  ///
  /// In zh, this message translates to:
  /// **'僅考卷與題組可劃分部分'**
  String get v_activities_validation_sectionKind;

  /// No description provided for @v_activities_validation_misconceptionInvalid.
  ///
  /// In zh, this message translates to:
  /// **'迷思概念不可包含換行或控制字元'**
  String get v_activities_validation_misconceptionInvalid;

  /// No description provided for @v_qimport_validation_misconceptionTooLong.
  ///
  /// In zh, this message translates to:
  /// **'迷思概念最多 60 個字'**
  String get v_qimport_validation_misconceptionTooLong;

  /// No description provided for @v_qimport_validation_misconceptionInvalid.
  ///
  /// In zh, this message translates to:
  /// **'迷思概念不可包含換行或控制字元'**
  String get v_qimport_validation_misconceptionInvalid;

  /// No description provided for @v_qimport_validation_misconceptionNoOption.
  ///
  /// In zh, this message translates to:
  /// **'已填寫迷思概念，但對應的選項為空白'**
  String get v_qimport_validation_misconceptionNoOption;

  /// No description provided for @wrongConcentrated.
  ///
  /// In zh, this message translates to:
  /// **'錯誤集中：建議重新講解'**
  String get wrongConcentrated;

  /// No description provided for @wrongConcentratedWhy.
  ///
  /// In zh, this message translates to:
  /// **'答錯的學生中有 {rate} 選擇相同答案「{option}」，可能有共同的誤解。'**
  String wrongConcentratedWhy(String rate, String option);

  /// No description provided for @wrongScattered.
  ///
  /// In zh, this message translates to:
  /// **'錯誤分散：建議先複習基礎'**
  String get wrongScattered;

  /// No description provided for @wrongScatteredWhy.
  ///
  /// In zh, this message translates to:
  /// **'錯誤作答分散於不同答案，可能是本題所需的基礎觀念尚未熟悉。'**
  String get wrongScatteredWhy;

  /// No description provided for @qualityLongestKey.
  ///
  /// In zh, this message translates to:
  /// **'正確答案（{letter}）明顯比其他選項長，學生可能依長度猜出答案。'**
  String qualityLongestKey(String letter);

  /// No description provided for @qualitySimilar.
  ///
  /// In zh, this message translates to:
  /// **'選項 {a} 與 {b} 的內容高度相似。'**
  String qualitySimilar(String a, String b);

  /// No description provided for @qualityIgnorable.
  ///
  /// In zh, this message translates to:
  /// **'此為提示，不影響儲存與使用。'**
  String get qualityIgnorable;

  /// No description provided for @qimpWarned.
  ///
  /// In zh, this message translates to:
  /// **'{n} 題有提示'**
  String qimpWarned(int n);

  /// No description provided for @memberAuditing.
  ///
  /// In zh, this message translates to:
  /// **'試聽生'**
  String get memberAuditing;

  /// No description provided for @memberAddAuditing.
  ///
  /// In zh, this message translates to:
  /// **'以試聽生身分加入（可作答，不計分）'**
  String get memberAddAuditing;

  /// No description provided for @gradeAuditing.
  ///
  /// In zh, this message translates to:
  /// **'你是這門課的試聽生，不計算學期成績。'**
  String get gradeAuditing;

  /// No description provided for @importFrozen.
  ///
  /// In zh, this message translates to:
  /// **'正式名單已凍結，無法匯入新學生。如需新增學生，請授課教師先解除凍結。'**
  String get importFrozen;

  /// No description provided for @importPromotes.
  ///
  /// In zh, this message translates to:
  /// **'檔案中有 {count} 位目前是試聽生，匯入後會改為正式學生。'**
  String importPromotes(int count);

  /// No description provided for @importPromoted.
  ///
  /// In zh, this message translates to:
  /// **'{count} 位試聽生改為正式學生'**
  String importPromoted(int count);

  /// No description provided for @importMissing.
  ///
  /// In zh, this message translates to:
  /// **'{count} 位現有學生不在這份名單中'**
  String importMissing(int count);

  /// No description provided for @importMissingNote.
  ///
  /// In zh, this message translates to:
  /// **'匯入不會移除任何人；若已退選，請自行移除。'**
  String get importMissingNote;

  /// No description provided for @enrolTitle.
  ///
  /// In zh, this message translates to:
  /// **'加退選對帳'**
  String get enrolTitle;

  /// No description provided for @enrolRoster.
  ///
  /// In zh, this message translates to:
  /// **'正式名單'**
  String get enrolRoster;

  /// No description provided for @enrolFreeze.
  ///
  /// In zh, this message translates to:
  /// **'凍結正式名單'**
  String get enrolFreeze;

  /// No description provided for @enrolUnfreeze.
  ///
  /// In zh, this message translates to:
  /// **'解除凍結'**
  String get enrolUnfreeze;

  /// No description provided for @enrolFreezeConfirm.
  ///
  /// In zh, this message translates to:
  /// **'目前有 {count} 位計分學生。凍結後，無法新增或移除正式學生，也無法切換試聽身分；以加課碼加入者將成為試聽生。授課教師可解除凍結。確定要凍結嗎？'**
  String enrolFreezeConfirm(int count);

  /// No description provided for @enrolUnfreezeConfirm.
  ///
  /// In zh, this message translates to:
  /// **'解除後，名單與成績分母可再次變動，本次解除會留下紀錄。確定要解除凍結嗎？'**
  String get enrolUnfreezeConfirm;

  /// No description provided for @enrolNotFrozen.
  ///
  /// In zh, this message translates to:
  /// **'尚未凍結，目前 {count} 位計分學生。'**
  String enrolNotFrozen(int count);

  /// No description provided for @enrolFrozen.
  ///
  /// In zh, this message translates to:
  /// **'{time} 由 {name} 凍結，{count} 位計分學生。'**
  String enrolFrozen(String time, String name, int count);

  /// No description provided for @enrolFreezeHistory.
  ///
  /// In zh, this message translates to:
  /// **'紀錄：{frozenAt} {frozenBy} 凍結，{unfrozenAt} {unfrozenBy} 解除。'**
  String enrolFreezeHistory(String frozenAt, String frozenBy, String unfrozenAt, String unfrozenBy);

  /// No description provided for @enrolDiffs.
  ///
  /// In zh, this message translates to:
  /// **'名單差異報告'**
  String get enrolDiffs;

  /// No description provided for @enrolNoDiffs.
  ///
  /// In zh, this message translates to:
  /// **'匯入名單或校務同步有變動時，差異會列在這裡。'**
  String get enrolNoDiffs;

  /// No description provided for @enrolSourceImport.
  ///
  /// In zh, this message translates to:
  /// **'名單匯入'**
  String get enrolSourceImport;

  /// No description provided for @enrolSourceSync.
  ///
  /// In zh, this message translates to:
  /// **'校務同步'**
  String get enrolSourceSync;

  /// No description provided for @enrolNotApplied.
  ///
  /// In zh, this message translates to:
  /// **'名單已凍結，未套用'**
  String get enrolNotApplied;

  /// No description provided for @enrolDiffCounts.
  ///
  /// In zh, this message translates to:
  /// **'新增 {added}・退選 {removed}・不在名單 {missing}'**
  String enrolDiffCounts(int added, int removed, int missing);

  /// No description provided for @enrolAdded.
  ///
  /// In zh, this message translates to:
  /// **'新增'**
  String get enrolAdded;

  /// No description provided for @enrolRemoved.
  ///
  /// In zh, this message translates to:
  /// **'退選'**
  String get enrolRemoved;

  /// No description provided for @enrolMissing.
  ///
  /// In zh, this message translates to:
  /// **'不在名單中（未移除）'**
  String get enrolMissing;

  /// No description provided for @enrolAuditors.
  ///
  /// In zh, this message translates to:
  /// **'試聽生'**
  String get enrolAuditors;

  /// No description provided for @enrolAuditorsNote.
  ///
  /// In zh, this message translates to:
  /// **'開啟後，該學生為試聽生：可作答、簽到與繳交作業，但不計分，也不列入成績統計。'**
  String get enrolAuditorsNote;

  /// No description provided for @enrolWithdrawn.
  ///
  /// In zh, this message translates to:
  /// **'已退選（{count}）'**
  String enrolWithdrawn(int count);

  /// No description provided for @enrolNoWithdrawn.
  ///
  /// In zh, this message translates to:
  /// **'沒有退選的學生。退選者的作答與成績紀錄會保留。'**
  String get enrolNoWithdrawn;

  /// No description provided for @gbTitle.
  ///
  /// In zh, this message translates to:
  /// **'回填學校計分簿'**
  String get gbTitle;

  /// No description provided for @gbIntro.
  ///
  /// In zh, this message translates to:
  /// **'上傳學校提供的 Excel 計分簿（.xlsx），並指定學號欄與要填入的欄位。系統將依學號填入分數，其他欄位與格式維持不變。下載前請先確認預檢報告。'**
  String get gbIntro;

  /// No description provided for @gbPick.
  ///
  /// In zh, this message translates to:
  /// **'選擇 .xlsx 檔'**
  String get gbPick;

  /// No description provided for @gbSheet.
  ///
  /// In zh, this message translates to:
  /// **'工作表'**
  String get gbSheet;

  /// No description provided for @gbHeaderRow.
  ///
  /// In zh, this message translates to:
  /// **'標題列'**
  String get gbHeaderRow;

  /// No description provided for @gbNoHeader.
  ///
  /// In zh, this message translates to:
  /// **'沒有標題列'**
  String get gbNoHeader;

  /// No description provided for @gbRowOption.
  ///
  /// In zh, this message translates to:
  /// **'第 {row} 列：{preview}'**
  String gbRowOption(int row, String preview);

  /// No description provided for @gbIdColumn.
  ///
  /// In zh, this message translates to:
  /// **'學號欄'**
  String get gbIdColumn;

  /// No description provided for @gbFills.
  ///
  /// In zh, this message translates to:
  /// **'要填入的成績'**
  String get gbFills;

  /// No description provided for @gbScore.
  ///
  /// In zh, this message translates to:
  /// **'成績'**
  String get gbScore;

  /// No description provided for @gbIntoColumn.
  ///
  /// In zh, this message translates to:
  /// **'填入欄位'**
  String get gbIntoColumn;

  /// No description provided for @gbAddFill.
  ///
  /// In zh, this message translates to:
  /// **'新增填入欄位'**
  String get gbAddFill;

  /// No description provided for @gbRemoveFill.
  ///
  /// In zh, this message translates to:
  /// **'移除此填入欄位'**
  String get gbRemoveFill;

  /// No description provided for @gbCheck.
  ///
  /// In zh, this message translates to:
  /// **'產生預檢報告'**
  String get gbCheck;

  /// No description provided for @gbReport.
  ///
  /// In zh, this message translates to:
  /// **'預檢報告'**
  String get gbReport;

  /// No description provided for @gbSummary.
  ///
  /// In zh, this message translates to:
  /// **'檔案中 {students} 位學生，將填入 {changes} 格，{issues} 項需要注意。'**
  String gbSummary(int students, int changes, int issues);

  /// No description provided for @gbMissingScore.
  ///
  /// In zh, this message translates to:
  /// **'缺分（不填）'**
  String get gbMissingScore;

  /// No description provided for @gbDuplicate.
  ///
  /// In zh, this message translates to:
  /// **'學號重複'**
  String get gbDuplicate;

  /// No description provided for @gbWithdrawn.
  ///
  /// In zh, this message translates to:
  /// **'停修／退選'**
  String get gbWithdrawn;

  /// No description provided for @gbOutOfRange.
  ///
  /// In zh, this message translates to:
  /// **'超出 0–100'**
  String get gbOutOfRange;

  /// No description provided for @gbNotSubmitted.
  ///
  /// In zh, this message translates to:
  /// **'有未繳交的項目'**
  String get gbNotSubmitted;

  /// No description provided for @gbFormula.
  ///
  /// In zh, this message translates to:
  /// **'儲存格是公式（不覆蓋）'**
  String get gbFormula;

  /// No description provided for @gbUnknown.
  ///
  /// In zh, this message translates to:
  /// **'課程名單中沒有這個學號'**
  String get gbUnknown;

  /// No description provided for @gbAuditor.
  ///
  /// In zh, this message translates to:
  /// **'試聽生（不填）'**
  String get gbAuditor;

  /// No description provided for @gbNotInFile.
  ///
  /// In zh, this message translates to:
  /// **'課程學生不在檔案中'**
  String get gbNotInFile;

  /// No description provided for @gbConflictHelp.
  ///
  /// In zh, this message translates to:
  /// **'課程中有兩位以上學生使用這個學號，無法判斷成績屬於誰，因此整列不填。請到名單處理學號衝突後，再產生一次預檢報告。'**
  String get gbConflictHelp;

  /// No description provided for @gbOtherIssue.
  ///
  /// In zh, this message translates to:
  /// **'其他項目'**
  String get gbOtherIssue;

  /// No description provided for @gbSourceComponent.
  ///
  /// In zh, this message translates to:
  /// **'平時成績項目：{title}'**
  String gbSourceComponent(String title);

  /// No description provided for @gbSourceExam.
  ///
  /// In zh, this message translates to:
  /// **'考卷：{title}'**
  String gbSourceExam(String title);

  /// No description provided for @gbSourceHomework.
  ///
  /// In zh, this message translates to:
  /// **'作業：{title}'**
  String gbSourceHomework(String title);

  /// No description provided for @gbCellAt.
  ///
  /// In zh, this message translates to:
  /// **'位置 {cell}'**
  String gbCellAt(String cell);

  /// No description provided for @gbRow.
  ///
  /// In zh, this message translates to:
  /// **'第 {row} 列'**
  String gbRow(int row);

  /// No description provided for @gbChanges.
  ///
  /// In zh, this message translates to:
  /// **'將填入的內容（{count}）'**
  String gbChanges(int count);

  /// No description provided for @gbEmptyCell.
  ///
  /// In zh, this message translates to:
  /// **'空白'**
  String get gbEmptyCell;

  /// No description provided for @gbDownload.
  ///
  /// In zh, this message translates to:
  /// **'下載回填後的檔案'**
  String get gbDownload;

  /// No description provided for @layoutTitle.
  ///
  /// In zh, this message translates to:
  /// **'校務匯出格式'**
  String get layoutTitle;

  /// No description provided for @layoutSaved.
  ///
  /// In zh, this message translates to:
  /// **'已儲存匯出格式'**
  String get layoutSaved;

  /// No description provided for @layoutTextColumn.
  ///
  /// In zh, this message translates to:
  /// **'固定文字欄'**
  String get layoutTextColumn;

  /// No description provided for @layoutGoneColumn.
  ///
  /// In zh, this message translates to:
  /// **'已不存在的欄位（匯出為空白）'**
  String get layoutGoneColumn;

  /// No description provided for @layoutHeading.
  ///
  /// In zh, this message translates to:
  /// **'欄位標題'**
  String get layoutHeading;

  /// No description provided for @layoutTextValue.
  ///
  /// In zh, this message translates to:
  /// **'每一列填入的文字'**
  String get layoutTextValue;

  /// No description provided for @layoutRemoveColumn.
  ///
  /// In zh, this message translates to:
  /// **'移除欄位'**
  String get layoutRemoveColumn;

  /// No description provided for @layoutAddColumn.
  ///
  /// In zh, this message translates to:
  /// **'加入欄位'**
  String get layoutAddColumn;

  /// No description provided for @layoutEncoding.
  ///
  /// In zh, this message translates to:
  /// **'CSV 編碼'**
  String get layoutEncoding;

  /// No description provided for @layoutEncodingNote.
  ///
  /// In zh, this message translates to:
  /// **'只影響 CSV；xlsx 一律是 Unicode。'**
  String get layoutEncodingNote;

  /// No description provided for @layoutUtf8Bom.
  ///
  /// In zh, this message translates to:
  /// **'UTF-8（含 BOM，Excel 可直接開）'**
  String get layoutUtf8Bom;

  /// No description provided for @layoutUtf8.
  ///
  /// In zh, this message translates to:
  /// **'UTF-8（不含 BOM）'**
  String get layoutUtf8;

  /// No description provided for @layoutBig5.
  ///
  /// In zh, this message translates to:
  /// **'Big5（舊版校務系統）'**
  String get layoutBig5;

  /// No description provided for @layoutHeaderRow.
  ///
  /// In zh, this message translates to:
  /// **'輸出標題列'**
  String get layoutHeaderRow;

  /// No description provided for @layoutScope.
  ///
  /// In zh, this message translates to:
  /// **'儲存給'**
  String get layoutScope;

  /// No description provided for @layoutScopeMine.
  ///
  /// In zh, this message translates to:
  /// **'只有我'**
  String get layoutScopeMine;

  /// No description provided for @layoutScopeCourse.
  ///
  /// In zh, this message translates to:
  /// **'整門課的教學團隊'**
  String get layoutScopeCourse;

  /// No description provided for @layoutSave.
  ///
  /// In zh, this message translates to:
  /// **'儲存格式'**
  String get layoutSave;

  /// No description provided for @layoutExport.
  ///
  /// In zh, this message translates to:
  /// **'用這個格式匯出'**
  String get layoutExport;

  /// No description provided for @layoutUnencodable.
  ///
  /// In zh, this message translates to:
  /// **'Big5 無法表示這些字，檔案中以「?」代替：{chars}'**
  String layoutUnencodable(String chars);

  /// No description provided for @err_roster_errFrozen.
  ///
  /// In zh, this message translates to:
  /// **'正式名單已凍結。如需變更，請授課教師先解除凍結。'**
  String get err_roster_errFrozen;

  /// No description provided for @err_grades_errGradebookUnreadable.
  ///
  /// In zh, this message translates to:
  /// **'無法讀取此計分簿。請確認檔案為不含巨集的 .xlsx 檔，且大小未超過上限。'**
  String get err_grades_errGradebookUnreadable;

  /// No description provided for @err_grades_errReportStale.
  ///
  /// In zh, this message translates to:
  /// **'成績或名單在預檢之後有變動，請重新產生預檢報告'**
  String get err_grades_errReportStale;

  /// No description provided for @v_roster_validation_auditing.
  ///
  /// In zh, this message translates to:
  /// **'名單已凍結，僅能以試聽生身分加入'**
  String get v_roster_validation_auditing;

  /// No description provided for @v_exports_validation_column.
  ///
  /// In zh, this message translates to:
  /// **'不支援的欄位'**
  String get v_exports_validation_column;

  /// No description provided for @v_exports_validation_columnTitle.
  ///
  /// In zh, this message translates to:
  /// **'欄位標題過長'**
  String get v_exports_validation_columnTitle;

  /// No description provided for @v_exports_validation_columnValue.
  ///
  /// In zh, this message translates to:
  /// **'固定文字過長'**
  String get v_exports_validation_columnValue;

  /// No description provided for @v_exports_validation_noColumns.
  ///
  /// In zh, this message translates to:
  /// **'至少要有一個欄位'**
  String get v_exports_validation_noColumns;

  /// No description provided for @v_exports_validation_tooManyColumns.
  ///
  /// In zh, this message translates to:
  /// **'欄位數量超過上限'**
  String get v_exports_validation_tooManyColumns;

  /// No description provided for @v_exports_validation_encoding.
  ///
  /// In zh, this message translates to:
  /// **'不支援的編碼'**
  String get v_exports_validation_encoding;

  /// No description provided for @v_exports_validation_scope.
  ///
  /// In zh, this message translates to:
  /// **'請選擇儲存範圍'**
  String get v_exports_validation_scope;

  /// No description provided for @v_exports_validation_layoutUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'這種匯出不支援自訂格式'**
  String get v_exports_validation_layoutUnsupported;

  /// No description provided for @v_gradebook_validation_column.
  ///
  /// In zh, this message translates to:
  /// **'欄位代號不正確'**
  String get v_gradebook_validation_column;

  /// No description provided for @v_gradebook_validation_source.
  ///
  /// In zh, this message translates to:
  /// **'不支援的成績來源'**
  String get v_gradebook_validation_source;

  /// No description provided for @v_gradebook_validation_noFills.
  ///
  /// In zh, this message translates to:
  /// **'至少須填入一欄'**
  String get v_gradebook_validation_noFills;

  /// No description provided for @v_gradebook_validation_tooManyFills.
  ///
  /// In zh, this message translates to:
  /// **'一次最多填 20 欄'**
  String get v_gradebook_validation_tooManyFills;

  /// No description provided for @v_gradebook_validation_columnTwice.
  ///
  /// In zh, this message translates to:
  /// **'同一欄位不可重複填入'**
  String get v_gradebook_validation_columnTwice;

  /// No description provided for @v_gradebook_validation_idColumn.
  ///
  /// In zh, this message translates to:
  /// **'學號欄無法同時填入成績'**
  String get v_gradebook_validation_idColumn;

  /// No description provided for @v_gradebook_validation_file.
  ///
  /// In zh, this message translates to:
  /// **'請選擇 .xlsx 檔'**
  String get v_gradebook_validation_file;

  /// No description provided for @v_gradebook_validation_digest.
  ///
  /// In zh, this message translates to:
  /// **'請重新產生預檢報告'**
  String get v_gradebook_validation_digest;

  /// No description provided for @v_gradebook_validation_sheet.
  ///
  /// In zh, this message translates to:
  /// **'找不到這個工作表'**
  String get v_gradebook_validation_sheet;

  /// No description provided for @v_gradebook_validation_sourceGone.
  ///
  /// In zh, this message translates to:
  /// **'選擇的成績項目已不存在'**
  String get v_gradebook_validation_sourceGone;

  /// No description provided for @onboardingTitle.
  ///
  /// In zh, this message translates to:
  /// **'開課設定：三個步驟'**
  String get onboardingTitle;

  /// No description provided for @onboardingStepRoster.
  ///
  /// In zh, this message translates to:
  /// **'匯入名單'**
  String get onboardingStepRoster;

  /// No description provided for @onboardingStepRosterHint.
  ///
  /// In zh, this message translates to:
  /// **'在課程的「學生與成績」開啟「學生名單」，匯入檔案或貼上名單。'**
  String get onboardingStepRosterHint;

  /// No description provided for @onboardingStepClass.
  ///
  /// In zh, this message translates to:
  /// **'開第一堂課'**
  String get onboardingStepClass;

  /// No description provided for @onboardingStepClassHint.
  ///
  /// In zh, this message translates to:
  /// **'於「上課」開始點名或快問快答，或先於「評量」新增題目。'**
  String get onboardingStepClassHint;

  /// No description provided for @onboardingStepExport.
  ///
  /// In zh, this message translates to:
  /// **'匯出成績'**
  String get onboardingStepExport;

  /// No description provided for @onboardingStepExportHint.
  ///
  /// In zh, this message translates to:
  /// **'在「學生與成績」開啟「匯出」，下載 CSV 或 Excel。'**
  String get onboardingStepExportHint;

  /// No description provided for @onboardingGo.
  ///
  /// In zh, this message translates to:
  /// **'前往'**
  String get onboardingGo;

  /// No description provided for @onboardingHide.
  ///
  /// In zh, this message translates to:
  /// **'關閉引導'**
  String get onboardingHide;

  /// No description provided for @onboardingShow.
  ///
  /// In zh, this message translates to:
  /// **'開課引導'**
  String get onboardingShow;

  /// No description provided for @sampleCreate.
  ///
  /// In zh, this message translates to:
  /// **'建立範例課程'**
  String get sampleCreate;

  /// No description provided for @sampleCreateHint.
  ///
  /// In zh, this message translates to:
  /// **'範例課程不含學生資料，檢視後可直接刪除。'**
  String get sampleCreateHint;

  /// No description provided for @sampleBanner.
  ///
  /// In zh, this message translates to:
  /// **'此為範例課程，不含學生資料。'**
  String get sampleBanner;

  /// No description provided for @sampleDelete.
  ///
  /// In zh, this message translates to:
  /// **'刪除範例'**
  String get sampleDelete;

  /// No description provided for @sampleDeleteConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'刪除範例課程？'**
  String get sampleDeleteConfirmTitle;

  /// No description provided for @sampleDeleteConfirm.
  ///
  /// In zh, this message translates to:
  /// **'範例課程的點名、題目與考卷將一併刪除，且無法復原。刪除後可重新建立範例課程。'**
  String get sampleDeleteConfirm;

  /// No description provided for @sampleDeleted.
  ///
  /// In zh, this message translates to:
  /// **'已刪除範例課程'**
  String get sampleDeleted;

  /// No description provided for @faqTitle.
  ///
  /// In zh, this message translates to:
  /// **'教師常見問題'**
  String get faqTitle;

  /// No description provided for @faqJoinQ.
  ///
  /// In zh, this message translates to:
  /// **'學生如何加入課程？'**
  String get faqJoinQ;

  /// No description provided for @faqJoinA.
  ///
  /// In zh, this message translates to:
  /// **'在課程中點選「邀請學生」，將加課碼提供給學生；或在「學生與成績」的「學生名單」匯入名單。匯入名單不會寄信，請通知學生以名單上的 Email 登入。邀請 90 天內有效，課程持續上課時會自動展延。'**
  String get faqJoinA;

  /// No description provided for @faqZuvioQ.
  ///
  /// In zh, this message translates to:
  /// **'可以匯入 Zuvio 的資料嗎？'**
  String get faqZuvioQ;

  /// No description provided for @faqZuvioA.
  ///
  /// In zh, this message translates to:
  /// **'可以匯入題目。在 Zuvio 的各題點選「更多」→「下載數據」，再於「評量」的「題庫」使用匯入功能，一次選取所有檔案；支援單選、多選與問答，匯入前請檢查正確答案。名單可在網頁版以 Excel、CSV 或 Zuvio 的出缺席檔匯入，也可直接貼上。過去的作答與出席紀錄無法匯入，請在 Zuvio 停止服務前自行下載保存。'**
  String get faqZuvioA;

  /// No description provided for @faqAppQ.
  ///
  /// In zh, this message translates to:
  /// **'學生是否需要安裝 App？'**
  String get faqAppQ;

  /// No description provided for @faqAppA.
  ///
  /// In zh, this message translates to:
  /// **'不需要，使用手機瀏覽器即可簽到與作答。'**
  String get faqAppA;

  /// No description provided for @faqProxyQ.
  ///
  /// In zh, this message translates to:
  /// **'如何降低代為簽到的情形？'**
  String get faqProxyQ;

  /// No description provided for @faqProxyA.
  ///
  /// In zh, this message translates to:
  /// **'快速點名可要求輸入每 10 秒更新的點名碼，或改用 GPS 點名，將簽到位置限制在教室附近。上述方式可提高代簽難度，但無法完全防止。'**
  String get faqProxyA;

  /// No description provided for @faqGpsQ.
  ///
  /// In zh, this message translates to:
  /// **'學生的定位資料會保存多久？'**
  String get faqGpsQ;

  /// No description provided for @faqGpsA.
  ///
  /// In zh, this message translates to:
  /// **'每次點名結束滿 30 天後清除該次的座標，出席結果會保留。'**
  String get faqGpsA;

  /// No description provided for @faqExportQ.
  ///
  /// In zh, this message translates to:
  /// **'如何匯出成績？'**
  String get faqExportQ;

  /// No description provided for @faqExportA.
  ///
  /// In zh, this message translates to:
  /// **'在課程的「學生與成績」開啟「匯出」，可以匯出出缺席、成績總表、作答結果與平時成績；考卷成績在該考卷的統計頁匯出。格式為 CSV 或 Excel，匯出檔保留 7 天。'**
  String get faqExportA;

  /// No description provided for @faqDeleteQ.
  ///
  /// In zh, this message translates to:
  /// **'刪除課程後，資料是否會保留？'**
  String get faqDeleteQ;

  /// No description provided for @faqDeleteA.
  ///
  /// In zh, this message translates to:
  /// **'主授教師可在課程「設定」中刪除課程，刪除後無法復原。課程將不再顯示，但學生的作答、成績、出席紀錄與上傳的檔案仍會保留於系統中。UniCou 目前不提供永久刪除這些資料的功能。'**
  String get faqDeleteA;

  /// No description provided for @faqContactTitle.
  ///
  /// In zh, this message translates to:
  /// **'聯絡客服'**
  String get faqContactTitle;

  /// No description provided for @faqContactNone.
  ///
  /// In zh, this message translates to:
  /// **'本服務尚未提供客服聯絡信箱，請聯絡學校或單位管理者。'**
  String get faqContactNone;

  /// No description provided for @dataBadge.
  ///
  /// In zh, this message translates to:
  /// **'不使用第三方 AI 模型'**
  String get dataBadge;

  /// No description provided for @dataDialogTitle.
  ///
  /// In zh, this message translates to:
  /// **'學生資料處理方式'**
  String get dataDialogTitle;

  /// No description provided for @dataDialogNoAi.
  ///
  /// In zh, this message translates to:
  /// **'UniCou 不會將作答、名單與成績傳送至任何 AI 模型服務。僅當使用者自行連接 AI 工具時，資料才會傳送至該工具；教師連接並勾選後，可能包含學生的姓名、學號、作答與成績。'**
  String get dataDialogNoAi;

  /// No description provided for @dataDialogHosting.
  ///
  /// In zh, this message translates to:
  /// **'帳號、名單、作答與成績等文字資料存放在 Neon 代管的資料庫，資料中心在台灣境外。上傳的檔案與進行中的課堂資料存放在 Cloudflare，可能在台灣境內或境外。登入由 CycleUni 帳號處理；登入、推播與錯誤回報等功能可能用到 Google、Apple、Sentry 等第三方服務。'**
  String get dataDialogHosting;

  /// No description provided for @dataDialogAnalytics.
  ///
  /// In zh, this message translates to:
  /// **'本站另外使用網站分析服務（{names}），它會收到使用紀錄，處理方式依該服務的條款。'**
  String dataDialogAnalytics(String names);

  /// No description provided for @dataDialogPack.
  ///
  /// In zh, this message translates to:
  /// **'完整的服務清單與保存期限，請向學校的系統管理者索取資料審查包。'**
  String get dataDialogPack;

  /// No description provided for @dataDialogClose.
  ///
  /// In zh, this message translates to:
  /// **'關閉'**
  String get dataDialogClose;

  /// No description provided for @err_courses_errNotSample.
  ///
  /// In zh, this message translates to:
  /// **'這不是範例課程'**
  String get err_courses_errNotSample;

  /// No description provided for @err_courses_errSampleHasMembers.
  ///
  /// In zh, this message translates to:
  /// **'範例課程裡已經有其他成員，請改用課程設定中的「刪除課程」'**
  String get err_courses_errSampleHasMembers;

  /// No description provided for @legalHelp.
  ///
  /// In zh, this message translates to:
  /// **'文件無法開啟時，請寄送電子郵件至 {email}。'**
  String legalHelp(String email);

  /// No description provided for @legalHelpNoContact.
  ///
  /// In zh, this message translates to:
  /// **'文件無法開啟時，請向提供本服務的學校或單位反映。'**
  String get legalHelpNoContact;

  /// No description provided for @legalUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'此文件目前無法開啟，請稍後再試，或聯絡管理者。'**
  String get legalUnavailable;

  /// No description provided for @outboxExamWaiting.
  ///
  /// In zh, this message translates to:
  /// **'待送出：答案已儲存於此裝置，恢復連線後將自動送出。於考試結束後送達者，可能不予計分。'**
  String get outboxExamWaiting;

  /// No description provided for @outboxAnswerWaiting.
  ///
  /// In zh, this message translates to:
  /// **'待送出：答案已儲存於此裝置，恢復連線後將自動送出。於作答時間結束後送達者，可能不予計分。'**
  String get outboxAnswerWaiting;

  /// No description provided for @outboxCheckInWaiting.
  ///
  /// In zh, this message translates to:
  /// **'待送出：簽到尚未完成，恢復連線後將自動重新送出。以伺服器接收時間判定，可能記錄為遲到或缺席。'**
  String get outboxCheckInWaiting;

  /// No description provided for @outboxSending.
  ///
  /// In zh, this message translates to:
  /// **'送出中…'**
  String get outboxSending;

  /// No description provided for @outboxExamDelivered.
  ///
  /// In zh, this message translates to:
  /// **'交卷完成'**
  String get outboxExamDelivered;

  /// No description provided for @outboxAnswerDelivered.
  ///
  /// In zh, this message translates to:
  /// **'答案已送出'**
  String get outboxAnswerDelivered;

  /// No description provided for @outboxCheckInDelivered.
  ///
  /// In zh, this message translates to:
  /// **'簽到完成'**
  String get outboxCheckInDelivered;

  /// No description provided for @outboxExamRefused.
  ///
  /// In zh, this message translates to:
  /// **'交卷失敗：{reason}。伺服器未收到此考卷，請聯絡教師。'**
  String outboxExamRefused(String reason);

  /// No description provided for @outboxAnswerRefused.
  ///
  /// In zh, this message translates to:
  /// **'答案送出失敗：{reason}。請聯絡教師確認。'**
  String outboxAnswerRefused(String reason);

  /// No description provided for @outboxCheckInRefused.
  ///
  /// In zh, this message translates to:
  /// **'簽到失敗：{reason}。如有需要，請聯絡教師。'**
  String outboxCheckInRefused(String reason);

  /// No description provided for @outboxUnverified.
  ///
  /// In zh, this message translates to:
  /// **'無法確認是否已送達：{reason}。請向教師確認。'**
  String outboxUnverified(String reason);

  /// No description provided for @outboxExamReopened.
  ///
  /// In zh, this message translates to:
  /// **'考試已重新開放，先前待送出的交卷未自動送出。請確認答案後再交卷。'**
  String get outboxExamReopened;

  /// No description provided for @outboxReset.
  ///
  /// In zh, this message translates to:
  /// **'教師已重設這個題目，先前待送出的作答不會再送出。'**
  String get outboxReset;

  /// No description provided for @outboxCodeExpiredReason.
  ///
  /// In zh, this message translates to:
  /// **'點名碼於送達前已過期'**
  String get outboxCodeExpiredReason;

  /// No description provided for @outboxPeerWaiting.
  ///
  /// In zh, this message translates to:
  /// **'待送出：評分已儲存於此裝置，連線恢復後自動送出。於作答時間結束後送達者，可能不予計入。'**
  String get outboxPeerWaiting;

  /// No description provided for @outboxPeerDelivered.
  ///
  /// In zh, this message translates to:
  /// **'評分已送達'**
  String get outboxPeerDelivered;

  /// No description provided for @outboxPeerRefused.
  ///
  /// In zh, this message translates to:
  /// **'評分送出失敗：{reason}。請聯絡教師。'**
  String outboxPeerRefused(String reason);

  /// No description provided for @outboxRetryNow.
  ///
  /// In zh, this message translates to:
  /// **'立即重送'**
  String get outboxRetryNow;

  /// No description provided for @outboxDismiss.
  ///
  /// In zh, this message translates to:
  /// **'關閉'**
  String get outboxDismiss;

  /// No description provided for @learnSure.
  ///
  /// In zh, this message translates to:
  /// **'有把握'**
  String get learnSure;

  /// No description provided for @learnUnsure.
  ///
  /// In zh, this message translates to:
  /// **'不確定'**
  String get learnUnsure;

  /// No description provided for @learnGuess.
  ///
  /// In zh, this message translates to:
  /// **'猜測'**
  String get learnGuess;

  /// No description provided for @learnConfidenceAsk.
  ///
  /// In zh, this message translates to:
  /// **'請選擇把握程度'**
  String get learnConfidenceAsk;

  /// No description provided for @learnDiscussTitle.
  ///
  /// In zh, this message translates to:
  /// **'與鄰座同學討論'**
  String get learnDiscussTitle;

  /// No description provided for @learnDiscussHint.
  ///
  /// In zh, this message translates to:
  /// **'請說明選擇此答案的理由。倒數結束後可進行第二輪投票。'**
  String get learnDiscussHint;

  /// No description provided for @learnRevoteHint.
  ///
  /// In zh, this message translates to:
  /// **'第二輪投票：可修改或維持原答案，並重新送出'**
  String get learnRevoteHint;

  /// No description provided for @learnSubmitSecond.
  ///
  /// In zh, this message translates to:
  /// **'送出第二輪答案'**
  String get learnSubmitSecond;

  /// No description provided for @learnRevoteOpen.
  ///
  /// In zh, this message translates to:
  /// **'第二輪投票中'**
  String get learnRevoteOpen;

  /// No description provided for @learnYouSaid.
  ///
  /// In zh, this message translates to:
  /// **'你選擇的把握度：{level}'**
  String learnYouSaid(String level);

  /// No description provided for @learnNoteSureRight.
  ///
  /// In zh, this message translates to:
  /// **'把握度高，且答對。'**
  String get learnNoteSureRight;

  /// No description provided for @learnNoteSureWrong.
  ///
  /// In zh, this message translates to:
  /// **'本題把握度高但答錯。請比較正確答案與原先的想法，並於隔日再次複習。'**
  String get learnNoteSureWrong;

  /// No description provided for @learnNoteUnsureRight.
  ///
  /// In zh, this message translates to:
  /// **'本題答對，但把握度較低。建議數日後再次複習。'**
  String get learnNoteUnsureRight;

  /// No description provided for @learnNoteUnsureWrong.
  ///
  /// In zh, this message translates to:
  /// **'本題尚未掌握，請查看正確答案。'**
  String get learnNoteUnsureWrong;

  /// No description provided for @learnMine.
  ///
  /// In zh, this message translates to:
  /// **'我的把握度紀錄'**
  String get learnMine;

  /// No description provided for @learnClassTitle.
  ///
  /// In zh, this message translates to:
  /// **'全班把握度校準'**
  String get learnClassTitle;

  /// No description provided for @learnHistoryOff.
  ///
  /// In zh, this message translates to:
  /// **'這門課不開放回顧過去的作答。'**
  String get learnHistoryOff;

  /// No description provided for @learnNoData.
  ///
  /// In zh, this message translates to:
  /// **'尚無附把握度的作答紀錄。僅計入已結束且已公布答案的題目。'**
  String get learnNoData;

  /// No description provided for @learnTooFew.
  ///
  /// In zh, this message translates to:
  /// **'作答紀錄不足，尚無法顯示趨勢。'**
  String get learnTooFew;

  /// No description provided for @learnLevelRight.
  ///
  /// In zh, this message translates to:
  /// **'選「{level}」時答對 {percent}%（{count} 次）'**
  String learnLevelRight(String level, int percent, int count);

  /// No description provided for @learnOverconfidentTitle.
  ///
  /// In zh, this message translates to:
  /// **'把握度高但答錯的概念'**
  String get learnOverconfidentTitle;

  /// No description provided for @learnOverconfidentNone.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有符合的題目。'**
  String get learnOverconfidentNone;

  /// No description provided for @learnSureWrongShare.
  ///
  /// In zh, this message translates to:
  /// **'{percent}% 有把握但答錯'**
  String learnSureWrongShare(int percent);

  /// No description provided for @learnReviewTitle.
  ///
  /// In zh, this message translates to:
  /// **'建議複習'**
  String get learnReviewTitle;

  /// No description provided for @learnReviewSureWrong.
  ///
  /// In zh, this message translates to:
  /// **'把握度高但答錯'**
  String get learnReviewSureWrong;

  /// No description provided for @learnReviewUnsureRight.
  ///
  /// In zh, this message translates to:
  /// **'答對但把握度低'**
  String get learnReviewUnsureRight;

  /// No description provided for @learnReviewDue.
  ///
  /// In zh, this message translates to:
  /// **'建議 {date} 起複習'**
  String learnReviewDue(String date);

  /// No description provided for @learnPanelTitle.
  ///
  /// In zh, this message translates to:
  /// **'同儕教學'**
  String get learnPanelTitle;

  /// No description provided for @learnCollect.
  ///
  /// In zh, this message translates to:
  /// **'收集把握度'**
  String get learnCollect;

  /// No description provided for @learnTransferLink.
  ///
  /// In zh, this message translates to:
  /// **'連結同概念變式題'**
  String get learnTransferLink;

  /// No description provided for @learnTransferLinked.
  ///
  /// In zh, this message translates to:
  /// **'變式題：{title}'**
  String learnTransferLinked(String title);

  /// No description provided for @learnTransferRemove.
  ///
  /// In zh, this message translates to:
  /// **'取消連結'**
  String get learnTransferRemove;

  /// No description provided for @learnTransferPick.
  ///
  /// In zh, this message translates to:
  /// **'選擇同概念的題目'**
  String get learnTransferPick;

  /// No description provided for @learnTransferNone.
  ///
  /// In zh, this message translates to:
  /// **'沒有可用的題目。請先在題庫建立一題可開放作答的選擇題。'**
  String get learnTransferNone;

  /// No description provided for @learnTransferMixed.
  ///
  /// In zh, this message translates to:
  /// **'兩題的匿名設定不同，無法比較。'**
  String get learnTransferMixed;

  /// No description provided for @learnStartDiscussion.
  ///
  /// In zh, this message translates to:
  /// **'開始討論，之後進行第二輪投票'**
  String get learnStartDiscussion;

  /// No description provided for @learnMinutes.
  ///
  /// In zh, this message translates to:
  /// **'{minutes} 分鐘'**
  String learnMinutes(int minutes);

  /// No description provided for @learnDiscussing.
  ///
  /// In zh, this message translates to:
  /// **'討論中'**
  String get learnDiscussing;

  /// No description provided for @learnEndDiscussion.
  ///
  /// In zh, this message translates to:
  /// **'提前開放第二輪'**
  String get learnEndDiscussion;

  /// No description provided for @learnRevoted.
  ///
  /// In zh, this message translates to:
  /// **'第二輪進行中：{count} 人已投票'**
  String learnRevoted(int count);

  /// No description provided for @learnPushAndEnd.
  ///
  /// In zh, this message translates to:
  /// **'結束本題（不公布正確答案）並開放變式題作答'**
  String get learnPushAndEnd;

  /// No description provided for @learnPush.
  ///
  /// In zh, this message translates to:
  /// **'開放變式題作答'**
  String get learnPush;

  /// No description provided for @learnSuppressed.
  ///
  /// In zh, this message translates to:
  /// **'匿名作答人數不足，暫不顯示細部統計。'**
  String get learnSuppressed;

  /// No description provided for @learnVerdictUnderstood.
  ///
  /// In zh, this message translates to:
  /// **'全班多數已理解，可進行下一題'**
  String get learnVerdictUnderstood;

  /// No description provided for @learnVerdictDiscuss.
  ///
  /// In zh, this message translates to:
  /// **'答對率低於 70%：建議討論後重新投票'**
  String get learnVerdictDiscuss;

  /// No description provided for @learnVerdictAfter.
  ///
  /// In zh, this message translates to:
  /// **'討論後已理解'**
  String get learnVerdictAfter;

  /// No description provided for @learnVerdictNot.
  ///
  /// In zh, this message translates to:
  /// **'討論後仍未理解：建議重新講解'**
  String get learnVerdictNot;

  /// No description provided for @learnVerdictFew.
  ///
  /// In zh, this message translates to:
  /// **'作答人數不足，無法判斷'**
  String get learnVerdictFew;

  /// No description provided for @learnRoundsHeader.
  ///
  /// In zh, this message translates to:
  /// **'第一輪 → 第二輪'**
  String get learnRoundsHeader;

  /// No description provided for @learnTransitions.
  ///
  /// In zh, this message translates to:
  /// **'答錯改為答對 {gained} 人、答對改為答錯 {lost} 人、維持答對 {kept} 人、維持答錯 {stuck} 人'**
  String learnTransitions(int gained, int lost, int kept, int stuck);

  /// No description provided for @learnQuadrants.
  ///
  /// In zh, this message translates to:
  /// **'把握度高但答錯 {sureWrong}（優先講解）· 把握度高且答對 {sureRight} · 把握度低但答對 {unsureRight} · 把握度低且答錯 {unsureWrong}'**
  String learnQuadrants(int sureWrong, int sureRight, int unsureRight, int unsureWrong);

  /// No description provided for @learnTransferMatched.
  ///
  /// In zh, this message translates to:
  /// **'同一批 {count} 人'**
  String learnTransferMatched(int count);

  /// No description provided for @learnStageFirst.
  ///
  /// In zh, this message translates to:
  /// **'第一輪答對 {percent}%'**
  String learnStageFirst(int percent);

  /// No description provided for @learnStageSecond.
  ///
  /// In zh, this message translates to:
  /// **'第二輪 {percent}%'**
  String learnStageSecond(int percent);

  /// No description provided for @learnStageTransfer.
  ///
  /// In zh, this message translates to:
  /// **'變式題 {percent}%'**
  String learnStageTransfer(int percent);

  /// No description provided for @learnConformity.
  ///
  /// In zh, this message translates to:
  /// **'從眾風險：第二輪答對的 {base} 人中，有 {wrong} 人在變式題答錯'**
  String learnConformity(int wrong, int base);

  /// No description provided for @err_live_errDiscussing.
  ///
  /// In zh, this message translates to:
  /// **'討論進行中，請於第二輪開放後作答'**
  String get err_live_errDiscussing;

  /// No description provided for @err_learning_errNotSupported.
  ///
  /// In zh, this message translates to:
  /// **'僅個人作答的單一選擇題可使用此功能'**
  String get err_learning_errNotSupported;

  /// No description provided for @err_learning_errRevealed.
  ///
  /// In zh, this message translates to:
  /// **'答案已公布，無法開始第二輪'**
  String get err_learning_errRevealed;

  /// No description provided for @err_learning_errNoDiscussion.
  ///
  /// In zh, this message translates to:
  /// **'此題尚未開始討論'**
  String get err_learning_errNoDiscussion;

  /// No description provided for @err_learning_errNoTransfer.
  ///
  /// In zh, this message translates to:
  /// **'尚未連結變式題'**
  String get err_learning_errNoTransfer;

  /// No description provided for @err_learning_errTransferNotReady.
  ///
  /// In zh, this message translates to:
  /// **'變式題曾開放作答。請先清除其紀錄，或連結其他題目。'**
  String get err_learning_errTransferNotReady;

  /// No description provided for @v_learning_validation_confidence.
  ///
  /// In zh, this message translates to:
  /// **'請選擇把握程度'**
  String get v_learning_validation_confidence;

  /// No description provided for @v_learning_validation_confidenceFlag.
  ///
  /// In zh, this message translates to:
  /// **'把握度設定不正確'**
  String get v_learning_validation_confidenceFlag;

  /// No description provided for @v_learning_validation_action.
  ///
  /// In zh, this message translates to:
  /// **'操作不正確'**
  String get v_learning_validation_action;

  /// No description provided for @v_learning_validation_discussionSec.
  ///
  /// In zh, this message translates to:
  /// **'討論時間須介於 10 秒至 15 分鐘'**
  String get v_learning_validation_discussionSec;

  /// No description provided for @v_learning_validation_transferNotUsable.
  ///
  /// In zh, this message translates to:
  /// **'請選擇同一課程中另一題個人作答的選擇題'**
  String get v_learning_validation_transferNotUsable;

  /// No description provided for @v_learning_validation_transferNeedsKey.
  ///
  /// In zh, this message translates to:
  /// **'兩題皆須先設定正確答案'**
  String get v_learning_validation_transferNeedsKey;

  /// No description provided for @v_learning_validation_transferAnonymity.
  ///
  /// In zh, this message translates to:
  /// **'兩題的匿名設定必須相同'**
  String get v_learning_validation_transferAnonymity;

  /// No description provided for @remoteTitle.
  ///
  /// In zh, this message translates to:
  /// **'投影遙控器'**
  String get remoteTitle;

  /// No description provided for @remoteEntry.
  ///
  /// In zh, this message translates to:
  /// **'手機遙控投影'**
  String get remoteEntry;

  /// No description provided for @remoteScreenOn.
  ///
  /// In zh, this message translates to:
  /// **'投影畫面已連線'**
  String get remoteScreenOn;

  /// No description provided for @remoteScreenOff.
  ///
  /// In zh, this message translates to:
  /// **'未偵測到投影畫面。請在教室電腦以相同帳號開啟投影。'**
  String get remoteScreenOff;

  /// No description provided for @remoteOpen.
  ///
  /// In zh, this message translates to:
  /// **'開放作答'**
  String get remoteOpen;

  /// No description provided for @remoteReopen.
  ///
  /// In zh, this message translates to:
  /// **'重新開放'**
  String get remoteReopen;

  /// No description provided for @remoteReveal.
  ///
  /// In zh, this message translates to:
  /// **'公布答案'**
  String get remoteReveal;

  /// No description provided for @remoteRevealed.
  ///
  /// In zh, this message translates to:
  /// **'答案已公布'**
  String get remoteRevealed;

  /// No description provided for @remoteNext.
  ///
  /// In zh, this message translates to:
  /// **'下一題'**
  String get remoteNext;

  /// No description provided for @remoteUpNext.
  ///
  /// In zh, this message translates to:
  /// **'已備妥的題目（點選後投影至螢幕，不會開放作答）'**
  String get remoteUpNext;

  /// No description provided for @remoteNothing.
  ///
  /// In zh, this message translates to:
  /// **'尚無已備妥的題目。請先於「評量」的「題庫」新增題目，或於「課堂互動」使用快問快答。'**
  String get remoteNothing;

  /// No description provided for @remoteConsoleOnly.
  ///
  /// In zh, this message translates to:
  /// **'考試與互評請於作答畫面操作。'**
  String get remoteConsoleOnly;

  /// No description provided for @remoteHeldTitle.
  ///
  /// In zh, this message translates to:
  /// **'下一題已就緒'**
  String get remoteHeldTitle;

  /// No description provided for @remoteHeldHint.
  ///
  /// In zh, this message translates to:
  /// **'教師開放作答後，題目將顯示於此'**
  String get remoteHeldHint;

  /// No description provided for @qrCodeExpired.
  ///
  /// In zh, this message translates to:
  /// **'QR code 中的點名碼已過期。請重新掃描，或輸入投影畫面目前顯示的點名碼。'**
  String get qrCodeExpired;

  /// No description provided for @slidesEntry.
  ///
  /// In zh, this message translates to:
  /// **'投影片提問'**
  String get slidesEntry;

  /// No description provided for @slidesTitle.
  ///
  /// In zh, this message translates to:
  /// **'投影片提問'**
  String get slidesTitle;

  /// No description provided for @slidesIntro.
  ///
  /// In zh, this message translates to:
  /// **'上傳講義 PDF，投影至任一頁時，即可在該頁直接出題。'**
  String get slidesIntro;

  /// No description provided for @slidesRights.
  ///
  /// In zh, this message translates to:
  /// **'我確認有權在課堂上使用這份教材'**
  String get slidesRights;

  /// No description provided for @slidesUpload.
  ///
  /// In zh, this message translates to:
  /// **'上傳 PDF'**
  String get slidesUpload;

  /// No description provided for @slidesLimits.
  ///
  /// In zh, this message translates to:
  /// **'僅支援 PDF，上限 20 MB、50 頁。檔案會在瀏覽器中轉換為圖片，不會上傳原始 PDF。'**
  String get slidesLimits;

  /// No description provided for @slidesWebOnly.
  ///
  /// In zh, this message translates to:
  /// **'上傳 PDF 請在電腦瀏覽器開啟網頁版。已上傳的投影片可以直接投影。'**
  String get slidesWebOnly;

  /// No description provided for @slidesConverting.
  ///
  /// In zh, this message translates to:
  /// **'轉換頁面中 {done}／{total}'**
  String slidesConverting(int done, int total);

  /// No description provided for @slidesUploading.
  ///
  /// In zh, this message translates to:
  /// **'上傳中 {done}／{total}'**
  String slidesUploading(int done, int total);

  /// No description provided for @slidesTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'PDF 超過 20 MB'**
  String get slidesTooLarge;

  /// No description provided for @slidesTooManyPages.
  ///
  /// In zh, this message translates to:
  /// **'PDF 超過 50 頁'**
  String get slidesTooManyPages;

  /// No description provided for @slidesPageTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'部分頁面的圖片過大，無法壓縮至上限以內'**
  String get slidesPageTooLarge;

  /// No description provided for @slidesBadPdf.
  ///
  /// In zh, this message translates to:
  /// **'無法讀取此 PDF（可能已加密或損毀）。請確認檔案後重新上傳。'**
  String get slidesBadPdf;

  /// No description provided for @slidesEmpty.
  ///
  /// In zh, this message translates to:
  /// **'這門課尚無投影片'**
  String get slidesEmpty;

  /// No description provided for @slidesDeckInfo.
  ///
  /// In zh, this message translates to:
  /// **'{pages} 頁・{size} MB'**
  String slidesDeckInfo(int pages, String size);

  /// No description provided for @slidesIncomplete.
  ///
  /// In zh, this message translates to:
  /// **'上傳未完成，請刪除此投影片後重新上傳。'**
  String get slidesIncomplete;

  /// No description provided for @slidesPresent.
  ///
  /// In zh, this message translates to:
  /// **'投影'**
  String get slidesPresent;

  /// No description provided for @slidesDelete.
  ///
  /// In zh, this message translates to:
  /// **'刪除'**
  String get slidesDelete;

  /// No description provided for @slidesDeleteTitle.
  ///
  /// In zh, this message translates to:
  /// **'刪除「{title}」？'**
  String slidesDeleteTitle(String title);

  /// No description provided for @slidesDeleteMessage.
  ///
  /// In zh, this message translates to:
  /// **'頁面圖片將立即刪除且無法復原。已建立的題目與作答紀錄仍保留於題庫。'**
  String get slidesDeleteMessage;

  /// No description provided for @liveSlidePicture.
  ///
  /// In zh, this message translates to:
  /// **'這一題的投影片'**
  String get liveSlidePicture;

  /// No description provided for @slidesUsage.
  ///
  /// In zh, this message translates to:
  /// **'這門課已用 {used} MB，上限 {quota} MB'**
  String slidesUsage(String used, String quota);

  /// No description provided for @slidesRetention.
  ///
  /// In zh, this message translates to:
  /// **'學期結束後，請刪除不再使用的投影片。'**
  String get slidesRetention;

  /// No description provided for @slidesPageOf.
  ///
  /// In zh, this message translates to:
  /// **'第 {page} 頁／共 {total} 頁'**
  String slidesPageOf(int page, int total);

  /// No description provided for @slidesPrev.
  ///
  /// In zh, this message translates to:
  /// **'上一頁'**
  String get slidesPrev;

  /// No description provided for @slidesNext.
  ///
  /// In zh, this message translates to:
  /// **'下一頁'**
  String get slidesNext;

  /// No description provided for @slidesAskSingle.
  ///
  /// In zh, this message translates to:
  /// **'出單選題'**
  String get slidesAskSingle;

  /// No description provided for @slidesAskMulti.
  ///
  /// In zh, this message translates to:
  /// **'出多選題'**
  String get slidesAskMulti;

  /// No description provided for @slidesAskText.
  ///
  /// In zh, this message translates to:
  /// **'出問答題'**
  String get slidesAskText;

  /// No description provided for @slidesResults.
  ///
  /// In zh, this message translates to:
  /// **'檢視結果'**
  String get slidesResults;

  /// No description provided for @slidesBadPage.
  ///
  /// In zh, this message translates to:
  /// **'這一頁無法顯示'**
  String get slidesBadPage;

  /// No description provided for @err_slides_errQuota.
  ///
  /// In zh, this message translates to:
  /// **'這門課的投影片空間已滿，請先刪除舊的投影片'**
  String get err_slides_errQuota;

  /// No description provided for @v_slides_validation_titleRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入標題'**
  String get v_slides_validation_titleRequired;

  /// No description provided for @v_slides_validation_titleTooLong.
  ///
  /// In zh, this message translates to:
  /// **'標題過長'**
  String get v_slides_validation_titleTooLong;

  /// No description provided for @v_slides_validation_rightsRequired.
  ///
  /// In zh, this message translates to:
  /// **'請先確認有權使用這份教材'**
  String get v_slides_validation_rightsRequired;

  /// No description provided for @v_slides_validation_pageType.
  ///
  /// In zh, this message translates to:
  /// **'頁面圖片格式不正確'**
  String get v_slides_validation_pageType;

  /// No description provided for @v_slides_validation_pageTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'頁面圖片過大'**
  String get v_slides_validation_pageTooLarge;

  /// No description provided for @v_slides_validation_noPages.
  ///
  /// In zh, this message translates to:
  /// **'PDF 沒有任何頁面'**
  String get v_slides_validation_noPages;

  /// No description provided for @v_slides_validation_tooManyPages.
  ///
  /// In zh, this message translates to:
  /// **'超過 50 頁'**
  String get v_slides_validation_tooManyPages;

  /// No description provided for @joinLinkCopy.
  ///
  /// In zh, this message translates to:
  /// **'複製邀請連結'**
  String get joinLinkCopy;

  /// No description provided for @joinLinkCopied.
  ///
  /// In zh, this message translates to:
  /// **'已複製邀請連結。學生開啟連結即可加入課程。'**
  String get joinLinkCopied;

  /// No description provided for @studyTitle.
  ///
  /// In zh, this message translates to:
  /// **'錯題複習'**
  String get studyTitle;

  /// No description provided for @studyFolded.
  ///
  /// In zh, this message translates to:
  /// **'錯題複習（{count}）'**
  String studyFolded(int count);

  /// No description provided for @studyEmpty.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有需要複習的題目。答案公布後，答錯或把握度低的題目將顯示於此。'**
  String get studyEmpty;

  /// No description provided for @studyDueCount.
  ///
  /// In zh, this message translates to:
  /// **'今天有 {count} 題要複習'**
  String studyDueCount(int count);

  /// No description provided for @studyCounts.
  ///
  /// In zh, this message translates to:
  /// **'之後排定 {scheduled} 題 · 已熟練 {learned} 題'**
  String studyCounts(int scheduled, int learned);

  /// No description provided for @studyTodayTitle.
  ///
  /// In zh, this message translates to:
  /// **'今日複習'**
  String get studyTodayTitle;

  /// No description provided for @studyDueNone.
  ///
  /// In zh, this message translates to:
  /// **'今天沒有需要複習的題目'**
  String get studyDueNone;

  /// No description provided for @studyReminderSection.
  ///
  /// In zh, this message translates to:
  /// **'提醒'**
  String get studyReminderSection;

  /// No description provided for @studyStart.
  ///
  /// In zh, this message translates to:
  /// **'開始複習'**
  String get studyStart;

  /// No description provided for @studyPickAll.
  ///
  /// In zh, this message translates to:
  /// **'可複選'**
  String get studyPickAll;

  /// No description provided for @studyCheck.
  ///
  /// In zh, this message translates to:
  /// **'核對答案'**
  String get studyCheck;

  /// No description provided for @studyNext.
  ///
  /// In zh, this message translates to:
  /// **'下一題'**
  String get studyNext;

  /// No description provided for @studyRight.
  ///
  /// In zh, this message translates to:
  /// **'答對'**
  String get studyRight;

  /// No description provided for @studyWrong.
  ///
  /// In zh, this message translates to:
  /// **'答錯'**
  String get studyWrong;

  /// No description provided for @studyLearned.
  ///
  /// In zh, this message translates to:
  /// **'已熟練，不再排入複習'**
  String get studyLearned;

  /// No description provided for @studyNextOn.
  ///
  /// In zh, this message translates to:
  /// **'下次複習：{date}'**
  String studyNextOn(String date);

  /// No description provided for @studyCorrectOption.
  ///
  /// In zh, this message translates to:
  /// **'正確答案'**
  String get studyCorrectOption;

  /// No description provided for @studyMyAnswer.
  ///
  /// In zh, this message translates to:
  /// **'你當時的答案'**
  String get studyMyAnswer;

  /// No description provided for @studyBook.
  ///
  /// In zh, this message translates to:
  /// **'錯題本'**
  String get studyBook;

  /// No description provided for @studyReminder.
  ///
  /// In zh, this message translates to:
  /// **'每日複習提醒'**
  String get studyReminder;

  /// No description provided for @studyReminderHint.
  ///
  /// In zh, this message translates to:
  /// **'有題目需要複習時傳送推播，每天最多一則。'**
  String get studyReminderHint;

  /// No description provided for @studyReminderHour.
  ///
  /// In zh, this message translates to:
  /// **'提醒時間（台灣時間）'**
  String get studyReminderHour;

  /// No description provided for @studyHotspots.
  ///
  /// In zh, this message translates to:
  /// **'錯題熱點'**
  String get studyHotspots;

  /// No description provided for @studyHotspotsNone.
  ///
  /// In zh, this message translates to:
  /// **'尚無足夠的作答可供統計'**
  String get studyHotspotsNone;

  /// No description provided for @studyWrongShare.
  ///
  /// In zh, this message translates to:
  /// **'{percent}% 答錯（{answered} 人作答）'**
  String studyWrongShare(int percent, int answered);

  /// No description provided for @err_review_errNotDue.
  ///
  /// In zh, this message translates to:
  /// **'此題尚未到複習時間'**
  String get err_review_errNotDue;

  /// No description provided for @v_review_validation_options.
  ///
  /// In zh, this message translates to:
  /// **'請選擇答案'**
  String get v_review_validation_options;

  /// No description provided for @v_review_validation_hour.
  ///
  /// In zh, this message translates to:
  /// **'提醒時間不正確'**
  String get v_review_validation_hour;

  /// No description provided for @v_review_validation_enabled.
  ///
  /// In zh, this message translates to:
  /// **'提醒開關設定不正確'**
  String get v_review_validation_enabled;

  /// No description provided for @studyCountdown.
  ///
  /// In zh, this message translates to:
  /// **'考試倒數'**
  String get studyCountdown;

  /// No description provided for @studyCountdownEmpty.
  ///
  /// In zh, this message translates to:
  /// **'新增考試日期後，系統將安排考前兩週的複習時段。作業截止日將自動列出。'**
  String get studyCountdownEmpty;

  /// No description provided for @studyToday.
  ///
  /// In zh, this message translates to:
  /// **'今天'**
  String get studyToday;

  /// No description provided for @studyDaysLeft.
  ///
  /// In zh, this message translates to:
  /// **'還有 {days} 天'**
  String studyDaysLeft(int days);

  /// No description provided for @studySessions.
  ///
  /// In zh, this message translates to:
  /// **'建議複習時段（避開你的課表）'**
  String get studySessions;

  /// No description provided for @studyAddExam.
  ///
  /// In zh, this message translates to:
  /// **'新增考試日期'**
  String get studyAddExam;

  /// No description provided for @studyRemoveExam.
  ///
  /// In zh, this message translates to:
  /// **'刪除這個考試日期'**
  String get studyRemoveExam;

  /// No description provided for @studyExamName.
  ///
  /// In zh, this message translates to:
  /// **'考試名稱'**
  String get studyExamName;

  /// No description provided for @studyExamDate.
  ///
  /// In zh, this message translates to:
  /// **'選擇日期'**
  String get studyExamDate;

  /// No description provided for @studyAddToCalendar.
  ///
  /// In zh, this message translates to:
  /// **'加入行事曆（.ics）'**
  String get studyAddToCalendar;

  /// No description provided for @err_review_errTooManyExams.
  ///
  /// In zh, this message translates to:
  /// **'考試日期數量已達上限，請先刪除部分項目'**
  String get err_review_errTooManyExams;

  /// No description provided for @err_qset_errTooMany.
  ///
  /// In zh, this message translates to:
  /// **'題目集數量已達上限，請先刪除不需要的題目集'**
  String get err_qset_errTooMany;

  /// No description provided for @err_qset_errShareNotFound.
  ///
  /// In zh, this message translates to:
  /// **'此分享連結無效，或已停止分享'**
  String get err_qset_errShareNotFound;

  /// No description provided for @err_qset_errStorageFull.
  ///
  /// In zh, this message translates to:
  /// **'題目集的總容量已滿，請先刪除不需要的題目集或題目'**
  String get err_qset_errStorageFull;

  /// No description provided for @v_qset_validation_duplicateItem.
  ///
  /// In zh, this message translates to:
  /// **'題目重複，請重新整理後再試'**
  String get v_qset_validation_duplicateItem;

  /// No description provided for @v_qset_validation_itemIds.
  ///
  /// In zh, this message translates to:
  /// **'請選擇這份題目集裡的題目'**
  String get v_qset_validation_itemIds;

  /// No description provided for @v_qset_validation_items.
  ///
  /// In zh, this message translates to:
  /// **'題目格式不正確'**
  String get v_qset_validation_items;

  /// No description provided for @v_qset_validation_optionId.
  ///
  /// In zh, this message translates to:
  /// **'選項資料不正確，請重新整理後再試'**
  String get v_qset_validation_optionId;

  /// No description provided for @v_qset_validation_progress.
  ///
  /// In zh, this message translates to:
  /// **'練習結果格式不正確'**
  String get v_qset_validation_progress;

  /// No description provided for @v_qset_validation_title.
  ///
  /// In zh, this message translates to:
  /// **'名稱需為 1 到 100 個字'**
  String get v_qset_validation_title;

  /// No description provided for @v_qset_validation_tooManyItems.
  ///
  /// In zh, this message translates to:
  /// **'超過每份題目集的題數上限'**
  String get v_qset_validation_tooManyItems;

  /// No description provided for @v_review_validation_examTitle.
  ///
  /// In zh, this message translates to:
  /// **'請輸入考試名稱（100 字以內）'**
  String get v_review_validation_examTitle;

  /// No description provided for @v_review_validation_examAt.
  ///
  /// In zh, this message translates to:
  /// **'考試時間不正確'**
  String get v_review_validation_examAt;

  /// No description provided for @reportTitle.
  ///
  /// In zh, this message translates to:
  /// **'課後報告'**
  String get reportTitle;

  /// No description provided for @reportEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無可統計的課堂。上課期間開放的題目結束後，報告將顯示於此。'**
  String get reportEmpty;

  /// No description provided for @reportSession.
  ///
  /// In zh, this message translates to:
  /// **'選擇課堂'**
  String get reportSession;

  /// No description provided for @reportActivities.
  ///
  /// In zh, this message translates to:
  /// **'{count} 道題目'**
  String reportActivities(int count);

  /// No description provided for @reportSummary.
  ///
  /// In zh, this message translates to:
  /// **'參與率 {participation} · 答對率 {correct} · 全班 {students} 人'**
  String reportSummary(String participation, String correct, int students);

  /// No description provided for @reportTimeline.
  ///
  /// In zh, this message translates to:
  /// **'課堂節奏'**
  String get reportTimeline;

  /// No description provided for @reportMinute.
  ///
  /// In zh, this message translates to:
  /// **'第 {minute} 分鐘'**
  String reportMinute(int minute);

  /// No description provided for @reportAnswered.
  ///
  /// In zh, this message translates to:
  /// **'{count} 人作答'**
  String reportAnswered(int count);

  /// No description provided for @reportSuppressed.
  ///
  /// In zh, this message translates to:
  /// **'匿名作答人數不足，不顯示答對率'**
  String get reportSuppressed;

  /// No description provided for @reportMisconceptions.
  ///
  /// In zh, this message translates to:
  /// **'迷思概念排行'**
  String get reportMisconceptions;

  /// No description provided for @reportPicks.
  ///
  /// In zh, this message translates to:
  /// **'被選 {count} 次'**
  String reportPicks(int count);

  /// No description provided for @reportGainTitle.
  ///
  /// In zh, this message translates to:
  /// **'前後測比較'**
  String get reportGainTitle;

  /// No description provided for @reportPre.
  ///
  /// In zh, this message translates to:
  /// **'前測'**
  String get reportPre;

  /// No description provided for @reportPost.
  ///
  /// In zh, this message translates to:
  /// **'後測'**
  String get reportPost;

  /// No description provided for @reportGain.
  ///
  /// In zh, this message translates to:
  /// **'答對率 {pre} → {post}（兩題都作答的 {matched} 人）'**
  String reportGain(String pre, String post, int matched);

  /// No description provided for @reportGainNormalised.
  ///
  /// In zh, this message translates to:
  /// **'標準化學習增益 {percent}%'**
  String reportGainNormalised(int percent);

  /// No description provided for @reportNotComparable.
  ///
  /// In zh, this message translates to:
  /// **'這兩題無法逐人比較（匿名設定不同，或為分組作答）'**
  String get reportNotComparable;

  /// No description provided for @reportGainTooFew.
  ///
  /// In zh, this message translates to:
  /// **'兩題皆作答的學生少於 5 人，不顯示結果'**
  String get reportGainTooFew;

  /// No description provided for @patternsTitle.
  ///
  /// In zh, this message translates to:
  /// **'建議檢視的作答'**
  String get patternsTitle;

  /// No description provided for @patternsNotice.
  ///
  /// In zh, this message translates to:
  /// **'僅供複查。以下提示依作答型態計算，不代表作弊，也不影響分數。可能原因包括作答時間不足、放棄作答，或僅準備部分範圍。學生無法查看此頁面。'**
  String get patternsNotice;

  /// No description provided for @patternsTooFew.
  ///
  /// In zh, this message translates to:
  /// **'交卷人數未達 {min} 人，資料不足，無法與全班比較。'**
  String patternsTooFew(int min);

  /// No description provided for @patternsNone.
  ///
  /// In zh, this message translates to:
  /// **'{total} 份考卷中沒有建議檢視的項目。'**
  String patternsNone(int total);

  /// No description provided for @patternsCount.
  ///
  /// In zh, this message translates to:
  /// **'{total} 份考卷中有 {count} 份建議檢視'**
  String patternsCount(int count, int total);

  /// No description provided for @patternsOpenPaper.
  ///
  /// In zh, this message translates to:
  /// **'查看考卷'**
  String get patternsOpenPaper;

  /// No description provided for @patternFast.
  ///
  /// In zh, this message translates to:
  /// **'作答時間偏短'**
  String get patternFast;

  /// No description provided for @patternFastWhy.
  ///
  /// In zh, this message translates to:
  /// **'平均每題 {seconds} 秒，全班中位數是 {median} 秒。自動計分的 {scored} 題中答對 {correct} 題。'**
  String patternFastWhy(String seconds, String median, int scored, int correct);

  /// No description provided for @patternSamePosition.
  ///
  /// In zh, this message translates to:
  /// **'連續選同一個位置'**
  String get patternSamePosition;

  /// No description provided for @patternSamePositionWhy.
  ///
  /// In zh, this message translates to:
  /// **'連續 {run} 題單選題都選畫面上的第 {position} 個選項，其中答對 {correct} 題。'**
  String patternSamePositionWhy(int run, int position, int correct);

  /// No description provided for @patternReversed.
  ///
  /// In zh, this message translates to:
  /// **'容易的題目答錯、較難的題目答對'**
  String get patternReversed;

  /// No description provided for @patternReversedWhy.
  ///
  /// In zh, this message translates to:
  /// **'全班答對率較高的 {easy} 題中答對 {easyCorrect} 題，答對率較低的 {hard} 題中答對 {hardCorrect} 題。'**
  String patternReversedWhy(int easy, int easyCorrect, int hard, int hardCorrect);

  /// No description provided for @v_activities_validation_hotspotRegion.
  ///
  /// In zh, this message translates to:
  /// **'熱點區域的設定不正確'**
  String get v_activities_validation_hotspotRegion;

  /// No description provided for @v_activities_validation_hotspotTolerance.
  ///
  /// In zh, this message translates to:
  /// **'容許誤差需介於 0% 到 10%'**
  String get v_activities_validation_hotspotTolerance;

  /// No description provided for @v_activities_validation_hotspotTooManyRegions.
  ///
  /// In zh, this message translates to:
  /// **'正確區域最多 10 個'**
  String get v_activities_validation_hotspotTooManyRegions;

  /// No description provided for @v_activities_validation_hotspotType.
  ///
  /// In zh, this message translates to:
  /// **'僅熱點題可設定正確區域'**
  String get v_activities_validation_hotspotType;

  /// No description provided for @v_activities_validation_hotspotImageRequired.
  ///
  /// In zh, this message translates to:
  /// **'熱點題需要一張題目圖片'**
  String get v_activities_validation_hotspotImageRequired;

  /// No description provided for @v_exam_validation_hotspotKeyRequired.
  ///
  /// In zh, this message translates to:
  /// **'考卷的熱點題需要至少一個正確區域'**
  String get v_exam_validation_hotspotKeyRequired;

  /// No description provided for @v_qimport_validation_typeNeedsEditor.
  ///
  /// In zh, this message translates to:
  /// **'此題型不支援匯入，請在題目編輯器中建立'**
  String get v_qimport_validation_typeNeedsEditor;

  /// No description provided for @actTypeHotspot.
  ///
  /// In zh, this message translates to:
  /// **'熱點'**
  String get actTypeHotspot;

  /// No description provided for @actTypeUnknown.
  ///
  /// In zh, this message translates to:
  /// **'新題型'**
  String get actTypeUnknown;

  /// No description provided for @hotspotImageLabel.
  ///
  /// In zh, this message translates to:
  /// **'熱點題圖片'**
  String get hotspotImageLabel;

  /// No description provided for @hotspotNeedsImage.
  ///
  /// In zh, this message translates to:
  /// **'請先上傳題目圖片，再標示正確區域'**
  String get hotspotNeedsImage;

  /// No description provided for @hotspotEditorHint.
  ///
  /// In zh, this message translates to:
  /// **'點選圖片以加入正確區域。學生點選任一區域內即為答對；考卷至少須設定一個區域。'**
  String get hotspotEditorHint;

  /// No description provided for @hotspotCircle.
  ///
  /// In zh, this message translates to:
  /// **'圓形'**
  String get hotspotCircle;

  /// No description provided for @hotspotRect.
  ///
  /// In zh, this message translates to:
  /// **'矩形'**
  String get hotspotRect;

  /// No description provided for @hotspotSmall.
  ///
  /// In zh, this message translates to:
  /// **'小'**
  String get hotspotSmall;

  /// No description provided for @hotspotMedium.
  ///
  /// In zh, this message translates to:
  /// **'中'**
  String get hotspotMedium;

  /// No description provided for @hotspotLarge.
  ///
  /// In zh, this message translates to:
  /// **'大'**
  String get hotspotLarge;

  /// No description provided for @hotspotRegionCount.
  ///
  /// In zh, this message translates to:
  /// **'正確區域 {count} 個'**
  String hotspotRegionCount(int count);

  /// No description provided for @hotspotRemoveLast.
  ///
  /// In zh, this message translates to:
  /// **'移除最後一個'**
  String get hotspotRemoveLast;

  /// No description provided for @hotspotTolerance.
  ///
  /// In zh, this message translates to:
  /// **'容許誤差（區域外仍視為正確的距離，以圖片寬度計）'**
  String get hotspotTolerance;

  /// No description provided for @hotspotTapHint.
  ///
  /// In zh, this message translates to:
  /// **'點選圖片中的正確位置'**
  String get hotspotTapHint;

  /// No description provided for @itemTypeNeedsUpdate.
  ///
  /// In zh, this message translates to:
  /// **'此題為新題型，請更新 App（網頁版請重新整理）後再作答。'**
  String get itemTypeNeedsUpdate;

  /// No description provided for @actTypeNumeric.
  ///
  /// In zh, this message translates to:
  /// **'數值'**
  String get actTypeNumeric;

  /// No description provided for @numericYourAnswer.
  ///
  /// In zh, this message translates to:
  /// **'你的答案（數字）'**
  String get numericYourAnswer;

  /// No description provided for @numericNotNumber.
  ///
  /// In zh, this message translates to:
  /// **'請輸入數字'**
  String get numericNotNumber;

  /// No description provided for @numericExpected.
  ///
  /// In zh, this message translates to:
  /// **'正確答案：{value}'**
  String numericExpected(String value);

  /// No description provided for @numericEditorHint.
  ///
  /// In zh, this message translates to:
  /// **'在題目中輸入 {example} 以代入變數，每位學生將取得不同的數值。'**
  String numericEditorHint(String example);

  /// No description provided for @numericName.
  ///
  /// In zh, this message translates to:
  /// **'變數'**
  String get numericName;

  /// No description provided for @numericMin.
  ///
  /// In zh, this message translates to:
  /// **'最小'**
  String get numericMin;

  /// No description provided for @numericMax.
  ///
  /// In zh, this message translates to:
  /// **'最大'**
  String get numericMax;

  /// No description provided for @numericStep.
  ///
  /// In zh, this message translates to:
  /// **'間隔'**
  String get numericStep;

  /// No description provided for @numericDecimals.
  ///
  /// In zh, this message translates to:
  /// **'小數位'**
  String get numericDecimals;

  /// No description provided for @numericAddVariable.
  ///
  /// In zh, this message translates to:
  /// **'新增變數'**
  String get numericAddVariable;

  /// No description provided for @numericRemoveVariable.
  ///
  /// In zh, this message translates to:
  /// **'移除變數'**
  String get numericRemoveVariable;

  /// No description provided for @numericFormula.
  ///
  /// In zh, this message translates to:
  /// **'答案公式'**
  String get numericFormula;

  /// No description provided for @numericFormulaHint.
  ///
  /// In zh, this message translates to:
  /// **'可用：{functions}'**
  String numericFormulaHint(String functions);

  /// No description provided for @numericTolerance.
  ///
  /// In zh, this message translates to:
  /// **'容許誤差'**
  String get numericTolerance;

  /// No description provided for @numericAbsolute.
  ///
  /// In zh, this message translates to:
  /// **'絕對值'**
  String get numericAbsolute;

  /// No description provided for @numericPercent.
  ///
  /// In zh, this message translates to:
  /// **'百分比'**
  String get numericPercent;

  /// No description provided for @numericPreview.
  ///
  /// In zh, this message translates to:
  /// **'預覽三組數值'**
  String get numericPreview;

  /// No description provided for @v_activities_validation_numericVariable.
  ///
  /// In zh, this message translates to:
  /// **'變數設定不正確：名稱需以英文字母開頭且不重複，範圍與間隔要合理'**
  String get v_activities_validation_numericVariable;

  /// No description provided for @v_activities_validation_numericTooManyVariables.
  ///
  /// In zh, this message translates to:
  /// **'變數最多 8 個'**
  String get v_activities_validation_numericTooManyVariables;

  /// No description provided for @v_activities_validation_numericFormula.
  ///
  /// In zh, this message translates to:
  /// **'公式無法解讀，請檢查括號、函式與變數名稱'**
  String get v_activities_validation_numericFormula;

  /// No description provided for @v_activities_validation_numericTolerance.
  ///
  /// In zh, this message translates to:
  /// **'容許誤差需為 0 以上的數字'**
  String get v_activities_validation_numericTolerance;

  /// No description provided for @v_activities_validation_numericNotFinite.
  ///
  /// In zh, this message translates to:
  /// **'部分數值組合無法計算出結果（例如除以零或負數開根號）'**
  String get v_activities_validation_numericNotFinite;

  /// No description provided for @v_activities_validation_numericType.
  ///
  /// In zh, this message translates to:
  /// **'僅數值題可設定公式'**
  String get v_activities_validation_numericType;

  /// No description provided for @v_activities_validation_numericPlaceholder.
  ///
  /// In zh, this message translates to:
  /// **'題目包含未定義的變數'**
  String get v_activities_validation_numericPlaceholder;

  /// No description provided for @v_activities_validation_numericRequired.
  ///
  /// In zh, this message translates to:
  /// **'請設定答案公式'**
  String get v_activities_validation_numericRequired;

  /// No description provided for @v_activities_validation_numericNotAnonymous.
  ///
  /// In zh, this message translates to:
  /// **'數值題無法匿名作答（每位學生的數值不同，可能識別出作答者）'**
  String get v_activities_validation_numericNotAnonymous;

  /// No description provided for @clusterTitle.
  ///
  /// In zh, this message translates to:
  /// **'答案分群'**
  String get clusterTitle;

  /// No description provided for @clusterOpen.
  ///
  /// In zh, this message translates to:
  /// **'分群'**
  String get clusterOpen;

  /// No description provided for @clusterCount.
  ///
  /// In zh, this message translates to:
  /// **'{n} 則'**
  String clusterCount(int n);

  /// No description provided for @clusterSummary.
  ///
  /// In zh, this message translates to:
  /// **'{total} 則答案 · {groups} 群 · 未分類 {pool} 則（{percent}%）'**
  String clusterSummary(int total, int groups, int pool, int percent);

  /// No description provided for @clusterRuleNote.
  ///
  /// In zh, this message translates to:
  /// **'依用字相似度分群，不判讀語意：語意相同但用字不同的答案可能分開，用字相近但意思不同的答案可能歸為同群。請自行確認。'**
  String get clusterRuleNote;

  /// No description provided for @clusterSkipped.
  ///
  /// In zh, this message translates to:
  /// **'另有 {n} 則超過上限，未納入分群'**
  String clusterSkipped(int n);

  /// No description provided for @clusterRefresh.
  ///
  /// In zh, this message translates to:
  /// **'重新載入答案'**
  String get clusterRefresh;

  /// No description provided for @clusterRegroup.
  ///
  /// In zh, this message translates to:
  /// **'重新分群'**
  String get clusterRegroup;

  /// No description provided for @clusterRegroupConfirm.
  ///
  /// In zh, this message translates to:
  /// **'重新分群將清除手動合併與移動的結果。確定要重新分群嗎？'**
  String get clusterRegroupConfirm;

  /// No description provided for @clusterWall.
  ///
  /// In zh, this message translates to:
  /// **'投影釘選的群組'**
  String get clusterWall;

  /// No description provided for @clusterPoll.
  ///
  /// In zh, this message translates to:
  /// **'轉為追問投票'**
  String get clusterPoll;

  /// No description provided for @clusterPollAfterClose.
  ///
  /// In zh, this message translates to:
  /// **'停止作答後才能轉為追問投票，以避免尚未作答的學生看到他人的答案。'**
  String get clusterPollAfterClose;

  /// No description provided for @clusterPollWarning.
  ///
  /// In zh, this message translates to:
  /// **'以下文字取自學生的回答，開放投票後全班皆可查看。請先移除可識別個人身分的內容。建立後不會自動開放作答。'**
  String get clusterPollWarning;

  /// No description provided for @clusterPollPrompt.
  ///
  /// In zh, this message translates to:
  /// **'你最同意哪一個說法？'**
  String get clusterPollPrompt;

  /// No description provided for @clusterPollQuestion.
  ///
  /// In zh, this message translates to:
  /// **'題目'**
  String get clusterPollQuestion;

  /// No description provided for @clusterPollOption.
  ///
  /// In zh, this message translates to:
  /// **'選項 {n}'**
  String clusterPollOption(int n);

  /// No description provided for @clusterPollCreate.
  ///
  /// In zh, this message translates to:
  /// **'建立題目'**
  String get clusterPollCreate;

  /// No description provided for @clusterPollCreated.
  ///
  /// In zh, this message translates to:
  /// **'已建立投票題，請到題目清單開放作答'**
  String get clusterPollCreated;

  /// No description provided for @clusterKeywordLabel.
  ///
  /// In zh, this message translates to:
  /// **'自訂關鍵詞（含這個詞的答案歸成一群）'**
  String get clusterKeywordLabel;

  /// No description provided for @clusterKeywordAdd.
  ///
  /// In zh, this message translates to:
  /// **'加入關鍵詞'**
  String get clusterKeywordAdd;

  /// No description provided for @clusterKeywordGroup.
  ///
  /// In zh, this message translates to:
  /// **'關鍵詞「{word}」'**
  String clusterKeywordGroup(String word);

  /// No description provided for @clusterMixed.
  ///
  /// In zh, this message translates to:
  /// **'此群組包含否定、數字或增減方向不同的答案，請逐則確認'**
  String get clusterMixed;

  /// No description provided for @clusterPin.
  ///
  /// In zh, this message translates to:
  /// **'釘選'**
  String get clusterPin;

  /// No description provided for @clusterUnpin.
  ///
  /// In zh, this message translates to:
  /// **'取消釘選'**
  String get clusterUnpin;

  /// No description provided for @clusterMerge.
  ///
  /// In zh, this message translates to:
  /// **'合併群組'**
  String get clusterMerge;

  /// No description provided for @clusterMergeInto.
  ///
  /// In zh, this message translates to:
  /// **'併入「{name}」'**
  String clusterMergeInto(String name);

  /// No description provided for @clusterMove.
  ///
  /// In zh, this message translates to:
  /// **'移動這則答案'**
  String get clusterMove;

  /// No description provided for @clusterMoveTo.
  ///
  /// In zh, this message translates to:
  /// **'移到「{name}」'**
  String clusterMoveTo(String name);

  /// No description provided for @clusterMoveNew.
  ///
  /// In zh, this message translates to:
  /// **'拆分為新群組'**
  String get clusterMoveNew;

  /// No description provided for @clusterMovePool.
  ///
  /// In zh, this message translates to:
  /// **'移到未分類'**
  String get clusterMovePool;

  /// No description provided for @clusterShowAnswers.
  ///
  /// In zh, this message translates to:
  /// **'顯示全部答案'**
  String get clusterShowAnswers;

  /// No description provided for @clusterHideAnswers.
  ///
  /// In zh, this message translates to:
  /// **'收合'**
  String get clusterHideAnswers;

  /// No description provided for @clusterPool.
  ///
  /// In zh, this message translates to:
  /// **'未分類 {n} 則（{percent}%）'**
  String clusterPool(int n, int percent);

  /// No description provided for @clusterAssign.
  ///
  /// In zh, this message translates to:
  /// **'全部指派到最接近的群組'**
  String get clusterAssign;

  /// No description provided for @clusterAssigned.
  ///
  /// In zh, this message translates to:
  /// **'已指派 {n} 則，其餘答案與現有群組無共同用字'**
  String clusterAssigned(int n);

  /// No description provided for @clusterEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無可分群的文字答案'**
  String get clusterEmpty;

  /// No description provided for @clusterGradeToggle.
  ///
  /// In zh, this message translates to:
  /// **'依相似答案分群批改'**
  String get clusterGradeToggle;

  /// No description provided for @clusterGradeNote.
  ///
  /// In zh, this message translates to:
  /// **'群組分數僅填入各學生的分數欄作為草稿，點選「儲存」後才會生效。已手動批改、已依正確答案給分或你已修改的欄位不會被覆蓋。儲存前請展開並逐則確認。'**
  String get clusterGradeNote;

  /// No description provided for @clusterGroupNo.
  ///
  /// In zh, this message translates to:
  /// **'第 {n} 群'**
  String clusterGroupNo(int n);

  /// No description provided for @clusterGradeScore.
  ///
  /// In zh, this message translates to:
  /// **'本群分數'**
  String get clusterGradeScore;

  /// No description provided for @clusterGradeFill.
  ///
  /// In zh, this message translates to:
  /// **'填入本群（草稿）'**
  String get clusterGradeFill;

  /// No description provided for @clusterGradeFilled.
  ///
  /// In zh, this message translates to:
  /// **'已填入 {n} 則草稿，保留原分數 {kept} 則'**
  String clusterGradeFilled(int n, int kept);

  /// No description provided for @clusterGradeMixedConfirm.
  ///
  /// In zh, this message translates to:
  /// **'此群組包含否定、數字或增減方向不同的答案。確定要給予整個群組相同的分數嗎？'**
  String get clusterGradeMixedConfirm;

  /// No description provided for @clusterGradeUndo.
  ///
  /// In zh, this message translates to:
  /// **'復原上一次填入'**
  String get clusterGradeUndo;

  /// No description provided for @reasonLabel.
  ///
  /// In zh, this message translates to:
  /// **'理由（選填）'**
  String get reasonLabel;

  /// No description provided for @reasonHelper.
  ///
  /// In zh, this message translates to:
  /// **'教師查看理由時不會顯示姓名。請勿填寫可識別個人身分的內容。'**
  String get reasonHelper;

  /// No description provided for @reasonAsk.
  ///
  /// In zh, this message translates to:
  /// **'要求學生填寫理由'**
  String get reasonAsk;

  /// No description provided for @reasonOpen.
  ///
  /// In zh, this message translates to:
  /// **'查看理由分群（{n} 則）'**
  String reasonOpen(int n);

  /// No description provided for @reasonTooFew.
  ///
  /// In zh, this message translates to:
  /// **'目前僅 {n} 則理由。為避免識別作答者，至少須有 {min} 則才會顯示。'**
  String reasonTooFew(int n, int min);

  /// No description provided for @reasonAfterClose.
  ///
  /// In zh, this message translates to:
  /// **'停止作答後即可查看理由'**
  String get reasonAfterClose;

  /// No description provided for @reasonTitle.
  ///
  /// In zh, this message translates to:
  /// **'理由分群'**
  String get reasonTitle;

  /// No description provided for @reasonChose.
  ///
  /// In zh, this message translates to:
  /// **'選 {options}'**
  String reasonChose(String options);

  /// No description provided for @reasonEmpty.
  ///
  /// In zh, this message translates to:
  /// **'沒有可以顯示的理由'**
  String get reasonEmpty;

  /// No description provided for @v_explain_validation_reason.
  ///
  /// In zh, this message translates to:
  /// **'理由最多 30 個字'**
  String get v_explain_validation_reason;

  /// No description provided for @v_explain_validation_enabled.
  ///
  /// In zh, this message translates to:
  /// **'設定值不正確'**
  String get v_explain_validation_enabled;

  /// No description provided for @notifyScoreChange.
  ///
  /// In zh, this message translates to:
  /// **'考卷成績更正'**
  String get notifyScoreChange;

  /// No description provided for @corrTitle.
  ///
  /// In zh, this message translates to:
  /// **'成績更正'**
  String get corrTitle;

  /// No description provided for @corrIntro.
  ///
  /// In zh, this message translates to:
  /// **'更正已結束考卷的單一題目。可先試算分數變動，確認前不會寫入任何資料。'**
  String get corrIntro;

  /// No description provided for @corrQuestion.
  ///
  /// In zh, this message translates to:
  /// **'題目'**
  String get corrQuestion;

  /// No description provided for @corrOpSetKey.
  ///
  /// In zh, this message translates to:
  /// **'更正正確答案'**
  String get corrOpSetKey;

  /// No description provided for @corrOpAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增多解'**
  String get corrOpAdd;

  /// No description provided for @corrOpFullCredit.
  ///
  /// In zh, this message translates to:
  /// **'整題給滿分'**
  String get corrOpFullCredit;

  /// No description provided for @corrFullCreditHint.
  ///
  /// In zh, this message translates to:
  /// **'所有已交卷且作答範圍包含此題的學生皆得滿分（含空白作答），答對與否的紀錄不變。'**
  String get corrFullCreditHint;

  /// No description provided for @corrCorrectOptions.
  ///
  /// In zh, this message translates to:
  /// **'正確選項'**
  String get corrCorrectOptions;

  /// No description provided for @corrAlsoAccept.
  ///
  /// In zh, this message translates to:
  /// **'同時視為正確'**
  String get corrAlsoAccept;

  /// No description provided for @corrAlreadyCorrect.
  ///
  /// In zh, this message translates to:
  /// **'原為正確答案'**
  String get corrAlreadyCorrect;

  /// No description provided for @corrAcceptedAnswers.
  ///
  /// In zh, this message translates to:
  /// **'正確答案'**
  String get corrAcceptedAnswers;

  /// No description provided for @corrOnePerLine.
  ///
  /// In zh, this message translates to:
  /// **'一行一個答案'**
  String get corrOnePerLine;

  /// No description provided for @corrFormula.
  ///
  /// In zh, this message translates to:
  /// **'公式'**
  String get corrFormula;

  /// No description provided for @corrToleranceAbs.
  ///
  /// In zh, this message translates to:
  /// **'絕對誤差'**
  String get corrToleranceAbs;

  /// No description provided for @corrToleranceRel.
  ///
  /// In zh, this message translates to:
  /// **'相對誤差'**
  String get corrToleranceRel;

  /// No description provided for @corrTolerance.
  ///
  /// In zh, this message translates to:
  /// **'容許誤差'**
  String get corrTolerance;

  /// No description provided for @corrNeedKey.
  ///
  /// In zh, this message translates to:
  /// **'請先填寫要更正的答案'**
  String get corrNeedKey;

  /// No description provided for @corrPreview.
  ///
  /// In zh, this message translates to:
  /// **'試算'**
  String get corrPreview;

  /// No description provided for @corrSummary.
  ///
  /// In zh, this message translates to:
  /// **'{papers} 份考卷中，{changed} 人的分數將變動（加分 {up} 人、減分 {down} 人）'**
  String corrSummary(int papers, int changed, int up, int down);

  /// No description provided for @corrBlank.
  ///
  /// In zh, this message translates to:
  /// **'其中 {count} 份這一題空白'**
  String corrBlank(int count);

  /// No description provided for @corrNoChange.
  ///
  /// In zh, this message translates to:
  /// **'和目前的正確答案與分數相同，沒有需要套用的內容'**
  String get corrNoChange;

  /// No description provided for @corrPendingWindows.
  ///
  /// In zh, this message translates to:
  /// **'仍有 {count} 位學生的補考尚未結束。其作答將依更正後的答案計分，但不列入本次紀錄。'**
  String corrPendingWindows(int count);

  /// No description provided for @corrWillNotify.
  ///
  /// In zh, this message translates to:
  /// **'套用後，分數變動的學生將收到通知，並可查看更正前後的分數。'**
  String get corrWillNotify;

  /// No description provided for @corrNotRevealed.
  ///
  /// In zh, this message translates to:
  /// **'成績尚未公布，不會通知學生。公布後，學生可查看自己的更正紀錄。'**
  String get corrNotRevealed;

  /// No description provided for @corrExportsStale.
  ///
  /// In zh, this message translates to:
  /// **'先前下載的成績檔不會自動更新，需要時請重新匯出。'**
  String get corrExportsStale;

  /// No description provided for @corrManualTitle.
  ///
  /// In zh, this message translates to:
  /// **'已人工評分的作答'**
  String get corrManualTitle;

  /// No description provided for @corrManualHint.
  ///
  /// In zh, this message translates to:
  /// **'預設保留人工分數；勾選的才改用更正後的分數。'**
  String get corrManualHint;

  /// No description provided for @corrManualRow.
  ///
  /// In zh, this message translates to:
  /// **'人工 {manual} 分，更正後為 {corrected} 分'**
  String corrManualRow(String manual, String corrected);

  /// No description provided for @corrStudentRow.
  ///
  /// In zh, this message translates to:
  /// **'{name}：總分 {before} → {after}'**
  String corrStudentRow(String name, String before, String after);

  /// No description provided for @corrFrozen.
  ///
  /// In zh, this message translates to:
  /// **'這門課的名單已凍結，成績可能已經送交校務。套用後請自行確認是否需要辦理成績更正。'**
  String get corrFrozen;

  /// No description provided for @corrFrozenAck.
  ///
  /// In zh, this message translates to:
  /// **'我了解，仍要更正'**
  String get corrFrozenAck;

  /// No description provided for @corrReason.
  ///
  /// In zh, this message translates to:
  /// **'更正理由'**
  String get corrReason;

  /// No description provided for @corrReasonHint.
  ///
  /// In zh, this message translates to:
  /// **'分數變動的學生可查看此說明'**
  String get corrReasonHint;

  /// No description provided for @corrApply.
  ///
  /// In zh, this message translates to:
  /// **'套用更正'**
  String get corrApply;

  /// No description provided for @corrConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'套用更正？'**
  String get corrConfirmTitle;

  /// No description provided for @corrConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'{count} 位學生的分數將變動，並留下紀錄。'**
  String corrConfirmBody(int count);

  /// No description provided for @corrApplied.
  ///
  /// In zh, this message translates to:
  /// **'已套用更正'**
  String get corrApplied;

  /// No description provided for @corrHistory.
  ///
  /// In zh, this message translates to:
  /// **'更正紀錄'**
  String get corrHistory;

  /// No description provided for @corrHistoryEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚無更正紀錄'**
  String get corrHistoryEmpty;

  /// No description provided for @corrChangedCount.
  ///
  /// In zh, this message translates to:
  /// **'{count} 人分數變動'**
  String corrChangedCount(int count);

  /// No description provided for @corrWhileFrozen.
  ///
  /// In zh, this message translates to:
  /// **'名單凍結期間'**
  String get corrWhileFrozen;

  /// No description provided for @corrReplacedManual.
  ///
  /// In zh, this message translates to:
  /// **'取代原人工分 {score}'**
  String corrReplacedManual(String score);

  /// No description provided for @corrReasonShown.
  ///
  /// In zh, this message translates to:
  /// **'理由：{reason}'**
  String corrReasonShown(String reason);

  /// No description provided for @corrMineTitle.
  ///
  /// In zh, this message translates to:
  /// **'成績更正'**
  String get corrMineTitle;

  /// No description provided for @corrMineLine.
  ///
  /// In zh, this message translates to:
  /// **'第 {number} 題 {before} → {after} 分，總分 {totalBefore} → {totalAfter}'**
  String corrMineLine(int number, String before, String after, String totalBefore, String totalAfter);

  /// No description provided for @err_exam_errCorrectionUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'此題型不支援此項更正，請改用「更正正確答案」或「整題給滿分」'**
  String get err_exam_errCorrectionUnsupported;

  /// No description provided for @err_exam_errCorrectionNoChange.
  ///
  /// In zh, this message translates to:
  /// **'沒有任何內容會改變'**
  String get err_exam_errCorrectionNoChange;

  /// No description provided for @err_exam_errCorrectionStale.
  ///
  /// In zh, this message translates to:
  /// **'作答或成績在試算後有變動，請重新試算'**
  String get err_exam_errCorrectionStale;

  /// No description provided for @err_exam_errCorrectionRosterFrozen.
  ///
  /// In zh, this message translates to:
  /// **'名單已凍結，請先勾選確認再套用'**
  String get err_exam_errCorrectionRosterFrozen;

  /// No description provided for @v_exam_validation_correctionKey.
  ///
  /// In zh, this message translates to:
  /// **'更正的內容格式不正確'**
  String get v_exam_validation_correctionKey;

  /// No description provided for @v_exam_validation_correctionReason.
  ///
  /// In zh, this message translates to:
  /// **'請填寫更正理由（200 字以內）'**
  String get v_exam_validation_correctionReason;

  /// No description provided for @v_exam_validation_correctionOverride.
  ///
  /// In zh, this message translates to:
  /// **'選取的人工分數已不適用，請重新試算'**
  String get v_exam_validation_correctionOverride;

  /// No description provided for @qimpQtiHint.
  ///
  /// In zh, this message translates to:
  /// **'也可匯入 QTI 3.0／2.x／1.2 題庫（.zip 套件或單一 .xml，含圖片），最多 200 題、20 MB。智慧大師題庫的 QTI 1.2 格式亦可匯入，其分類將對應為章節與標籤。支援單選、多選、是非、填空與簡答；其他題型會在預覽中列出。'**
  String get qimpQtiHint;

  /// No description provided for @qimpItem.
  ///
  /// In zh, this message translates to:
  /// **'第 {n} 題'**
  String qimpItem(int n);

  /// No description provided for @qimpHasImage.
  ///
  /// In zh, this message translates to:
  /// **'含圖片'**
  String get qimpHasImage;

  /// No description provided for @qimpSkipNote.
  ///
  /// In zh, this message translates to:
  /// **'{n} 題無法匯入（原因列在下方），匯入時會略過。'**
  String qimpSkipNote(int n);

  /// No description provided for @qimpConfirmSkip.
  ///
  /// In zh, this message translates to:
  /// **'匯入 {n} 題（略過 {skipped} 題）'**
  String qimpConfirmSkip(int n, int skipped);

  /// No description provided for @qimpDoneSkipped.
  ///
  /// In zh, this message translates to:
  /// **'已略過 {n} 題'**
  String qimpDoneSkipped(int n);

  /// No description provided for @qimpNoteTextKey.
  ///
  /// In zh, this message translates to:
  /// **'正確答案不會匯入（只有考卷能自動批改）：{answers}'**
  String qimpNoteTextKey(String answers);

  /// No description provided for @qimpNoteTextKeyUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'這些答案無法自動批改，未匯入：{answers}'**
  String qimpNoteTextKeyUnsupported(String answers);

  /// No description provided for @qimpNoteImage.
  ///
  /// In zh, this message translates to:
  /// **'圖片無法使用，未匯入：{file}'**
  String qimpNoteImage(String file);

  /// No description provided for @qimpNoteExtraImage.
  ///
  /// In zh, this message translates to:
  /// **'每題與每個選項只保留一張圖片，未匯入：{file}'**
  String qimpNoteExtraImage(String file);

  /// No description provided for @qimpNoteOptionLabel.
  ///
  /// In zh, this message translates to:
  /// **'選項只有圖片，文字補上「{label}」'**
  String qimpNoteOptionLabel(String label);

  /// No description provided for @qimpNoteFeedback.
  ///
  /// In zh, this message translates to:
  /// **'作答回饋與評分說明不會匯入'**
  String get qimpNoteFeedback;

  /// No description provided for @qimpNoteMedia.
  ///
  /// In zh, this message translates to:
  /// **'影音或嵌入內容不會匯入'**
  String get qimpNoteMedia;

  /// No description provided for @qimpNoteTitle.
  ///
  /// In zh, this message translates to:
  /// **'沒有題目內文，以標題代替'**
  String get qimpNoteTitle;

  /// No description provided for @qimpNoteOther.
  ///
  /// In zh, this message translates to:
  /// **'部分內容不會匯入'**
  String get qimpNoteOther;

  /// No description provided for @qimpNoteGroup.
  ///
  /// In zh, this message translates to:
  /// **'原題目為分組作答，分組設定不會匯入'**
  String get qimpNoteGroup;

  /// No description provided for @qimpNoteAnonymous.
  ///
  /// In zh, this message translates to:
  /// **'原題目為匿名作答，匿名設定不會匯入'**
  String get qimpNoteAnonymous;

  /// No description provided for @qimpNoteCorrectUnmapped.
  ///
  /// In zh, this message translates to:
  /// **'正確答案「{detail}」無法對應至任何選項，未設定正確答案。請於匯入後確認並設定正確答案。'**
  String qimpNoteCorrectUnmapped(String detail);

  /// No description provided for @qimpNoteAnswers.
  ///
  /// In zh, this message translates to:
  /// **'學生作答紀錄不會匯入（共 {detail} 筆）'**
  String qimpNoteAnswers(String detail);

  /// No description provided for @qexpQti.
  ///
  /// In zh, this message translates to:
  /// **'匯出題庫（QTI）'**
  String get qexpQti;

  /// No description provided for @qexpDone.
  ///
  /// In zh, this message translates to:
  /// **'已匯出 {n} 題'**
  String qexpDone(int n);

  /// No description provided for @qexpDoneSkipped.
  ///
  /// In zh, this message translates to:
  /// **'已匯出 {n} 題；{skipped} 題的題型不支援匯出，清單在壓縮檔的 export-report.txt'**
  String qexpDoneSkipped(int n, int skipped);

  /// No description provided for @err_qimport_errTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'題庫套件解壓縮後超過大小上限（或檔案、圖片過多），請分批匯入'**
  String get err_qimport_errTooLarge;

  /// No description provided for @err_qimport_errExportTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'題庫過大，無法一次匯出。請先選擇章節再匯出。'**
  String get err_qimport_errExportTooLarge;

  /// No description provided for @err_qimport_errNothingToExport.
  ///
  /// In zh, this message translates to:
  /// **'沒有可匯出的題目，請先建立或選取題目'**
  String get err_qimport_errNothingToExport;

  /// No description provided for @v_qimport_validation_skipInvalid.
  ///
  /// In zh, this message translates to:
  /// **'略過設定不正確'**
  String get v_qimport_validation_skipInvalid;

  /// No description provided for @v_qimport_validation_qtiUnreadableItem.
  ///
  /// In zh, this message translates to:
  /// **'這個題目檔無法讀取'**
  String get v_qimport_validation_qtiUnreadableItem;

  /// No description provided for @v_qimport_validation_qtiMissingFile.
  ///
  /// In zh, this message translates to:
  /// **'套件裡找不到這個題目檔'**
  String get v_qimport_validation_qtiMissingFile;

  /// No description provided for @v_qimport_validation_qtiNoInteraction.
  ///
  /// In zh, this message translates to:
  /// **'找不到作答欄位'**
  String get v_qimport_validation_qtiNoInteraction;

  /// No description provided for @v_qimport_validation_qtiMultipleInteractions.
  ///
  /// In zh, this message translates to:
  /// **'一題有多個作答欄位（例如多個填空），不支援'**
  String get v_qimport_validation_qtiMultipleInteractions;

  /// No description provided for @v_qimport_validation_qtiUnsupportedType.
  ///
  /// In zh, this message translates to:
  /// **'不支援的題型'**
  String get v_qimport_validation_qtiUnsupportedType;

  /// No description provided for @v_qimport_validation_qtiEmptyOption.
  ///
  /// In zh, this message translates to:
  /// **'有選項沒有可匯入的文字或圖片'**
  String get v_qimport_validation_qtiEmptyOption;

  /// No description provided for @v_qimport_validation_qtiFormula.
  ///
  /// In zh, this message translates to:
  /// **'公式沒有附 LaTeX 原始碼，匯入會讓題目失真'**
  String get v_qimport_validation_qtiFormula;

  /// No description provided for @v_qimport_validation_notQuestionFile.
  ///
  /// In zh, this message translates to:
  /// **'此檔案為作答或出缺席紀錄，不是題目檔，無法匯入為題目。請改選題目檔案。'**
  String get v_qimport_validation_notQuestionFile;

  /// No description provided for @qchkNotice.
  ///
  /// In zh, this message translates to:
  /// **'匯入檢核僅檢查重複、答案矛盾與格式殘留，不驗證題目內容的正確性（包含 AI 或其他來源的題目）。匯入前，請教師逐題審閱。'**
  String get qchkNotice;

  /// No description provided for @qchkDuplicateInFile.
  ///
  /// In zh, this message translates to:
  /// **'和{label}重複'**
  String qchkDuplicateInFile(String label);

  /// No description provided for @qchkDuplicateInFileKey.
  ///
  /// In zh, this message translates to:
  /// **'與{label}相同，但正確答案不同'**
  String qchkDuplicateInFileKey(String label);

  /// No description provided for @qchkDuplicateInBank.
  ///
  /// In zh, this message translates to:
  /// **'題庫已有相同題目：{title}'**
  String qchkDuplicateInBank(String title);

  /// No description provided for @qchkDuplicateInBankKey.
  ///
  /// In zh, this message translates to:
  /// **'題庫已有相同題目，但正確答案不同：{title}'**
  String qchkDuplicateInBankKey(String title);

  /// No description provided for @qchkNoKey.
  ///
  /// In zh, this message translates to:
  /// **'未設定正確答案（調查題可忽略）'**
  String get qchkNoKey;

  /// No description provided for @qchkAllCorrect.
  ///
  /// In zh, this message translates to:
  /// **'多選題的每個選項都是正確答案'**
  String get qchkAllCorrect;

  /// No description provided for @qchkConflictingOptions.
  ///
  /// In zh, this message translates to:
  /// **'選項 {letters} 內容相同，但正確與否的設定不同'**
  String qchkConflictingOptions(String letters);

  /// No description provided for @qchkAnswerInText.
  ///
  /// In zh, this message translates to:
  /// **'題目或選項中可能包含答案'**
  String get qchkAnswerInText;

  /// No description provided for @qchkOptionPrefix.
  ///
  /// In zh, this message translates to:
  /// **'選項開頭包含編號（A.、1.），將與系統編號重複顯示'**
  String get qchkOptionPrefix;

  /// No description provided for @qchkMarkdown.
  ///
  /// In zh, this message translates to:
  /// **'包含 Markdown 符號（**、```、#），將以原始文字顯示'**
  String get qchkMarkdown;

  /// No description provided for @qchkOther.
  ///
  /// In zh, this message translates to:
  /// **'請檢查這一題'**
  String get qchkOther;

  /// No description provided for @err_earlyWarning_errNotListed.
  ///
  /// In zh, this message translates to:
  /// **'這位學生目前沒有可確認的原因，請重新整理名單'**
  String get err_earlyWarning_errNotListed;

  /// No description provided for @err_earlyWarning_errNothingConfirmed.
  ///
  /// In zh, this message translates to:
  /// **'尚無已確認的學生可供交接'**
  String get err_earlyWarning_errNothingConfirmed;

  /// No description provided for @v_earlyWarning_validation_noteTooLong.
  ///
  /// In zh, this message translates to:
  /// **'說明最多 500 字'**
  String get v_earlyWarning_validation_noteTooLong;

  /// No description provided for @ewTitle.
  ///
  /// In zh, this message translates to:
  /// **'第 4 週預警草稿'**
  String get ewTitle;

  /// No description provided for @ewIntro.
  ///
  /// In zh, this message translates to:
  /// **'此草稿依出席、作答、答對與繳交紀錄產生，不會通知任何人，也不影響成績。僅經你確認的學生會列入導師交接單。'**
  String get ewIntro;

  /// No description provided for @ewWeek.
  ///
  /// In zh, this message translates to:
  /// **'自本課程最早的紀錄起算，目前為第 {week} 週。'**
  String ewWeek(int week);

  /// No description provided for @ewWeekEarly.
  ///
  /// In zh, this message translates to:
  /// **'目前為第 {week} 週（自最早的紀錄起算），紀錄尚少，建議於第 4 週後查看。'**
  String ewWeekEarly(int week);

  /// No description provided for @ewNoData.
  ///
  /// In zh, this message translates to:
  /// **'這門課尚無可判斷的紀錄。'**
  String get ewNoData;

  /// No description provided for @ewTabPending.
  ///
  /// In zh, this message translates to:
  /// **'待確認 {n}'**
  String ewTabPending(int n);

  /// No description provided for @ewTabConfirmed.
  ///
  /// In zh, this message translates to:
  /// **'已確認 {n}'**
  String ewTabConfirmed(int n);

  /// No description provided for @ewTabExcluded.
  ///
  /// In zh, this message translates to:
  /// **'已排除 {n}'**
  String ewTabExcluded(int n);

  /// No description provided for @ewEmptyPending.
  ///
  /// In zh, this message translates to:
  /// **'沒有待確認的學生'**
  String get ewEmptyPending;

  /// No description provided for @ewEmptyConfirmed.
  ///
  /// In zh, this message translates to:
  /// **'尚未確認任何學生'**
  String get ewEmptyConfirmed;

  /// No description provided for @ewEmptyExcluded.
  ///
  /// In zh, this message translates to:
  /// **'沒有排除任何學生'**
  String get ewEmptyExcluded;

  /// No description provided for @ewConfirm.
  ///
  /// In zh, this message translates to:
  /// **'確認'**
  String get ewConfirm;

  /// No description provided for @ewExclude.
  ///
  /// In zh, this message translates to:
  /// **'排除'**
  String get ewExclude;

  /// No description provided for @ewUndo.
  ///
  /// In zh, this message translates to:
  /// **'改回待確認'**
  String get ewUndo;

  /// No description provided for @ewConfirmWithNote.
  ///
  /// In zh, this message translates to:
  /// **'確認並加上說明'**
  String get ewConfirmWithNote;

  /// No description provided for @ewEditNote.
  ///
  /// In zh, this message translates to:
  /// **'編輯說明'**
  String get ewEditNote;

  /// No description provided for @ewNote.
  ///
  /// In zh, this message translates to:
  /// **'給導師的說明'**
  String get ewNote;

  /// No description provided for @ewNoteHelper.
  ///
  /// In zh, this message translates to:
  /// **'內容將原樣列於交接單，請僅填寫導師需要的資訊。'**
  String get ewNoteHelper;

  /// No description provided for @ewRuleCorrectRate.
  ///
  /// In zh, this message translates to:
  /// **'答對率過低'**
  String get ewRuleCorrectRate;

  /// No description provided for @ewValueCorrectRate.
  ///
  /// In zh, this message translates to:
  /// **'最近答對率 {value}%（門檻 {threshold}%）'**
  String ewValueCorrectRate(String value, String threshold);

  /// No description provided for @ewRecords.
  ///
  /// In zh, this message translates to:
  /// **'依據 {n} 筆紀錄'**
  String ewRecords(int n);

  /// No description provided for @ewMoreRecords.
  ///
  /// In zh, this message translates to:
  /// **'另有 {n} 筆較早的紀錄'**
  String ewMoreRecords(int n);

  /// No description provided for @ewRecordAttendance.
  ///
  /// In zh, this message translates to:
  /// **'點名'**
  String get ewRecordAttendance;

  /// No description provided for @ewRecordActivity.
  ///
  /// In zh, this message translates to:
  /// **'題目'**
  String get ewRecordActivity;

  /// No description provided for @ewRecordAssignment.
  ///
  /// In zh, this message translates to:
  /// **'作業'**
  String get ewRecordAssignment;

  /// No description provided for @ewDecidedBy.
  ///
  /// In zh, this message translates to:
  /// **'{name} 於 {date} 決定'**
  String ewDecidedBy(String name, String date);

  /// No description provided for @ewNewRules.
  ///
  /// In zh, this message translates to:
  /// **'決定後新增的原因：{rules}'**
  String ewNewRules(String rules);

  /// No description provided for @ewExport.
  ///
  /// In zh, this message translates to:
  /// **'下載導師交接單（CSV）'**
  String get ewExport;

  /// No description provided for @ewExportHint.
  ///
  /// In zh, this message translates to:
  /// **'只含已確認的學生：學號、姓名、原因、你的說明、確認日期與確認教師。下載會留下紀錄，請只交給該生的導師。'**
  String get ewExportHint;

  /// No description provided for @ewExported.
  ///
  /// In zh, this message translates to:
  /// **'已下載交接單'**
  String get ewExported;

  /// No description provided for @actTypeOrdering.
  ///
  /// In zh, this message translates to:
  /// **'排序'**
  String get actTypeOrdering;

  /// No description provided for @orderingEditorHint.
  ///
  /// In zh, this message translates to:
  /// **'依正確順序輸入 4–6 個步驟，學生作答時會隨機排列。僅供課堂診斷，不計分。'**
  String get orderingEditorHint;

  /// No description provided for @orderingStep.
  ///
  /// In zh, this message translates to:
  /// **'步驟 {n}'**
  String orderingStep(int n);

  /// No description provided for @orderingStepUp.
  ///
  /// In zh, this message translates to:
  /// **'步驟 {n} 上移'**
  String orderingStepUp(int n);

  /// No description provided for @orderingStepDown.
  ///
  /// In zh, this message translates to:
  /// **'步驟 {n} 下移'**
  String orderingStepDown(int n);

  /// No description provided for @orderingRemoveStep.
  ///
  /// In zh, this message translates to:
  /// **'刪除步驟 {n}'**
  String orderingRemoveStep(int n);

  /// No description provided for @orderingAddStep.
  ///
  /// In zh, this message translates to:
  /// **'新增步驟'**
  String get orderingAddStep;

  /// No description provided for @orderingInterchangeable.
  ///
  /// In zh, this message translates to:
  /// **'順序可互換'**
  String get orderingInterchangeable;

  /// No description provided for @orderingInterchangeableHint.
  ///
  /// In zh, this message translates to:
  /// **'先後順序不影響正確性的步驟，請勾選「順序可互換」。僅限一組，且須相鄰。'**
  String get orderingInterchangeableHint;

  /// No description provided for @orderingAnswerHint.
  ///
  /// In zh, this message translates to:
  /// **'拖曳卡片或用上下按鈕排出順序，移動過卡片後即可送出。可以標記一個最不確定的步驟。'**
  String get orderingAnswerHint;

  /// No description provided for @orderingDrag.
  ///
  /// In zh, this message translates to:
  /// **'拖曳「{step}」'**
  String orderingDrag(String step);

  /// No description provided for @orderingMoveUp.
  ///
  /// In zh, this message translates to:
  /// **'將「{step}」上移'**
  String orderingMoveUp(String step);

  /// No description provided for @orderingMoveDown.
  ///
  /// In zh, this message translates to:
  /// **'將「{step}」下移'**
  String orderingMoveDown(String step);

  /// No description provided for @orderingUnsure.
  ///
  /// In zh, this message translates to:
  /// **'最不確定'**
  String get orderingUnsure;

  /// No description provided for @orderingCorrectOrder.
  ///
  /// In zh, this message translates to:
  /// **'正確順序'**
  String get orderingCorrectOrder;

  /// No description provided for @orderingAfterClose.
  ///
  /// In zh, this message translates to:
  /// **'停止作答後顯示診斷'**
  String get orderingAfterClose;

  /// No description provided for @orderingAfterReveal.
  ///
  /// In zh, this message translates to:
  /// **'公布後顯示診斷'**
  String get orderingAfterReveal;

  /// No description provided for @orderingReversedTitle.
  ///
  /// In zh, this message translates to:
  /// **'最常被顛倒的相鄰步驟'**
  String get orderingReversedTitle;

  /// No description provided for @orderingReversedPair.
  ///
  /// In zh, this message translates to:
  /// **'「{first}」應排在「{second}」之前'**
  String orderingReversedPair(String first, String second);

  /// No description provided for @orderingNoReversed.
  ///
  /// In zh, this message translates to:
  /// **'沒有相鄰步驟順序顛倒的作答。'**
  String get orderingNoReversed;

  /// No description provided for @orderingStepRateTitle.
  ///
  /// In zh, this message translates to:
  /// **'各步驟位置正確的比例'**
  String get orderingStepRateTitle;

  /// No description provided for @orderingDistanceTitle.
  ///
  /// In zh, this message translates to:
  /// **'與正確順序的差異'**
  String get orderingDistanceTitle;

  /// No description provided for @orderingDistanceZero.
  ///
  /// In zh, this message translates to:
  /// **'完全正確'**
  String get orderingDistanceZero;

  /// No description provided for @orderingDistanceNear.
  ///
  /// In zh, this message translates to:
  /// **'有 1–2 對順序相反'**
  String get orderingDistanceNear;

  /// No description provided for @orderingDistanceFar.
  ///
  /// In zh, this message translates to:
  /// **'有 3 對以上順序相反'**
  String get orderingDistanceFar;

  /// No description provided for @orderingPeople.
  ///
  /// In zh, this message translates to:
  /// **'{n} 人（{percent}%）'**
  String orderingPeople(int n, int percent);

  /// No description provided for @orderingUnsureCount.
  ///
  /// In zh, this message translates to:
  /// **'{n} 人最不確定'**
  String orderingUnsureCount(int n);

  /// No description provided for @orderingPartialPreview.
  ///
  /// In zh, this message translates to:
  /// **'部分給分預覽：全班平均 {percent}%（僅供參考，不計分）'**
  String orderingPartialPreview(int percent);

  /// No description provided for @orderingRerun.
  ///
  /// In zh, this message translates to:
  /// **'同題重排'**
  String get orderingRerun;

  /// No description provided for @v_activities_validation_orderingDisabled.
  ///
  /// In zh, this message translates to:
  /// **'目前未開放排序題'**
  String get v_activities_validation_orderingDisabled;

  /// No description provided for @v_activities_validation_orderingDuplicate.
  ///
  /// In zh, this message translates to:
  /// **'步驟不可重複'**
  String get v_activities_validation_orderingDuplicate;

  /// No description provided for @v_activities_validation_orderingInterchangeable.
  ///
  /// In zh, this message translates to:
  /// **'可互換的步驟須為一組相鄰的步驟，至少兩個，且不可為全部步驟'**
  String get v_activities_validation_orderingInterchangeable;

  /// No description provided for @v_activities_validation_orderingRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入排序步驟'**
  String get v_activities_validation_orderingRequired;

  /// No description provided for @v_activities_validation_orderingStep.
  ///
  /// In zh, this message translates to:
  /// **'每個步驟都要填寫，最多 200 字'**
  String get v_activities_validation_orderingStep;

  /// No description provided for @v_activities_validation_orderingStepCount.
  ///
  /// In zh, this message translates to:
  /// **'排序題需要 4 到 6 個步驟'**
  String get v_activities_validation_orderingStepCount;

  /// No description provided for @v_activities_validation_orderingType.
  ///
  /// In zh, this message translates to:
  /// **'僅排序題可設定步驟'**
  String get v_activities_validation_orderingType;

  /// No description provided for @v_exam_validation_orderingNotInExam.
  ///
  /// In zh, this message translates to:
  /// **'排序題僅供課堂診斷、不計分，無法加入考卷'**
  String get v_exam_validation_orderingNotInExam;

  /// No description provided for @safetyReportReply.
  ///
  /// In zh, this message translates to:
  /// **'檢舉這則留言'**
  String get safetyReportReply;

  /// No description provided for @safetyReportQuestion.
  ///
  /// In zh, this message translates to:
  /// **'檢舉這個提問'**
  String get safetyReportQuestion;

  /// No description provided for @safetyReportUser.
  ///
  /// In zh, this message translates to:
  /// **'檢舉此使用者'**
  String get safetyReportUser;

  /// No description provided for @safetyReportHint.
  ///
  /// In zh, this message translates to:
  /// **'教師與 UniCou 團隊將收到此檢舉，對方不會得知檢舉人身分。'**
  String get safetyReportHint;

  /// No description provided for @safetyReportUserHint.
  ///
  /// In zh, this message translates to:
  /// **'UniCou 團隊將收到此檢舉，對方不會得知檢舉人身分。'**
  String get safetyReportUserHint;

  /// No description provided for @safetyReasonSpam.
  ///
  /// In zh, this message translates to:
  /// **'垃圾訊息或廣告'**
  String get safetyReasonSpam;

  /// No description provided for @safetyReasonHarassment.
  ///
  /// In zh, this message translates to:
  /// **'騷擾或霸凌'**
  String get safetyReasonHarassment;

  /// No description provided for @safetyReasonInappropriate.
  ///
  /// In zh, this message translates to:
  /// **'不當內容'**
  String get safetyReasonInappropriate;

  /// No description provided for @safetyReasonOther.
  ///
  /// In zh, this message translates to:
  /// **'其他'**
  String get safetyReasonOther;

  /// No description provided for @safetyReportNote.
  ///
  /// In zh, this message translates to:
  /// **'補充說明（選填）'**
  String get safetyReportNote;

  /// No description provided for @safetyReportSend.
  ///
  /// In zh, this message translates to:
  /// **'送出檢舉'**
  String get safetyReportSend;

  /// No description provided for @safetyReportSent.
  ///
  /// In zh, this message translates to:
  /// **'檢舉已送出'**
  String get safetyReportSent;

  /// No description provided for @safetyBlock.
  ///
  /// In zh, this message translates to:
  /// **'封鎖'**
  String get safetyBlock;

  /// No description provided for @safetyBlockConfirm.
  ///
  /// In zh, this message translates to:
  /// **'封鎖後，「{name}」將無法加你為好友或查看你的個人頁面，你也不會再看到對方在課程討論中的留言。對方不會收到通知。確定要封鎖嗎？'**
  String safetyBlockConfirm(String name);

  /// No description provided for @safetyBlocked.
  ///
  /// In zh, this message translates to:
  /// **'已封鎖「{name}」'**
  String safetyBlocked(String name);

  /// No description provided for @safetyUnblock.
  ///
  /// In zh, this message translates to:
  /// **'解除封鎖'**
  String get safetyUnblock;

  /// No description provided for @safetyUnblocked.
  ///
  /// In zh, this message translates to:
  /// **'已解除封鎖「{name}」'**
  String safetyUnblocked(String name);

  /// No description provided for @safetyYouBlocked.
  ///
  /// In zh, this message translates to:
  /// **'你已封鎖此使用者'**
  String get safetyYouBlocked;

  /// No description provided for @safetyBlockedListTitle.
  ///
  /// In zh, this message translates to:
  /// **'已封鎖的使用者'**
  String get safetyBlockedListTitle;

  /// No description provided for @safetyBlockedListHint.
  ///
  /// In zh, this message translates to:
  /// **'已封鎖的使用者無法加你為好友或查看你的個人頁面'**
  String get safetyBlockedListHint;

  /// No description provided for @safetyBlockedEmpty.
  ///
  /// In zh, this message translates to:
  /// **'沒有已封鎖的使用者'**
  String get safetyBlockedEmpty;

  /// No description provided for @safetyCourseReports.
  ///
  /// In zh, this message translates to:
  /// **'檢舉'**
  String get safetyCourseReports;

  /// No description provided for @safetyCourseReportsTitle.
  ///
  /// In zh, this message translates to:
  /// **'學生的檢舉'**
  String get safetyCourseReportsTitle;

  /// No description provided for @safetyCourseReportsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有待處理的檢舉'**
  String get safetyCourseReportsEmpty;

  /// No description provided for @safetyResolve.
  ///
  /// In zh, this message translates to:
  /// **'已處理'**
  String get safetyResolve;

  /// No description provided for @safetyReportOfReply.
  ///
  /// In zh, this message translates to:
  /// **'討論留言'**
  String get safetyReportOfReply;

  /// No description provided for @safetyReportOfQuestion.
  ///
  /// In zh, this message translates to:
  /// **'提問牆的提問，請至提問牆查看並隱藏'**
  String get safetyReportOfQuestion;

  /// No description provided for @safetyReportOfUser.
  ///
  /// In zh, this message translates to:
  /// **'使用者'**
  String get safetyReportOfUser;

  /// No description provided for @safetyReplyRemoved.
  ///
  /// In zh, this message translates to:
  /// **'這則留言已刪除'**
  String get safetyReplyRemoved;

  /// No description provided for @safetyOpenTopic.
  ///
  /// In zh, this message translates to:
  /// **'前往討論'**
  String get safetyOpenTopic;

  /// No description provided for @passkeysTitle.
  ///
  /// In zh, this message translates to:
  /// **'通行密鑰'**
  String get passkeysTitle;

  /// No description provided for @passkeysEmpty.
  ///
  /// In zh, this message translates to:
  /// **'尚未註冊通行密鑰'**
  String get passkeysEmpty;

  /// No description provided for @passkeyCreated.
  ///
  /// In zh, this message translates to:
  /// **'建立於 {date}'**
  String passkeyCreated(String date);

  /// No description provided for @passkeyLastUsed.
  ///
  /// In zh, this message translates to:
  /// **'上次使用 {date}'**
  String passkeyLastUsed(String date);

  /// No description provided for @passkeyNeverUsed.
  ///
  /// In zh, this message translates to:
  /// **'從未使用'**
  String get passkeyNeverUsed;

  /// No description provided for @passkeyRenameTitle.
  ///
  /// In zh, this message translates to:
  /// **'重新命名通行密鑰'**
  String get passkeyRenameTitle;

  /// No description provided for @passkeyRemoveTitle.
  ///
  /// In zh, this message translates to:
  /// **'移除通行密鑰'**
  String get passkeyRemoveTitle;

  /// No description provided for @passkeyRemoveConfirm.
  ///
  /// In zh, this message translates to:
  /// **'移除「{name}」後，將無法再以此通行密鑰登入。確定要移除嗎？'**
  String passkeyRemoveConfirm(String name);

  /// No description provided for @passkeyRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除'**
  String get passkeyRemove;

  /// No description provided for @passkeyRenamed.
  ///
  /// In zh, this message translates to:
  /// **'已重新命名通行密鑰'**
  String get passkeyRenamed;

  /// No description provided for @passkeyRemoved.
  ///
  /// In zh, this message translates to:
  /// **'已移除通行密鑰'**
  String get passkeyRemoved;

  /// No description provided for @passkeyAdd.
  ///
  /// In zh, this message translates to:
  /// **'新增通行密鑰'**
  String get passkeyAdd;

  /// No description provided for @passkeyAdded.
  ///
  /// In zh, this message translates to:
  /// **'已新增通行密鑰'**
  String get passkeyAdded;

  /// No description provided for @reauthPasskey.
  ///
  /// In zh, this message translates to:
  /// **'使用通行密鑰'**
  String get reauthPasskey;

  /// No description provided for @err_client_errPasskeyUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'這裡無法使用通行密鑰，請改用其他方式，例如帳號中心。'**
  String get err_client_errPasskeyUnavailable;

  /// No description provided for @err_client_errPasskeyExists.
  ///
  /// In zh, this message translates to:
  /// **'這個裝置已經有這個帳號的通行密鑰。'**
  String get err_client_errPasskeyExists;

  /// No description provided for @liveShowAllResponses.
  ///
  /// In zh, this message translates to:
  /// **'顯示全部（{n}）'**
  String liveShowAllResponses(int n);

  /// No description provided for @liveWallLatest.
  ///
  /// In zh, this message translates to:
  /// **'僅顯示最新 {n} 則（共 {total} 則）'**
  String liveWallLatest(int n, int total);

  /// No description provided for @actNavGrade.
  ///
  /// In zh, this message translates to:
  /// **'檢討與批改'**
  String get actNavGrade;

  /// No description provided for @actNavMonitor.
  ///
  /// In zh, this message translates to:
  /// **'監控'**
  String get actNavMonitor;

  /// No description provided for @actNavStats.
  ///
  /// In zh, this message translates to:
  /// **'統計'**
  String get actNavStats;

  /// No description provided for @actNavLabel.
  ///
  /// In zh, this message translates to:
  /// **'題目頁面'**
  String get actNavLabel;

  /// No description provided for @courseNewAnnouncements.
  ///
  /// In zh, this message translates to:
  /// **'{count} 則新公告'**
  String courseNewAnnouncements(int count);

  /// No description provided for @courseNewMessages.
  ///
  /// In zh, this message translates to:
  /// **'{count} 則新私訊'**
  String courseNewMessages(int count);

  /// No description provided for @courseNewDiscussions.
  ///
  /// In zh, this message translates to:
  /// **'{count} 則新討論'**
  String courseNewDiscussions(int count);

  /// No description provided for @courseNewAssignments.
  ///
  /// In zh, this message translates to:
  /// **'{count} 項待交作業'**
  String courseNewAssignments(int count);

  /// No description provided for @courseNewSeparator.
  ///
  /// In zh, this message translates to:
  /// **'、'**
  String get courseNewSeparator;

  /// No description provided for @actDraftPlayHint.
  ///
  /// In zh, this message translates to:
  /// **'此題目仍為草稿，無法開放作答。請先儲存，儲存完成後即可開放作答。'**
  String get actDraftPlayHint;

  /// No description provided for @actKindAll.
  ///
  /// In zh, this message translates to:
  /// **'全部類型'**
  String get actKindAll;

  /// No description provided for @actSearchEmpty.
  ///
  /// In zh, this message translates to:
  /// **'沒有符合搜尋或篩選條件的題目'**
  String get actSearchEmpty;

  /// No description provided for @studentNoMineClaimed.
  ///
  /// In zh, this message translates to:
  /// **'學號 {no} 為自行填寫，尚未經教師確認。請聯絡教師確認，以免成績無法對應至本人帳號。'**
  String studentNoMineClaimed(String no);

  /// No description provided for @studentNoMineConflict.
  ///
  /// In zh, this message translates to:
  /// **'學號 {no} 與名單中的另一筆資料衝突。請聯絡教師處理，以免成績記錄至其他帳號。'**
  String studentNoMineConflict(String no);

  /// No description provided for @faqStudentTitle.
  ///
  /// In zh, this message translates to:
  /// **'學生常見問題'**
  String get faqStudentTitle;

  /// No description provided for @faqStudentJoinQ.
  ///
  /// In zh, this message translates to:
  /// **'如何加入課程？'**
  String get faqStudentJoinQ;

  /// No description provided for @faqStudentJoinA.
  ///
  /// In zh, this message translates to:
  /// **'請向教師取得加課碼，於首頁或「課程」點選「加入課程」並輸入加課碼。加入時請填寫學校核發的學號，教師將以學號核對名單。'**
  String get faqStudentJoinA;

  /// No description provided for @faqStudentNoQ.
  ///
  /// In zh, this message translates to:
  /// **'學號顯示待確認或衝突時，應如何處理？'**
  String get faqStudentNoQ;

  /// No description provided for @faqStudentNoA.
  ///
  /// In zh, this message translates to:
  /// **'學號僅能由教師確認或更正，請聯絡教師處理。確認前，成績可能無法對應至本人帳號。'**
  String get faqStudentNoA;

  /// No description provided for @faqStudentSebQ.
  ///
  /// In zh, this message translates to:
  /// **'為何考試需要安裝 Safe Exam Browser（SEB）？'**
  String get faqStudentSebQ;

  /// No description provided for @faqStudentSebA.
  ///
  /// In zh, this message translates to:
  /// **'教師已為本次考試啟用考試防護。SEB 將於作答期間限制切換至其他程式與網站。請於考試前安裝並測試開啟；無法安裝時，請事先聯絡教師，勿於開考時才處理。'**
  String get faqStudentSebA;

  /// No description provided for @faqStudentMissingQ.
  ///
  /// In zh, this message translates to:
  /// **'找不到課程或考試時，應如何處理？'**
  String get faqStudentMissingQ;

  /// No description provided for @faqStudentMissingA.
  ///
  /// In zh, this message translates to:
  /// **'請先確認已以加課碼加入正確課程，再查看課程中的「即時」與「考試」。仍未顯示時，請聯絡教師確認課程與開放時間。'**
  String get faqStudentMissingA;

  /// No description provided for @sebGateWhy.
  ///
  /// In zh, this message translates to:
  /// **'教師已為本次考試啟用考試防護，SEB 將於作答期間限制切換至其他程式與網站。請於考試前安裝並測試開啟；無法安裝時，請事先聯絡教師，勿於開考時才處理。'**
  String get sebGateWhy;

  /// No description provided for @emptyClearFilters.
  ///
  /// In zh, this message translates to:
  /// **'清除搜尋與篩選'**
  String get emptyClearFilters;

  /// No description provided for @emptyStudentExamHint.
  ///
  /// In zh, this message translates to:
  /// **'考試開始前，請確認已加入正確課程。'**
  String get emptyStudentExamHint;

  /// No description provided for @emptyNoPermissionHint.
  ///
  /// In zh, this message translates to:
  /// **'如需使用此頁面，請聯絡課程教師。'**
  String get emptyNoPermissionHint;

  /// No description provided for @emptyHiddenHint.
  ///
  /// In zh, this message translates to:
  /// **'對方公開後，才能查看此內容。'**
  String get emptyHiddenHint;

  /// No description provided for @emptyGoRoster.
  ///
  /// In zh, this message translates to:
  /// **'前往名單'**
  String get emptyGoRoster;

  /// No description provided for @emptyRosterHint.
  ///
  /// In zh, this message translates to:
  /// **'請至「學生與成績」的「學生名單」匯入名單或加入學生。'**
  String get emptyRosterHint;

  /// No description provided for @emptyEndedHint.
  ///
  /// In zh, this message translates to:
  /// **'本次作答已結束。結果公布後，可於課程中查看。'**
  String get emptyEndedHint;

  /// No description provided for @emptyNotFoundHint.
  ///
  /// In zh, this message translates to:
  /// **'請確認連結是否正確，或返回上一頁。'**
  String get emptyNotFoundHint;

  /// No description provided for @emptyTimetableStudentHint.
  ///
  /// In zh, this message translates to:
  /// **'加入課程後，上課時間將顯示於此。'**
  String get emptyTimetableStudentHint;

  /// No description provided for @teacherApplyConfirmMessage.
  ///
  /// In zh, this message translates to:
  /// **'確定要成為教師嗎？若需要審核，通過後才會啟用教師身分。'**
  String get teacherApplyConfirmMessage;

  /// No description provided for @gradeNotReleased.
  ///
  /// In zh, this message translates to:
  /// **'教師尚未開放平時成績。開放後，成績將顯示於此。'**
  String get gradeNotReleased;

  /// No description provided for @gradeLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'平時成績讀取失敗。請檢查網路連線後重試。'**
  String get gradeLoadFailed;

  /// No description provided for @onboardingStepCreateHint.
  ///
  /// In zh, this message translates to:
  /// **'建立課程後，即可匯入名單並開放學生加入。'**
  String get onboardingStepCreateHint;

  /// No description provided for @onboardingStepDone.
  ///
  /// In zh, this message translates to:
  /// **'已完成'**
  String get onboardingStepDone;

  /// No description provided for @courseRemovedTitle.
  ///
  /// In zh, this message translates to:
  /// **'本課程已不存在'**
  String get courseRemovedTitle;

  /// No description provided for @courseRemovedHint.
  ///
  /// In zh, this message translates to:
  /// **'本課程可能已被刪除。請回到課程列表，選擇其他課程。'**
  String get courseRemovedHint;

  /// No description provided for @courseForbiddenTitle.
  ///
  /// In zh, this message translates to:
  /// **'你已無法存取本課程'**
  String get courseForbiddenTitle;

  /// No description provided for @courseForbiddenHint.
  ///
  /// In zh, this message translates to:
  /// **'你的課程權限可能已被移除。如需恢復存取，請聯絡課程教師。'**
  String get courseForbiddenHint;

  /// No description provided for @sebApplyPrevious.
  ///
  /// In zh, this message translates to:
  /// **'套用上一份考卷的設定'**
  String get sebApplyPrevious;

  /// No description provided for @sebApplyPreviousHint.
  ///
  /// In zh, this message translates to:
  /// **'套用後請確認設定，再儲存。密碼與金鑰不會套用。'**
  String get sebApplyPreviousHint;

  /// No description provided for @sebPreviousApplied.
  ///
  /// In zh, this message translates to:
  /// **'已套用上一份考卷的設定。請確認後儲存。'**
  String get sebPreviousApplied;

  /// No description provided for @sebAdvanced.
  ///
  /// In zh, this message translates to:
  /// **'進階設定'**
  String get sebAdvanced;

  /// No description provided for @sebAdvancedHint.
  ///
  /// In zh, this message translates to:
  /// **'驗證方式、Safe Exam Browser 功能與其他選項。'**
  String get sebAdvancedHint;

  /// No description provided for @statsEmptyGoActivities.
  ///
  /// In zh, this message translates to:
  /// **'前往題目'**
  String get statsEmptyGoActivities;

  /// No description provided for @disabledReasonBusy.
  ///
  /// In zh, this message translates to:
  /// **'處理中，請稍候。'**
  String get disabledReasonBusy;

  /// No description provided for @actSaveDisabledDrawGroups.
  ///
  /// In zh, this message translates to:
  /// **'抽題組設定尚未完成。修正後即可儲存。'**
  String get actSaveDisabledDrawGroups;

  /// No description provided for @formRequired.
  ///
  /// In zh, this message translates to:
  /// **'此欄位為必填'**
  String get formRequired;

  /// No description provided for @appearanceTitle.
  ///
  /// In zh, this message translates to:
  /// **'外觀'**
  String get appearanceTitle;

  /// No description provided for @appearanceLight.
  ///
  /// In zh, this message translates to:
  /// **'淺色'**
  String get appearanceLight;

  /// No description provided for @appearanceDark.
  ///
  /// In zh, this message translates to:
  /// **'深色'**
  String get appearanceDark;

  /// No description provided for @appearanceHint.
  ///
  /// In zh, this message translates to:
  /// **'此設定僅保存在本裝置。'**
  String get appearanceHint;

  /// No description provided for @annDraftSaved.
  ///
  /// In zh, this message translates to:
  /// **'草稿已保存在本裝置。'**
  String get annDraftSaved;

  /// No description provided for @annDraftRestored.
  ///
  /// In zh, this message translates to:
  /// **'已載入本裝置保存的草稿。'**
  String get annDraftRestored;

  /// No description provided for @annDiscardDraft.
  ///
  /// In zh, this message translates to:
  /// **'捨棄草稿'**
  String get annDiscardDraft;

  /// No description provided for @annDraftHint.
  ///
  /// In zh, this message translates to:
  /// **'草稿僅保存標題與內容於本裝置，附件不包含在內。'**
  String get annDraftHint;

  /// No description provided for @hwGradeSaveNext.
  ///
  /// In zh, this message translates to:
  /// **'儲存並批改下一位'**
  String get hwGradeSaveNext;

  /// No description provided for @drawTapToReveal.
  ///
  /// In zh, this message translates to:
  /// **'點選即可直接顯示結果。'**
  String get drawTapToReveal;

  /// No description provided for @errorRequestId.
  ///
  /// In zh, this message translates to:
  /// **'請求編號：{id}'**
  String errorRequestId(String id);

  /// No description provided for @notificationsTitle.
  ///
  /// In zh, this message translates to:
  /// **'通知'**
  String get notificationsTitle;

  /// No description provided for @notificationsUnreadLabel.
  ///
  /// In zh, this message translates to:
  /// **'通知，有未讀通知'**
  String get notificationsUnreadLabel;

  /// No description provided for @notificationsMarkAllRead.
  ///
  /// In zh, this message translates to:
  /// **'全部標為已讀'**
  String get notificationsMarkAllRead;

  /// No description provided for @notificationsAllRead.
  ///
  /// In zh, this message translates to:
  /// **'已全部標為已讀'**
  String get notificationsAllRead;

  /// No description provided for @notificationsFilterAll.
  ///
  /// In zh, this message translates to:
  /// **'全部'**
  String get notificationsFilterAll;

  /// No description provided for @notificationsFilterUnread.
  ///
  /// In zh, this message translates to:
  /// **'未讀'**
  String get notificationsFilterUnread;

  /// No description provided for @notificationsFilterRead.
  ///
  /// In zh, this message translates to:
  /// **'已讀'**
  String get notificationsFilterRead;

  /// No description provided for @notificationsAllCourses.
  ///
  /// In zh, this message translates to:
  /// **'全部課程'**
  String get notificationsAllCourses;

  /// No description provided for @notificationsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有通知'**
  String get notificationsEmpty;

  /// No description provided for @notificationsEmptyUnread.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有未讀通知'**
  String get notificationsEmptyUnread;

  /// No description provided for @notificationsEmptyRead.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有已讀通知'**
  String get notificationsEmptyRead;

  /// No description provided for @notifyPushEnabled.
  ///
  /// In zh, this message translates to:
  /// **'推播通知'**
  String get notifyPushEnabled;

  /// No description provided for @notifyPushEnabledHint.
  ///
  /// In zh, this message translates to:
  /// **'關閉後，此帳號將不再接收推播通知。通知仍會保留於通知中心。'**
  String get notifyPushEnabledHint;

  /// No description provided for @autoUpdateStopped.
  ///
  /// In zh, this message translates to:
  /// **'已停止自動更新'**
  String get autoUpdateStopped;

  /// No description provided for @courseTermsLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'無法載入學期選項'**
  String get courseTermsLoadFailed;

  /// No description provided for @navQuestions.
  ///
  /// In zh, this message translates to:
  /// **'練習'**
  String get navQuestions;

  /// No description provided for @questionsReview.
  ///
  /// In zh, this message translates to:
  /// **'錯題複習'**
  String get questionsReview;

  /// No description provided for @questionsMine.
  ///
  /// In zh, this message translates to:
  /// **'我的題目'**
  String get questionsMine;

  /// No description provided for @qsetEmpty.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有題目集'**
  String get qsetEmpty;

  /// No description provided for @qsetEmptyHint.
  ///
  /// In zh, this message translates to:
  /// **'建立題目，或匯入 Excel、CSV、QTI 檔案，即可在此練習。除非開啟分享，題目集僅本人可見。'**
  String get qsetEmptyHint;

  /// No description provided for @qsetEmptyHintTeacher.
  ///
  /// In zh, this message translates to:
  /// **'建立題目，或匯入 Excel、CSV、QTI 檔案，之後可選擇題目加入課程。除非開啟分享，題目集僅本人可見。'**
  String get qsetEmptyHintTeacher;

  /// No description provided for @qsetImport.
  ///
  /// In zh, this message translates to:
  /// **'匯入題目'**
  String get qsetImport;

  /// No description provided for @qsetNew.
  ///
  /// In zh, this message translates to:
  /// **'新增空白題目集'**
  String get qsetNew;

  /// No description provided for @qsetName.
  ///
  /// In zh, this message translates to:
  /// **'題目集名稱'**
  String get qsetName;

  /// No description provided for @qsetNameRequired.
  ///
  /// In zh, this message translates to:
  /// **'請輸入名稱'**
  String get qsetNameRequired;

  /// No description provided for @qsetRename.
  ///
  /// In zh, this message translates to:
  /// **'重新命名題目集'**
  String get qsetRename;

  /// No description provided for @qsetMenu.
  ///
  /// In zh, this message translates to:
  /// **'「{title}」的更多操作'**
  String qsetMenu(String title);

  /// No description provided for @qsetCount.
  ///
  /// In zh, this message translates to:
  /// **'{n} 題'**
  String qsetCount(int n);

  /// No description provided for @qsetUpdated.
  ///
  /// In zh, this message translates to:
  /// **'更新於 {date}'**
  String qsetUpdated(String date);

  /// No description provided for @qsetDeleteTitle.
  ///
  /// In zh, this message translates to:
  /// **'刪除題目集'**
  String get qsetDeleteTitle;

  /// No description provided for @qsetDeleteMessage.
  ///
  /// In zh, this message translates to:
  /// **'將刪除「{title}」與練習結果，無法復原。已加入課程的題目不受影響。確定要刪除嗎？'**
  String qsetDeleteMessage(String title);

  /// No description provided for @qsetDeleted.
  ///
  /// In zh, this message translates to:
  /// **'已刪除題目集'**
  String get qsetDeleted;

  /// No description provided for @qsetImportLimits.
  ///
  /// In zh, this message translates to:
  /// **'每個檔案最多 {rows} 題、每份題目集最多 {max} 題；試算表最大 1 MB（CSV 請以 UTF-8 儲存），QTI 或 .zip 最大 20 MB。'**
  String qsetImportLimits(int rows, int max);

  /// No description provided for @qsetImportQtiHint.
  ///
  /// In zh, this message translates to:
  /// **'也可匯入 QTI 3.0、2.x 與 1.2 題庫（.zip 或單一 .xml），支援單選、多選、是非、填充與簡答。圖片會一起匯入。'**
  String get qsetImportQtiHint;

  /// No description provided for @qsetOpen.
  ///
  /// In zh, this message translates to:
  /// **'開啟題目集'**
  String get qsetOpen;

  /// No description provided for @qsetEmptyItems.
  ///
  /// In zh, this message translates to:
  /// **'此題目集沒有題目'**
  String get qsetEmptyItems;

  /// No description provided for @qsetAddQuestion.
  ///
  /// In zh, this message translates to:
  /// **'新增題目'**
  String get qsetAddQuestion;

  /// No description provided for @qsetEditQuestion.
  ///
  /// In zh, this message translates to:
  /// **'編輯題目'**
  String get qsetEditQuestion;

  /// No description provided for @qsetEditQuestionAt.
  ///
  /// In zh, this message translates to:
  /// **'編輯第 {n} 題'**
  String qsetEditQuestionAt(int n);

  /// No description provided for @qsetDeleteQuestion.
  ///
  /// In zh, this message translates to:
  /// **'刪除題目'**
  String get qsetDeleteQuestion;

  /// No description provided for @qsetDeleteQuestionMessage.
  ///
  /// In zh, this message translates to:
  /// **'將從題目集刪除此題與其練習結果，無法復原。確定要刪除嗎？'**
  String get qsetDeleteQuestionMessage;

  /// No description provided for @qsetPictureLimit.
  ///
  /// In zh, this message translates to:
  /// **'題目集的圖片數量超過上限（{max} 張）'**
  String qsetPictureLimit(int max);

  /// No description provided for @qsetPicturesFull.
  ///
  /// In zh, this message translates to:
  /// **'題目集圖片的空間已滿，請先移除不需要的圖片'**
  String get qsetPicturesFull;

  /// No description provided for @qsetPicturesBusy.
  ///
  /// In zh, this message translates to:
  /// **'未完成的上傳過多，請稍後再試'**
  String get qsetPicturesBusy;

  /// No description provided for @qsetPicturePending.
  ///
  /// In zh, this message translates to:
  /// **'圖片上傳完成後才能儲存；上傳失敗的請重試或移除。'**
  String get qsetPicturePending;

  /// No description provided for @qsetPart.
  ///
  /// In zh, this message translates to:
  /// **'部分／章節'**
  String get qsetPart;

  /// No description provided for @qsetPartNone.
  ///
  /// In zh, this message translates to:
  /// **'未分部分'**
  String get qsetPartNone;

  /// No description provided for @qsetPartHeading.
  ///
  /// In zh, this message translates to:
  /// **'{name}（{n} 題）'**
  String qsetPartHeading(String name, int n);

  /// No description provided for @qsetPartJump.
  ///
  /// In zh, this message translates to:
  /// **'跳到部分'**
  String get qsetPartJump;

  /// No description provided for @qsetPartRename.
  ///
  /// In zh, this message translates to:
  /// **'重新命名這個部分'**
  String get qsetPartRename;

  /// No description provided for @qsetPartsAll.
  ///
  /// In zh, this message translates to:
  /// **'全部'**
  String get qsetPartsAll;

  /// No description provided for @qsetPracticeParts.
  ///
  /// In zh, this message translates to:
  /// **'練習所選部分（{n} 題）'**
  String qsetPracticeParts(int n);

  /// No description provided for @qsetClearNotice.
  ///
  /// In zh, this message translates to:
  /// **'已超過一年未開啟，將於 {date} 清除。開啟一次即可保留。'**
  String qsetClearNotice(String date);

  /// No description provided for @qsetAddPictures.
  ///
  /// In zh, this message translates to:
  /// **'會一併複製 {n} 張圖片'**
  String qsetAddPictures(int n);

  /// No description provided for @qsetAddMax.
  ///
  /// In zh, this message translates to:
  /// **'一次最多加入 {n} 題'**
  String qsetAddMax(int n);

  /// No description provided for @qsetFull.
  ///
  /// In zh, this message translates to:
  /// **'每份題目集最多 {max} 題'**
  String qsetFull(int max);

  /// No description provided for @qsetConflict.
  ///
  /// In zh, this message translates to:
  /// **'此題目集已在其他地方修改，畫面已更新為最新內容。請確認後再儲存一次。'**
  String get qsetConflict;

  /// No description provided for @qsetPractice.
  ///
  /// In zh, this message translates to:
  /// **'練習'**
  String get qsetPractice;

  /// No description provided for @qsetPracticeAll.
  ///
  /// In zh, this message translates to:
  /// **'全部（{n}）'**
  String qsetPracticeAll(int n);

  /// No description provided for @qsetPracticeWrong.
  ///
  /// In zh, this message translates to:
  /// **'答錯題目（{n}）'**
  String qsetPracticeWrong(int n);

  /// No description provided for @qsetShuffle.
  ///
  /// In zh, this message translates to:
  /// **'隨機順序'**
  String get qsetShuffle;

  /// No description provided for @qsetLastRight.
  ///
  /// In zh, this message translates to:
  /// **'上次答對'**
  String get qsetLastRight;

  /// No description provided for @qsetLastWrong.
  ///
  /// In zh, this message translates to:
  /// **'上次答錯'**
  String get qsetLastWrong;

  /// No description provided for @qsetNoKey.
  ///
  /// In zh, this message translates to:
  /// **'無正確答案'**
  String get qsetNoKey;

  /// No description provided for @qsetAccepted.
  ///
  /// In zh, this message translates to:
  /// **'可接受的答案：{answers}'**
  String qsetAccepted(String answers);

  /// No description provided for @qsetYourAnswer.
  ///
  /// In zh, this message translates to:
  /// **'你的答案'**
  String get qsetYourAnswer;

  /// No description provided for @qsetUnscored.
  ///
  /// In zh, this message translates to:
  /// **'此題沒有正確答案，不計對錯'**
  String get qsetUnscored;

  /// No description provided for @qsetSelfAssess.
  ///
  /// In zh, this message translates to:
  /// **'此題沒有正確答案，請自行判斷是否答對'**
  String get qsetSelfAssess;

  /// No description provided for @qsetIWasRight.
  ///
  /// In zh, this message translates to:
  /// **'我答對了'**
  String get qsetIWasRight;

  /// No description provided for @qsetIWasWrong.
  ///
  /// In zh, this message translates to:
  /// **'我答錯了'**
  String get qsetIWasWrong;

  /// No description provided for @qsetSkip.
  ///
  /// In zh, this message translates to:
  /// **'略過'**
  String get qsetSkip;

  /// No description provided for @qsetFinish.
  ///
  /// In zh, this message translates to:
  /// **'完成練習'**
  String get qsetFinish;

  /// No description provided for @qsetEndPractice.
  ///
  /// In zh, this message translates to:
  /// **'結束練習'**
  String get qsetEndPractice;

  /// No description provided for @qsetProgress.
  ///
  /// In zh, this message translates to:
  /// **'第 {i} 題，共 {n} 題'**
  String qsetProgress(int i, int n);

  /// No description provided for @qsetResultTitle.
  ///
  /// In zh, this message translates to:
  /// **'練習完成'**
  String get qsetResultTitle;

  /// No description provided for @qsetResult.
  ///
  /// In zh, this message translates to:
  /// **'答對 {right} 題，共 {scored} 題計分'**
  String qsetResult(int right, int scored);

  /// No description provided for @qsetResultNone.
  ///
  /// In zh, this message translates to:
  /// **'此次沒有計分的題目'**
  String get qsetResultNone;

  /// No description provided for @qsetSaving.
  ///
  /// In zh, this message translates to:
  /// **'正在儲存練習結果'**
  String get qsetSaving;

  /// No description provided for @qsetSaved.
  ///
  /// In zh, this message translates to:
  /// **'練習結果已儲存'**
  String get qsetSaved;

  /// No description provided for @qsetSaveFailed.
  ///
  /// In zh, this message translates to:
  /// **'練習結果未能儲存'**
  String get qsetSaveFailed;

  /// No description provided for @qsetPracticeWrongAgain.
  ///
  /// In zh, this message translates to:
  /// **'重新練習答錯題目'**
  String get qsetPracticeWrongAgain;

  /// No description provided for @qsetBackToSet.
  ///
  /// In zh, this message translates to:
  /// **'返回題目集'**
  String get qsetBackToSet;

  /// No description provided for @qsetCorrectAnswers.
  ///
  /// In zh, this message translates to:
  /// **'可接受的答案'**
  String get qsetCorrectAnswers;

  /// No description provided for @qsetCorrectAnswersHint.
  ///
  /// In zh, this message translates to:
  /// **'每行輸入一個答案，不分大小寫；留空則於練習時自行判斷對錯。'**
  String get qsetCorrectAnswersHint;

  /// No description provided for @qsetCorrectOption.
  ///
  /// In zh, this message translates to:
  /// **'選項 {letter} 為正確答案'**
  String qsetCorrectOption(String letter);

  /// No description provided for @qsetRemoveOption.
  ///
  /// In zh, this message translates to:
  /// **'移除選項 {letter}'**
  String qsetRemoveOption(String letter);

  /// No description provided for @qsetTooManyAnswers.
  ///
  /// In zh, this message translates to:
  /// **'最多 {max} 個可接受的答案'**
  String qsetTooManyAnswers(int max);

  /// No description provided for @qsetShare.
  ///
  /// In zh, this message translates to:
  /// **'分享'**
  String get qsetShare;

  /// No description provided for @qsetShared.
  ///
  /// In zh, this message translates to:
  /// **'分享中'**
  String get qsetShared;

  /// No description provided for @qsetShareTitle.
  ///
  /// In zh, this message translates to:
  /// **'分享題目集'**
  String get qsetShareTitle;

  /// No description provided for @qsetShareIntro.
  ///
  /// In zh, this message translates to:
  /// **'任何取得分享連結或 QR code 並登入的使用者，皆可查看你的名稱與所有題目，並儲存包含答案的副本。'**
  String get qsetShareIntro;

  /// No description provided for @qsetShareCopies.
  ///
  /// In zh, this message translates to:
  /// **'副本各自獨立：後續修改不會同步至副本；停止分享後，已儲存的副本仍會保留。'**
  String get qsetShareCopies;

  /// No description provided for @qsetShareStart.
  ///
  /// In zh, this message translates to:
  /// **'開啟分享'**
  String get qsetShareStart;

  /// No description provided for @qsetShareQr.
  ///
  /// In zh, this message translates to:
  /// **'題目集分享連結的 QR code'**
  String get qsetShareQr;

  /// No description provided for @qsetShareRenew.
  ///
  /// In zh, this message translates to:
  /// **'換新連結'**
  String get qsetShareRenew;

  /// No description provided for @qsetShareRenewConfirm.
  ///
  /// In zh, this message translates to:
  /// **'目前的連結與 QR code 將立即失效。確定要換新連結嗎？'**
  String get qsetShareRenewConfirm;

  /// No description provided for @qsetShareRenewed.
  ///
  /// In zh, this message translates to:
  /// **'已換新連結'**
  String get qsetShareRenewed;

  /// No description provided for @qsetShareStop.
  ///
  /// In zh, this message translates to:
  /// **'停止分享'**
  String get qsetShareStop;

  /// No description provided for @qsetShareStopConfirm.
  ///
  /// In zh, this message translates to:
  /// **'連結與 QR code 將立即失效；再次開啟分享時會產生新連結，已儲存的副本不受影響。確定要停止分享嗎？'**
  String get qsetShareStopConfirm;

  /// No description provided for @qsetShareStopped.
  ///
  /// In zh, this message translates to:
  /// **'已停止分享'**
  String get qsetShareStopped;

  /// No description provided for @sharedSetTitle.
  ///
  /// In zh, this message translates to:
  /// **'分享的題目集'**
  String get sharedSetTitle;

  /// No description provided for @sharedSetBy.
  ///
  /// In zh, this message translates to:
  /// **'{name} 分享'**
  String sharedSetBy(String name);

  /// No description provided for @sharedSetHint.
  ///
  /// In zh, this message translates to:
  /// **'儲存副本後即可練習，答案會包含在副本中。副本由你自行管理，與原題目集互不影響。'**
  String get sharedSetHint;

  /// No description provided for @sharedSetSave.
  ///
  /// In zh, this message translates to:
  /// **'儲存至我的題目集'**
  String get sharedSetSave;

  /// No description provided for @sharedSetSaved.
  ///
  /// In zh, this message translates to:
  /// **'已儲存至我的題目集'**
  String get sharedSetSaved;

  /// No description provided for @sharedSetGoneHint.
  ///
  /// In zh, this message translates to:
  /// **'請向分享的人索取新的連結。'**
  String get sharedSetGoneHint;

  /// No description provided for @safetyReportSet.
  ///
  /// In zh, this message translates to:
  /// **'檢舉這份題目集'**
  String get safetyReportSet;

  /// No description provided for @qsetAddToCourse.
  ///
  /// In zh, this message translates to:
  /// **'加入課程'**
  String get qsetAddToCourse;

  /// No description provided for @qsetSelectQuestions.
  ///
  /// In zh, this message translates to:
  /// **'選擇題目'**
  String get qsetSelectQuestions;

  /// No description provided for @qsetSelected.
  ///
  /// In zh, this message translates to:
  /// **'已選 {n} 題'**
  String qsetSelected(int n);

  /// No description provided for @qsetSelectAll.
  ///
  /// In zh, this message translates to:
  /// **'全選'**
  String get qsetSelectAll;

  /// No description provided for @qsetSelectNone.
  ///
  /// In zh, this message translates to:
  /// **'取消全選'**
  String get qsetSelectNone;

  /// No description provided for @qsetCourse.
  ///
  /// In zh, this message translates to:
  /// **'課程'**
  String get qsetCourse;

  /// No description provided for @qsetChapterNone.
  ///
  /// In zh, this message translates to:
  /// **'不指定章節'**
  String get qsetChapterNone;

  /// No description provided for @qsetChapterLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'無法載入章節，仍可加入但不指定章節'**
  String get qsetChapterLoadFailed;

  /// No description provided for @qsetAdd.
  ///
  /// In zh, this message translates to:
  /// **'加入 {n} 題'**
  String qsetAdd(int n);

  /// No description provided for @qsetAdded.
  ///
  /// In zh, this message translates to:
  /// **'已將 {n} 題加入「{course}」'**
  String qsetAdded(int n, String course);

  /// No description provided for @qsetKeysDropped.
  ///
  /// In zh, this message translates to:
  /// **'其中 {n} 題問答題的可接受答案未帶入，只有考卷能設定問答題的答案。'**
  String qsetKeysDropped(int n);

  /// No description provided for @qsetOpenBank.
  ///
  /// In zh, this message translates to:
  /// **'前往課程題庫'**
  String get qsetOpenBank;

  /// No description provided for @qsetHistory.
  ///
  /// In zh, this message translates to:
  /// **'練習紀錄'**
  String get qsetHistory;

  /// No description provided for @qsetHistoryScore.
  ///
  /// In zh, this message translates to:
  /// **'{right}／{scored} 題，{percent}%'**
  String qsetHistoryScore(int right, int scored, int percent);

  /// No description provided for @qsetHistoryOnlyWrong.
  ///
  /// In zh, this message translates to:
  /// **'僅練習答錯題目'**
  String get qsetHistoryOnlyWrong;

  /// No description provided for @qsetHistoryViaAi.
  ///
  /// In zh, this message translates to:
  /// **'透過 AI 工具'**
  String get qsetHistoryViaAi;

  /// No description provided for @qsetHistoryAll.
  ///
  /// In zh, this message translates to:
  /// **'顯示全部（{n}）'**
  String qsetHistoryAll(int n);

  /// No description provided for @qsetHistoryLess.
  ///
  /// In zh, this message translates to:
  /// **'收合'**
  String get qsetHistoryLess;

  /// No description provided for @qsetNoneMissed.
  ///
  /// In zh, this message translates to:
  /// **'沒有答錯的題目'**
  String get qsetNoneMissed;

  /// No description provided for @err_aiChanges_errAlreadyUndone.
  ///
  /// In zh, this message translates to:
  /// **'此修改已還原'**
  String get err_aiChanges_errAlreadyUndone;

  /// No description provided for @err_aiChanges_errCannotUndo.
  ///
  /// In zh, this message translates to:
  /// **'這項修改無法還原'**
  String get err_aiChanges_errCannotUndo;

  /// No description provided for @err_aiChanges_errChangedSince.
  ///
  /// In zh, this message translates to:
  /// **'此項目之後又有修改，還原將覆蓋較新的內容，因此未還原。若較新的修改也來自 AI 工具，請先還原該項修改。'**
  String get err_aiChanges_errChangedSince;

  /// No description provided for @err_aiChanges_errUndoFailed.
  ///
  /// In zh, this message translates to:
  /// **'無法還原這項修改，內容維持不變'**
  String get err_aiChanges_errUndoFailed;

  /// No description provided for @aiNoticeTitle.
  ///
  /// In zh, this message translates to:
  /// **'透過 AI 工具（MCP）修改'**
  String get aiNoticeTitle;

  /// No description provided for @aiNoticeMeta.
  ///
  /// In zh, this message translates to:
  /// **'{count} 項 · 最後修改 {time}'**
  String aiNoticeMeta(int count, String time);

  /// No description provided for @aiNoticeMetaBy.
  ///
  /// In zh, this message translates to:
  /// **'{count} 項 · {name}最後修改於 {time}'**
  String aiNoticeMetaBy(int count, String name, String time);

  /// No description provided for @aiNoticeShow.
  ///
  /// In zh, this message translates to:
  /// **'查看修改'**
  String get aiNoticeShow;

  /// No description provided for @aiNoticeClose.
  ///
  /// In zh, this message translates to:
  /// **'關閉提示'**
  String get aiNoticeClose;

  /// No description provided for @aiActionCreate.
  ///
  /// In zh, this message translates to:
  /// **'已新增'**
  String get aiActionCreate;

  /// No description provided for @aiActionEdit.
  ///
  /// In zh, this message translates to:
  /// **'已編輯'**
  String get aiActionEdit;

  /// No description provided for @aiActionDelete.
  ///
  /// In zh, this message translates to:
  /// **'已刪除'**
  String get aiActionDelete;

  /// No description provided for @aiUndo.
  ///
  /// In zh, this message translates to:
  /// **'還原'**
  String get aiUndo;

  /// No description provided for @aiUndone.
  ///
  /// In zh, this message translates to:
  /// **'已還原'**
  String get aiUndone;

  /// No description provided for @aiCannotUndo.
  ///
  /// In zh, this message translates to:
  /// **'無法還原'**
  String get aiCannotUndo;

  /// No description provided for @aiUndoTitle.
  ///
  /// In zh, this message translates to:
  /// **'還原這項修改？'**
  String get aiUndoTitle;

  /// No description provided for @aiUndoCreate.
  ///
  /// In zh, this message translates to:
  /// **'「{title}」由 AI 工具新增，還原後將會移除。'**
  String aiUndoCreate(String title);

  /// No description provided for @aiUndoEdit.
  ///
  /// In zh, this message translates to:
  /// **'「{title}」將恢復為修改前的內容：'**
  String aiUndoEdit(String title);

  /// No description provided for @aiUndoDelete.
  ///
  /// In zh, this message translates to:
  /// **'「{title}」將恢復為刪除前的內容：'**
  String aiUndoDelete(String title);

  /// No description provided for @aiDismissTitle.
  ///
  /// In zh, this message translates to:
  /// **'關閉提示？'**
  String get aiDismissTitle;

  /// No description provided for @aiDismissMessage.
  ///
  /// In zh, this message translates to:
  /// **'{count} 項修改將維持不變。關閉後，你的所有裝置都不再顯示此提示，直到 AI 工具有新的修改。'**
  String aiDismissMessage(int count);

  /// No description provided for @aiMark.
  ///
  /// In zh, this message translates to:
  /// **'透過 AI 工具（MCP）修改 · {time}'**
  String aiMark(String time);

  /// No description provided for @aiValueEmpty.
  ///
  /// In zh, this message translates to:
  /// **'（空白）'**
  String get aiValueEmpty;

  /// No description provided for @aiValueMany.
  ///
  /// In zh, this message translates to:
  /// **'{count} 項'**
  String aiValueMany(int count);

  /// No description provided for @aiValueMore.
  ///
  /// In zh, this message translates to:
  /// **'還有 {count} 位'**
  String aiValueMore(int count);

  /// No description provided for @aiValueYes.
  ///
  /// In zh, this message translates to:
  /// **'是'**
  String get aiValueYes;

  /// No description provided for @aiValueNo.
  ///
  /// In zh, this message translates to:
  /// **'否'**
  String get aiValueNo;

  /// No description provided for @aiFieldChange.
  ///
  /// In zh, this message translates to:
  /// **'{field}：{before} → {after}'**
  String aiFieldChange(String field, String before, String after);

  /// No description provided for @aiFieldOnly.
  ///
  /// In zh, this message translates to:
  /// **'{field}：{value}'**
  String aiFieldOnly(String field, String value);

  /// No description provided for @ttHistoryTitle.
  ///
  /// In zh, this message translates to:
  /// **'已刪除與已修改的課程'**
  String get ttHistoryTitle;

  /// No description provided for @ttHistoryHint.
  ///
  /// In zh, this message translates to:
  /// **'自行新增的課程在刪除或修改後保留 30 天，期間內可還原。'**
  String get ttHistoryHint;

  /// No description provided for @ttHistoryEmpty.
  ///
  /// In zh, this message translates to:
  /// **'最近 30 天沒有已刪除或已修改的課程'**
  String get ttHistoryEmpty;

  /// No description provided for @ttHistoryDeletedAt.
  ///
  /// In zh, this message translates to:
  /// **'{time} 刪除'**
  String ttHistoryDeletedAt(String time);

  /// No description provided for @ttHistoryEditedAt.
  ///
  /// In zh, this message translates to:
  /// **'{time} 修改前的內容'**
  String ttHistoryEditedAt(String time);

  /// No description provided for @ttHistoryUntil.
  ///
  /// In zh, this message translates to:
  /// **'可還原至 {date}'**
  String ttHistoryUntil(String date);

  /// No description provided for @ttHistoryRestore.
  ///
  /// In zh, this message translates to:
  /// **'還原'**
  String get ttHistoryRestore;

  /// No description provided for @ttHistoryRestoreDeleted.
  ///
  /// In zh, this message translates to:
  /// **'「{title}」（{when}）將加回課表。'**
  String ttHistoryRestoreDeleted(String title, String when);

  /// No description provided for @ttHistoryRestoreEdited.
  ///
  /// In zh, this message translates to:
  /// **'此課程將還原為「{title}」（{when}）。目前的內容會保留在此清單中。'**
  String ttHistoryRestoreEdited(String title, String when);

  /// No description provided for @ttHistoryRestored.
  ///
  /// In zh, this message translates to:
  /// **'已還原「{title}」'**
  String ttHistoryRestored(String title);

  /// No description provided for @ttHistoryGone.
  ///
  /// In zh, this message translates to:
  /// **'這個版本已無法還原，清單已更新'**
  String get ttHistoryGone;

  /// No description provided for @ttPersonalGone.
  ///
  /// In zh, this message translates to:
  /// **'此課程已不在課表中，課表已更新'**
  String get ttPersonalGone;

  /// No description provided for @aiFieldTitle.
  ///
  /// In zh, this message translates to:
  /// **'名稱'**
  String get aiFieldTitle;

  /// No description provided for @aiFieldBody.
  ///
  /// In zh, this message translates to:
  /// **'內文'**
  String get aiFieldBody;

  /// No description provided for @aiFieldDescription.
  ///
  /// In zh, this message translates to:
  /// **'說明'**
  String get aiFieldDescription;

  /// No description provided for @aiFieldWeekday.
  ///
  /// In zh, this message translates to:
  /// **'星期'**
  String get aiFieldWeekday;

  /// No description provided for @aiFieldPeriodFrom.
  ///
  /// In zh, this message translates to:
  /// **'開始節次'**
  String get aiFieldPeriodFrom;

  /// No description provided for @aiFieldPeriodTo.
  ///
  /// In zh, this message translates to:
  /// **'結束節次'**
  String get aiFieldPeriodTo;

  /// No description provided for @aiFieldLocation.
  ///
  /// In zh, this message translates to:
  /// **'教室'**
  String get aiFieldLocation;

  /// No description provided for @aiFieldTeacher.
  ///
  /// In zh, this message translates to:
  /// **'授課教師'**
  String get aiFieldTeacher;

  /// No description provided for @aiFieldKind.
  ///
  /// In zh, this message translates to:
  /// **'類型'**
  String get aiFieldKind;

  /// No description provided for @aiFieldStatus.
  ///
  /// In zh, this message translates to:
  /// **'狀態'**
  String get aiFieldStatus;

  /// No description provided for @aiFieldDue.
  ///
  /// In zh, this message translates to:
  /// **'截止時間'**
  String get aiFieldDue;

  /// No description provided for @aiFieldOpens.
  ///
  /// In zh, this message translates to:
  /// **'開放時間'**
  String get aiFieldOpens;

  /// No description provided for @aiFieldCloses.
  ///
  /// In zh, this message translates to:
  /// **'結束時間'**
  String get aiFieldCloses;

  /// No description provided for @aiFieldExamAt.
  ///
  /// In zh, this message translates to:
  /// **'考試時間'**
  String get aiFieldExamAt;

  /// No description provided for @aiFieldScore.
  ///
  /// In zh, this message translates to:
  /// **'分數'**
  String get aiFieldScore;

  /// No description provided for @aiFieldMaxScore.
  ///
  /// In zh, this message translates to:
  /// **'滿分'**
  String get aiFieldMaxScore;

  /// No description provided for @aiFieldWeight.
  ///
  /// In zh, this message translates to:
  /// **'比重'**
  String get aiFieldWeight;

  /// No description provided for @aiFieldComment.
  ///
  /// In zh, this message translates to:
  /// **'評語'**
  String get aiFieldComment;

  /// No description provided for @aiFieldLeaveType.
  ///
  /// In zh, this message translates to:
  /// **'假別'**
  String get aiFieldLeaveType;

  /// No description provided for @aiFieldFolder.
  ///
  /// In zh, this message translates to:
  /// **'章節'**
  String get aiFieldFolder;

  /// No description provided for @aiFieldGroup.
  ///
  /// In zh, this message translates to:
  /// **'組別'**
  String get aiFieldGroup;

  /// No description provided for @aiFieldMembers.
  ///
  /// In zh, this message translates to:
  /// **'成員'**
  String get aiFieldMembers;

  /// No description provided for @aiFieldStudentNo.
  ///
  /// In zh, this message translates to:
  /// **'學號'**
  String get aiFieldStudentNo;

  /// No description provided for @aiFieldRole.
  ///
  /// In zh, this message translates to:
  /// **'身分'**
  String get aiFieldRole;

  /// No description provided for @aiFieldSemester.
  ///
  /// In zh, this message translates to:
  /// **'學期'**
  String get aiFieldSemester;

  /// No description provided for @aiFieldPeriods.
  ///
  /// In zh, this message translates to:
  /// **'節次表'**
  String get aiFieldPeriods;

  /// No description provided for @aiFieldMeetings.
  ///
  /// In zh, this message translates to:
  /// **'上課時間'**
  String get aiFieldMeetings;

  /// No description provided for @aiFieldItems.
  ///
  /// In zh, this message translates to:
  /// **'題目'**
  String get aiFieldItems;

  /// No description provided for @aiFieldTags.
  ///
  /// In zh, this message translates to:
  /// **'標籤'**
  String get aiFieldTags;

  /// No description provided for @aiFieldVisible.
  ///
  /// In zh, this message translates to:
  /// **'學生可見'**
  String get aiFieldVisible;

  /// No description provided for @aiFieldPinned.
  ///
  /// In zh, this message translates to:
  /// **'置頂'**
  String get aiFieldPinned;

  /// No description provided for @aiFieldReleased.
  ///
  /// In zh, this message translates to:
  /// **'公布成績'**
  String get aiFieldReleased;

  /// No description provided for @aiFieldDuration.
  ///
  /// In zh, this message translates to:
  /// **'時間長度'**
  String get aiFieldDuration;

  /// No description provided for @aiFieldEnabled.
  ///
  /// In zh, this message translates to:
  /// **'啟用'**
  String get aiFieldEnabled;

  /// No description provided for @aiFieldLanguage.
  ///
  /// In zh, this message translates to:
  /// **'語言'**
  String get aiFieldLanguage;

  /// No description provided for @aiFieldStart.
  ///
  /// In zh, this message translates to:
  /// **'開始日期'**
  String get aiFieldStart;

  /// No description provided for @aiFieldEnd.
  ///
  /// In zh, this message translates to:
  /// **'結束日期'**
  String get aiFieldEnd;

  /// No description provided for @aiFieldOrder.
  ///
  /// In zh, this message translates to:
  /// **'排序'**
  String get aiFieldOrder;

  /// No description provided for @aiFieldInvites.
  ///
  /// In zh, this message translates to:
  /// **'待加入的名單'**
  String get aiFieldInvites;

  /// No description provided for @aiFieldJoinCode.
  ///
  /// In zh, this message translates to:
  /// **'加課碼'**
  String get aiFieldJoinCode;

  /// No description provided for @aiFieldJoinCodeOn.
  ///
  /// In zh, this message translates to:
  /// **'加課碼啟用'**
  String get aiFieldJoinCodeOn;

  /// No description provided for @aiFieldFrozen.
  ///
  /// In zh, this message translates to:
  /// **'名單凍結'**
  String get aiFieldFrozen;

  /// No description provided for @aiFieldItemNo.
  ///
  /// In zh, this message translates to:
  /// **'題號'**
  String get aiFieldItemNo;

  /// No description provided for @aiFieldReason.
  ///
  /// In zh, this message translates to:
  /// **'原因'**
  String get aiFieldReason;

  /// No description provided for @aiFieldNote.
  ///
  /// In zh, this message translates to:
  /// **'備註'**
  String get aiFieldNote;

  /// No description provided for @aiFieldWeights.
  ///
  /// In zh, this message translates to:
  /// **'配分比重'**
  String get aiFieldWeights;

  /// No description provided for @aiFieldRule.
  ///
  /// In zh, this message translates to:
  /// **'預警規則'**
  String get aiFieldRule;

  /// No description provided for @aiFieldShared.
  ///
  /// In zh, this message translates to:
  /// **'分享'**
  String get aiFieldShared;

  /// No description provided for @aiFieldProgress.
  ///
  /// In zh, this message translates to:
  /// **'練習進度'**
  String get aiFieldProgress;

  /// No description provided for @aiFieldSchool.
  ///
  /// In zh, this message translates to:
  /// **'學校'**
  String get aiFieldSchool;

  /// No description provided for @aiFieldItemCount.
  ///
  /// In zh, this message translates to:
  /// **'題數'**
  String get aiFieldItemCount;

  /// No description provided for @aiFieldPush.
  ///
  /// In zh, this message translates to:
  /// **'推播通知'**
  String get aiFieldPush;

  /// No description provided for @aiFieldNotifyPrefs.
  ///
  /// In zh, this message translates to:
  /// **'通知項目'**
  String get aiFieldNotifyPrefs;

  /// No description provided for @aiFieldTimetableVisible.
  ///
  /// In zh, this message translates to:
  /// **'課表公開範圍'**
  String get aiFieldTimetableVisible;

  /// No description provided for @aiFieldFriendRequests.
  ///
  /// In zh, this message translates to:
  /// **'接受好友邀請'**
  String get aiFieldFriendRequests;

  /// No description provided for @aiFieldOpen.
  ///
  /// In zh, this message translates to:
  /// **'開放'**
  String get aiFieldOpen;

  /// No description provided for @aiFieldReplies.
  ///
  /// In zh, this message translates to:
  /// **'開放留言'**
  String get aiFieldReplies;

  /// No description provided for @aiFieldHour.
  ///
  /// In zh, this message translates to:
  /// **'提醒時刻（時）'**
  String get aiFieldHour;

  /// No description provided for @aiFieldBanned.
  ///
  /// In zh, this message translates to:
  /// **'停權'**
  String get aiFieldBanned;

  /// No description provided for @aiFieldArchived.
  ///
  /// In zh, this message translates to:
  /// **'封存'**
  String get aiFieldArchived;

  /// No description provided for @aiFieldNotice.
  ///
  /// In zh, this message translates to:
  /// **'公告'**
  String get aiFieldNotice;

  /// No description provided for @aiFieldOnTime.
  ///
  /// In zh, this message translates to:
  /// **'準時時限（分鐘）'**
  String get aiFieldOnTime;

  /// No description provided for @aiFieldLate.
  ///
  /// In zh, this message translates to:
  /// **'遲到時限（分鐘）'**
  String get aiFieldLate;

  /// No description provided for @aiFieldWeekdays.
  ///
  /// In zh, this message translates to:
  /// **'上課日'**
  String get aiFieldWeekdays;

  /// No description provided for @aiFieldTimeOfDay.
  ///
  /// In zh, this message translates to:
  /// **'點名時間'**
  String get aiFieldTimeOfDay;

  /// No description provided for @aiFieldSettings.
  ///
  /// In zh, this message translates to:
  /// **'設定'**
  String get aiFieldSettings;

  /// No description provided for @aiFieldAuditing.
  ///
  /// In zh, this message translates to:
  /// **'試聽生'**
  String get aiFieldAuditing;

  /// No description provided for @aiFieldRevision.
  ///
  /// In zh, this message translates to:
  /// **'允許修改'**
  String get aiFieldRevision;

  /// No description provided for @aiFieldUntil.
  ///
  /// In zh, this message translates to:
  /// **'期限'**
  String get aiFieldUntil;

  /// No description provided for @aiFieldAutoOpen.
  ///
  /// In zh, this message translates to:
  /// **'自動開放'**
  String get aiFieldAutoOpen;

  /// No description provided for @aiFieldRecordLate.
  ///
  /// In zh, this message translates to:
  /// **'記錄遲到'**
  String get aiFieldRecordLate;

  /// No description provided for @aiFieldOnHome.
  ///
  /// In zh, this message translates to:
  /// **'顯示在學生首頁'**
  String get aiFieldOnHome;

  /// No description provided for @aiFieldRegion.
  ///
  /// In zh, this message translates to:
  /// **'學期地區'**
  String get aiFieldRegion;

  /// No description provided for @aiFieldExtraTime.
  ///
  /// In zh, this message translates to:
  /// **'延長時間（秒）'**
  String get aiFieldExtraTime;

  /// No description provided for @aiFieldTimePercent.
  ///
  /// In zh, this message translates to:
  /// **'作答時間（%）'**
  String get aiFieldTimePercent;

  /// No description provided for @aiFieldMakeupStart.
  ///
  /// In zh, this message translates to:
  /// **'補考開始'**
  String get aiFieldMakeupStart;

  /// No description provided for @aiFieldMakeupEnd.
  ///
  /// In zh, this message translates to:
  /// **'補考結束'**
  String get aiFieldMakeupEnd;

  /// No description provided for @aiFieldDecision.
  ///
  /// In zh, this message translates to:
  /// **'預警決定'**
  String get aiFieldDecision;

  /// No description provided for @aiFieldCareSent.
  ///
  /// In zh, this message translates to:
  /// **'傳送關懷訊息'**
  String get aiFieldCareSent;

  /// No description provided for @aiFieldByHand.
  ///
  /// In zh, this message translates to:
  /// **'人工評分'**
  String get aiFieldByHand;

  /// No description provided for @aiFieldKeyBefore.
  ///
  /// In zh, this message translates to:
  /// **'更正前的答案'**
  String get aiFieldKeyBefore;

  /// No description provided for @aiFieldKeyAfter.
  ///
  /// In zh, this message translates to:
  /// **'更正後的答案'**
  String get aiFieldKeyAfter;

  /// No description provided for @aiFieldCorrection.
  ///
  /// In zh, this message translates to:
  /// **'更正方式'**
  String get aiFieldCorrection;

  /// No description provided for @aiFieldPeer.
  ///
  /// In zh, this message translates to:
  /// **'互評設定'**
  String get aiFieldPeer;

  /// No description provided for @aiFieldExamSettings.
  ///
  /// In zh, this message translates to:
  /// **'考試設定'**
  String get aiFieldExamSettings;

  /// No description provided for @aiFieldRadius.
  ///
  /// In zh, this message translates to:
  /// **'點名範圍（公尺）'**
  String get aiFieldRadius;

  /// No description provided for @aiFieldDrawn.
  ///
  /// In zh, this message translates to:
  /// **'抽出人數'**
  String get aiFieldDrawn;

  /// No description provided for @aiFieldDrawScope.
  ///
  /// In zh, this message translates to:
  /// **'抽籤範圍'**
  String get aiFieldDrawScope;

  /// No description provided for @aiFieldRevealed.
  ///
  /// In zh, this message translates to:
  /// **'公布答案'**
  String get aiFieldRevealed;

  /// No description provided for @aiFieldShowNames.
  ///
  /// In zh, this message translates to:
  /// **'顯示姓名'**
  String get aiFieldShowNames;

  /// No description provided for @aiFieldAnswerMode.
  ///
  /// In zh, this message translates to:
  /// **'作答方式'**
  String get aiFieldAnswerMode;

  /// No description provided for @aiFieldRun.
  ///
  /// In zh, this message translates to:
  /// **'第幾輪'**
  String get aiFieldRun;

  /// No description provided for @aiFieldImagesUntil.
  ///
  /// In zh, this message translates to:
  /// **'照片保留至'**
  String get aiFieldImagesUntil;

  /// No description provided for @aiFieldAnswered.
  ///
  /// In zh, this message translates to:
  /// **'標為已回答'**
  String get aiFieldAnswered;

  /// No description provided for @aiFieldHidden.
  ///
  /// In zh, this message translates to:
  /// **'對學生隱藏'**
  String get aiFieldHidden;

  /// No description provided for @aiFieldReviewStep.
  ///
  /// In zh, this message translates to:
  /// **'複習階段'**
  String get aiFieldReviewStep;

  /// No description provided for @aiFieldUsername.
  ///
  /// In zh, this message translates to:
  /// **'使用者名稱'**
  String get aiFieldUsername;

  /// No description provided for @aiFieldUser.
  ///
  /// In zh, this message translates to:
  /// **'使用者'**
  String get aiFieldUser;

  /// No description provided for @aiFieldNumberState.
  ///
  /// In zh, this message translates to:
  /// **'學號狀態'**
  String get aiFieldNumberState;

  /// No description provided for @aiFieldNumberTaken.
  ///
  /// In zh, this message translates to:
  /// **'加入時已有人使用的學號'**
  String get aiFieldNumberTaken;

  /// No description provided for @aiFieldStudents.
  ///
  /// In zh, this message translates to:
  /// **'學生'**
  String get aiFieldStudents;

  /// No description provided for @aiFieldIndividual.
  ///
  /// In zh, this message translates to:
  /// **'個人作答'**
  String get aiFieldIndividual;

  /// No description provided for @aiFieldDid.
  ///
  /// In zh, this message translates to:
  /// **'動作'**
  String get aiFieldDid;

  /// No description provided for @aiDidClassEnd.
  ///
  /// In zh, this message translates to:
  /// **'結束這堂課'**
  String get aiDidClassEnd;

  /// No description provided for @aiDidFeedback.
  ///
  /// In zh, this message translates to:
  /// **'課堂回饋'**
  String get aiDidFeedback;

  /// No description provided for @aiDidFeedbackReset.
  ///
  /// In zh, this message translates to:
  /// **'清除課堂回饋'**
  String get aiDidFeedbackReset;

  /// No description provided for @aiDidPulse.
  ///
  /// In zh, this message translates to:
  /// **'發起 30 秒理解度調查'**
  String get aiDidPulse;

  /// No description provided for @aiDidPulseEnd.
  ///
  /// In zh, this message translates to:
  /// **'提早結束理解度調查'**
  String get aiDidPulseEnd;

  /// No description provided for @aiDidQa.
  ///
  /// In zh, this message translates to:
  /// **'提問牆'**
  String get aiDidQa;

  /// No description provided for @aiDidQaClear.
  ///
  /// In zh, this message translates to:
  /// **'清空提問牆'**
  String get aiDidQaClear;

  /// No description provided for @aiDidQaQuestion.
  ///
  /// In zh, this message translates to:
  /// **'提問牆上的提問'**
  String get aiDidQaQuestion;

  /// No description provided for @aiDidDraw.
  ///
  /// In zh, this message translates to:
  /// **'抽籤'**
  String get aiDidDraw;

  /// No description provided for @aiDidDiscuss.
  ///
  /// In zh, this message translates to:
  /// **'開始同儕討論'**
  String get aiDidDiscuss;

  /// No description provided for @aiDidRevote.
  ///
  /// In zh, this message translates to:
  /// **'開始第二輪作答'**
  String get aiDidRevote;

  /// No description provided for @aiDidFollowUp.
  ///
  /// In zh, this message translates to:
  /// **'推送延伸題'**
  String get aiDidFollowUp;

  /// No description provided for @aiFieldOther.
  ///
  /// In zh, this message translates to:
  /// **'內容'**
  String get aiFieldOther;

  /// No description provided for @aiTargetTimetable.
  ///
  /// In zh, this message translates to:
  /// **'課表'**
  String get aiTargetTimetable;

  /// No description provided for @aiTargetProfile.
  ///
  /// In zh, this message translates to:
  /// **'個人設定'**
  String get aiTargetProfile;

  /// No description provided for @aiTargetNotifications.
  ///
  /// In zh, this message translates to:
  /// **'通知設定'**
  String get aiTargetNotifications;

  /// No description provided for @aiTargetPeriods.
  ///
  /// In zh, this message translates to:
  /// **'節次表'**
  String get aiTargetPeriods;

  /// No description provided for @aiTargetFriend.
  ///
  /// In zh, this message translates to:
  /// **'好友'**
  String get aiTargetFriend;

  /// No description provided for @aiTargetBlock.
  ///
  /// In zh, this message translates to:
  /// **'封鎖名單'**
  String get aiTargetBlock;

  /// No description provided for @aiTargetCalendar.
  ///
  /// In zh, this message translates to:
  /// **'行事曆訂閱'**
  String get aiTargetCalendar;

  /// No description provided for @aiTargetQuestionSet.
  ///
  /// In zh, this message translates to:
  /// **'題庫'**
  String get aiTargetQuestionSet;

  /// No description provided for @aiTargetReview.
  ///
  /// In zh, this message translates to:
  /// **'複習'**
  String get aiTargetReview;

  /// No description provided for @aiTargetStudyPlan.
  ///
  /// In zh, this message translates to:
  /// **'讀書計畫'**
  String get aiTargetStudyPlan;

  /// No description provided for @aiTargetSubmission.
  ///
  /// In zh, this message translates to:
  /// **'繳交內容'**
  String get aiTargetSubmission;

  /// No description provided for @aiTargetMembership.
  ///
  /// In zh, this message translates to:
  /// **'課程成員身分'**
  String get aiTargetMembership;

  /// No description provided for @aiTargetAnnouncement.
  ///
  /// In zh, this message translates to:
  /// **'公告'**
  String get aiTargetAnnouncement;

  /// No description provided for @aiTargetDiscussion.
  ///
  /// In zh, this message translates to:
  /// **'討論'**
  String get aiTargetDiscussion;

  /// No description provided for @aiTargetMessage.
  ///
  /// In zh, this message translates to:
  /// **'私訊'**
  String get aiTargetMessage;

  /// No description provided for @aiTargetCourse.
  ///
  /// In zh, this message translates to:
  /// **'課程設定'**
  String get aiTargetCourse;

  /// No description provided for @aiTargetFolder.
  ///
  /// In zh, this message translates to:
  /// **'章節'**
  String get aiTargetFolder;

  /// No description provided for @aiTargetActivity.
  ///
  /// In zh, this message translates to:
  /// **'題目或測驗'**
  String get aiTargetActivity;

  /// No description provided for @aiTargetAssignment.
  ///
  /// In zh, this message translates to:
  /// **'作業'**
  String get aiTargetAssignment;

  /// No description provided for @aiTargetGroup.
  ///
  /// In zh, this message translates to:
  /// **'分組'**
  String get aiTargetGroup;

  /// No description provided for @aiTargetMember.
  ///
  /// In zh, this message translates to:
  /// **'學生'**
  String get aiTargetMember;

  /// No description provided for @aiTargetStaff.
  ///
  /// In zh, this message translates to:
  /// **'教學團隊'**
  String get aiTargetStaff;

  /// No description provided for @aiTargetRoster.
  ///
  /// In zh, this message translates to:
  /// **'名單'**
  String get aiTargetRoster;

  /// No description provided for @aiTargetLive.
  ///
  /// In zh, this message translates to:
  /// **'課堂活動'**
  String get aiTargetLive;

  /// No description provided for @aiTargetAttendance.
  ///
  /// In zh, this message translates to:
  /// **'點名'**
  String get aiTargetAttendance;

  /// No description provided for @aiTargetSchedule.
  ///
  /// In zh, this message translates to:
  /// **'點名排程'**
  String get aiTargetSchedule;

  /// No description provided for @aiTargetGrade.
  ///
  /// In zh, this message translates to:
  /// **'成績'**
  String get aiTargetGrade;

  /// No description provided for @aiTargetGradeScheme.
  ///
  /// In zh, this message translates to:
  /// **'成績計算方式'**
  String get aiTargetGradeScheme;

  /// No description provided for @aiTargetAlert.
  ///
  /// In zh, this message translates to:
  /// **'預警'**
  String get aiTargetAlert;

  /// No description provided for @aiTargetAdmin.
  ///
  /// In zh, this message translates to:
  /// **'管理後台'**
  String get aiTargetAdmin;

  /// No description provided for @aiTargetOther.
  ///
  /// In zh, this message translates to:
  /// **'其他'**
  String get aiTargetOther;

  /// No description provided for @aiFieldChanged.
  ///
  /// In zh, this message translates to:
  /// **'{field}：已變更'**
  String aiFieldChanged(String field);

  /// No description provided for @aiFieldPeriodsValue.
  ///
  /// In zh, this message translates to:
  /// **'第 {n} 個節次'**
  String aiFieldPeriodsValue(int n);

  /// No description provided for @importReportHint.
  ///
  /// In zh, this message translates to:
  /// **'致理科技大學教師：請從教師課程資訊系統匯出點名表，支援 Excel、Word、RTF 與 CSV，不支援 PDF；座位表不含學生資料，無法使用。也可匯入 Zuvio 的出缺席檔。班級與出缺席紀錄不會匯入。'**
  String get importReportHint;

  /// No description provided for @importFromChihlee.
  ///
  /// In zh, this message translates to:
  /// **'已從學校報表讀取學號與姓名，班級與出缺席紀錄不會匯入。'**
  String get importFromChihlee;

  /// No description provided for @importFromZuvio.
  ///
  /// In zh, this message translates to:
  /// **'已從 Zuvio 出缺席檔讀取學號與姓名，學校信箱與出缺席紀錄不會匯入。'**
  String get importFromZuvio;

  /// No description provided for @importNoNames.
  ///
  /// In zh, this message translates to:
  /// **'{n} 位學生沒有姓名，將以 Email 開頭的文字顯示。可在檔案中補上姓名後重新匯入。'**
  String importNoNames(int n);

  /// No description provided for @importNoName.
  ///
  /// In zh, this message translates to:
  /// **'沒有姓名，將顯示為「{name}」'**
  String importNoName(String name);

  /// No description provided for @importUnclearNames.
  ///
  /// In zh, this message translates to:
  /// **'有 {n} 位的姓名含有無法辨識的字，以「〓」表示。請在檔案中改正這些姓名，再重新匯入。'**
  String importUnclearNames(int n);

  /// No description provided for @importNameUnclear.
  ///
  /// In zh, this message translates to:
  /// **'姓名含有無法辨識的字'**
  String get importNameUnclear;

  /// No description provided for @v_roster_validation_fileUnreadable.
  ///
  /// In zh, this message translates to:
  /// **'無法讀取這個檔案，請重新下載後再試'**
  String get v_roster_validation_fileUnreadable;

  /// No description provided for @v_roster_validation_fileUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'不支援這種檔案，請改用 Excel、CSV、Word 或 RTF 格式'**
  String get v_roster_validation_fileUnsupported;

  /// No description provided for @v_roster_validation_fileNoStudents.
  ///
  /// In zh, this message translates to:
  /// **'這個檔案沒有學生資料，請改匯出點名表'**
  String get v_roster_validation_fileNoStudents;

  /// No description provided for @importMatchHint.
  ///
  /// In zh, this message translates to:
  /// **'僅含學號的名單會與學生加入課程後自填的學號比對，不會建立帳號。請學生以自己的帳號與加課碼加入。'**
  String get importMatchHint;

  /// No description provided for @matchBanner.
  ///
  /// In zh, this message translates to:
  /// **'此名單僅含學號，因此僅與已加入課程的學生比對，不會建立帳號或邀請。'**
  String get matchBanner;

  /// No description provided for @matchTotalMatched.
  ///
  /// In zh, this message translates to:
  /// **'已確認 {n}'**
  String matchTotalMatched(int n);

  /// No description provided for @matchTotalConfirm.
  ///
  /// In zh, this message translates to:
  /// **'學號姓名相符 {n}'**
  String matchTotalConfirm(int n);

  /// No description provided for @matchTotalNameDiffers.
  ///
  /// In zh, this message translates to:
  /// **'姓名不同 {n}'**
  String matchTotalNameDiffers(int n);

  /// No description provided for @matchTotalNoName.
  ///
  /// In zh, this message translates to:
  /// **'無姓名待核對 {n}'**
  String matchTotalNoName(int n);

  /// No description provided for @matchTotalConflicts.
  ///
  /// In zh, this message translates to:
  /// **'需到名單處理 {n}'**
  String matchTotalConflicts(int n);

  /// No description provided for @matchTotalNotJoined.
  ///
  /// In zh, this message translates to:
  /// **'尚未加入 {n}'**
  String matchTotalNotJoined(int n);

  /// No description provided for @matchStatusMatched.
  ///
  /// In zh, this message translates to:
  /// **'學號已確認過'**
  String get matchStatusMatched;

  /// No description provided for @matchStatusConfirm.
  ///
  /// In zh, this message translates to:
  /// **'學號與姓名相符'**
  String get matchStatusConfirm;

  /// No description provided for @matchStatusNameDiffers.
  ///
  /// In zh, this message translates to:
  /// **'姓名不同，帳號顯示為「{name}」。請確認是同一人再勾選。'**
  String matchStatusNameDiffers(String name);

  /// No description provided for @matchStatusNoName.
  ///
  /// In zh, this message translates to:
  /// **'名單沒有姓名，請核對'**
  String get matchStatusNoName;

  /// No description provided for @matchStatusConflict.
  ///
  /// In zh, this message translates to:
  /// **'可能有多位學生使用此學號或姓名，請至名單處理'**
  String get matchStatusConflict;

  /// No description provided for @matchStatusNotJoined.
  ///
  /// In zh, this message translates to:
  /// **'尚未加入課程，或尚未填寫學號'**
  String get matchStatusNotJoined;

  /// No description provided for @matchSelectDiffers.
  ///
  /// In zh, this message translates to:
  /// **'全選姓名不同的 {n} 位'**
  String matchSelectDiffers(int n);

  /// No description provided for @matchSelectNoName.
  ///
  /// In zh, this message translates to:
  /// **'全選無姓名的 {n} 位'**
  String matchSelectNoName(int n);

  /// No description provided for @matchConfirmButton.
  ///
  /// In zh, this message translates to:
  /// **'確認 {n} 位的學號'**
  String matchConfirmButton(int n);

  /// No description provided for @matchGroupsButton.
  ///
  /// In zh, this message translates to:
  /// **'套用組別'**
  String get matchGroupsButton;

  /// No description provided for @matchMissingNote.
  ///
  /// In zh, this message translates to:
  /// **'學生可能尚未填寫學號、填寫有誤，或不在此名單中。此處不會移除任何人。'**
  String get matchMissingNote;

  /// No description provided for @matchDone.
  ///
  /// In zh, this message translates to:
  /// **'已確認 {n} 位學生的學號'**
  String matchDone(int n);

  /// No description provided for @matchChanged.
  ///
  /// In zh, this message translates to:
  /// **'{n} 位學生的資料在預覽後有變動，尚未確認。請重新匯入以查看最新狀態。'**
  String matchChanged(int n);

  /// No description provided for @v_roster_validation_fileMissingColumns.
  ///
  /// In zh, this message translates to:
  /// **'找不到學號或 Email 欄位，請檢查欄位名稱列'**
  String get v_roster_validation_fileMissingColumns;

  /// No description provided for @importIntroCsv.
  ///
  /// In zh, this message translates to:
  /// **'請選擇 CSV 檔案（UTF-8）。標題列須包含「學號」（或 student_no）或「Email」欄位，也可僅含學號一欄。'**
  String get importIntroCsv;

  /// No description provided for @importWebHint.
  ///
  /// In zh, this message translates to:
  /// **'Excel、Word、RTF，以及致理與 Zuvio 的檔案，請用瀏覽器開啟網頁版 UniCou 匯入。'**
  String get importWebHint;

  /// No description provided for @v_roster_validation_fileNeedsWeb.
  ///
  /// In zh, this message translates to:
  /// **'這個檔案不是 UTF-8 文字，請用瀏覽器開啟網頁版 UniCou 匯入'**
  String get v_roster_validation_fileNeedsWeb;

  /// No description provided for @savedRosterTitle.
  ///
  /// In zh, this message translates to:
  /// **'已保留的名單'**
  String get savedRosterTitle;

  /// No description provided for @savedRosterInfo.
  ///
  /// In zh, this message translates to:
  /// **'{n} 位學生，{date} 保留'**
  String savedRosterInfo(int n, String date);

  /// No description provided for @savedRosterToConfirm.
  ///
  /// In zh, this message translates to:
  /// **'{n} 位已加入的學生在保留的名單上，可以確認學號'**
  String savedRosterToConfirm(int n);

  /// No description provided for @savedRosterNone.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有新的學號需要確認。'**
  String get savedRosterNone;

  /// No description provided for @savedRosterCompare.
  ///
  /// In zh, this message translates to:
  /// **'與名單比對'**
  String get savedRosterCompare;

  /// No description provided for @savedRosterDelete.
  ///
  /// In zh, this message translates to:
  /// **'刪除保留的名單'**
  String get savedRosterDelete;

  /// No description provided for @savedRosterDeleteConfirm.
  ///
  /// In zh, this message translates to:
  /// **'刪除後無法復原；需要時可重新匯入檔案，已確認的學號不受影響。確定要刪除嗎？'**
  String get savedRosterDeleteConfirm;

  /// No description provided for @savedRosterKeepNote.
  ///
  /// In zh, this message translates to:
  /// **'保留名單後，學生加入時無須重新選擇檔案即可比對，並由你確認。僅保存學號、姓名與組別；學期結束、課程封存或保留滿 210 天後刪除。新名單會取代先前保留的名單。'**
  String get savedRosterKeepNote;

  /// No description provided for @savedRosterKeep.
  ///
  /// In zh, this message translates to:
  /// **'保留名單'**
  String get savedRosterKeep;

  /// No description provided for @savedRosterKept.
  ///
  /// In zh, this message translates to:
  /// **'已保留這份名單。學生加入後，可以在匯入名單頁再次比對。'**
  String get savedRosterKept;

  /// No description provided for @examMonitorGateNoFullscreen.
  ///
  /// In zh, this message translates to:
  /// **'網頁版：本次考試要求全螢幕作答，但此瀏覽器不支援。題目仍會正常顯示，並記錄瀏覽器不支援全螢幕。'**
  String get examMonitorGateNoFullscreen;

  /// No description provided for @examMonitorGateAndroid.
  ///
  /// In zh, this message translates to:
  /// **'Android App：分割畫面、截圖（Android 14 以上）與螢幕錄影（Android 15 以上）'**
  String get examMonitorGateAndroid;

  /// No description provided for @examMonitorGateIos.
  ///
  /// In zh, this message translates to:
  /// **'iOS App：與其他 App 並排（iPad）、截圖、螢幕錄影或鏡像投放'**
  String get examMonitorGateIos;

  /// No description provided for @examMonitorGateBeat.
  ///
  /// In zh, this message translates to:
  /// **'監控是否持續運作：約每分鐘回報一次；中斷的時間僅顯示為沒有資料，不列為可疑'**
  String get examMonitorGateBeat;

  /// No description provided for @examMonitorNotRecordedWeb.
  ///
  /// In zh, this message translates to:
  /// **'不會記錄：貼上或複製的內容、截圖、螢幕錄影，以及在其他分頁或程式中的操作。'**
  String get examMonitorNotRecordedWeb;

  /// No description provided for @examMonitorNotRecordedApp.
  ///
  /// In zh, this message translates to:
  /// **'不會記錄：複製貼上，以及在其他 App 中的操作。'**
  String get examMonitorNotRecordedApp;

  /// No description provided for @examMonitorNotRecordedDesktop.
  ///
  /// In zh, this message translates to:
  /// **'不會記錄：複製貼上、截圖、螢幕錄影，以及在其他程式中的操作。'**
  String get examMonitorNotRecordedDesktop;

  /// No description provided for @examMonitorCaptureAndroid.
  ///
  /// In zh, this message translates to:
  /// **'作答期間，系統會封鎖此畫面的截圖與錄影。'**
  String get examMonitorCaptureAndroid;

  /// No description provided for @examMonitorCaptureWindows.
  ///
  /// In zh, this message translates to:
  /// **'作答期間，UniCou 會要求 Windows 在截圖、錄影、螢幕分享與遠端協助中隱藏此視窗；實際效果依系統而定。'**
  String get examMonitorCaptureWindows;

  /// No description provided for @examFullscreenCovered.
  ///
  /// In zh, this message translates to:
  /// **'本次考試須以全螢幕作答，進入全螢幕後才會顯示題目'**
  String get examFullscreenCovered;

  /// No description provided for @examFullscreenRefused.
  ///
  /// In zh, this message translates to:
  /// **'瀏覽器未進入全螢幕，題目仍會正常顯示；未處於全螢幕的時間會列入紀錄'**
  String get examFullscreenRefused;

  /// No description provided for @examMonitorSignalPasteInternal.
  ///
  /// In zh, this message translates to:
  /// **'貼上在本考卷複製的文字'**
  String get examMonitorSignalPasteInternal;

  /// No description provided for @examMonitorSignalNoFullscreen.
  ///
  /// In zh, this message translates to:
  /// **'不在全螢幕'**
  String get examMonitorSignalNoFullscreen;

  /// No description provided for @examMonitorSignalOther.
  ///
  /// In zh, this message translates to:
  /// **'其他紀錄'**
  String get examMonitorSignalOther;

  /// No description provided for @examMonitorSignalTotal.
  ///
  /// In zh, this message translates to:
  /// **'共 {duration}'**
  String examMonitorSignalTotal(String duration);

  /// No description provided for @examMonitorLeftNoReturn.
  ///
  /// In zh, this message translates to:
  /// **'離開作答畫面 {duration}，未收到返回紀錄'**
  String examMonitorLeftNoReturn(String duration);

  /// No description provided for @examMonitorLeftUnknown.
  ///
  /// In zh, this message translates to:
  /// **'離開作答畫面，時間長度不明'**
  String get examMonitorLeftUnknown;

  /// No description provided for @examMonitorAfterSubmit.
  ///
  /// In zh, this message translates to:
  /// **'交卷後'**
  String get examMonitorAfterSubmit;

  /// No description provided for @examMonitorColData.
  ///
  /// In zh, this message translates to:
  /// **'監控資料'**
  String get examMonitorColData;

  /// No description provided for @examMonitorDataNone.
  ///
  /// In zh, this message translates to:
  /// **'沒有監控資料（{duration}）'**
  String examMonitorDataNone(String duration);

  /// No description provided for @examMonitorDataGaps.
  ///
  /// In zh, this message translates to:
  /// **'缺少 {duration} 的資料'**
  String examMonitorDataGaps(String duration);

  /// No description provided for @examMonitorDataOk.
  ///
  /// In zh, this message translates to:
  /// **'完整'**
  String get examMonitorDataOk;

  /// No description provided for @examMonitorDataUnknown.
  ///
  /// In zh, this message translates to:
  /// **'App 未回報，無法判斷'**
  String get examMonitorDataUnknown;

  /// No description provided for @examMonitorDataHelp.
  ///
  /// In zh, this message translates to:
  /// **'沒有資料或資料中斷不代表作弊，可能原因包括網路不穩、裝置休眠、瀏覽器遭系統暫停，或 App 版本較舊。'**
  String get examMonitorDataHelp;

  /// No description provided for @examMonitorLastSeen.
  ///
  /// In zh, this message translates to:
  /// **'最後回報 {time}'**
  String examMonitorLastSeen(String time);

  /// No description provided for @examMonitorBlurTotal.
  ///
  /// In zh, this message translates to:
  /// **'視窗失焦共 {duration}'**
  String examMonitorBlurTotal(String duration);

  /// No description provided for @examMonitorNoFullscreenTotal.
  ///
  /// In zh, this message translates to:
  /// **'不在全螢幕共 {duration}'**
  String examMonitorNoFullscreenTotal(String duration);

  /// No description provided for @examMonitorFullscreenUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'瀏覽器不支援全螢幕'**
  String get examMonitorFullscreenUnsupported;

  /// No description provided for @examMonitorWhyLeave.
  ///
  /// In zh, this message translates to:
  /// **'作答畫面有一段時間未在最前方。也可能是來電、系統通知或誤觸切換。'**
  String get examMonitorWhyLeave;

  /// No description provided for @examMonitorWhyNoReturn.
  ///
  /// In zh, this message translates to:
  /// **'離開後未再收到此裝置的返回紀錄。也可能是電力耗盡、連線中斷、關閉分頁或改用其他裝置。'**
  String get examMonitorWhyNoReturn;

  /// No description provided for @examMonitorWhyMultiDevice.
  ///
  /// In zh, this message translates to:
  /// **'同一份考卷曾在其他裝置或瀏覽器開啟。也可能是更換裝置，或清除過瀏覽器資料。'**
  String get examMonitorWhyMultiDevice;

  /// No description provided for @examMonitorWhyPaste.
  ///
  /// In zh, this message translates to:
  /// **'貼上的文字並非在本考卷複製。也可能是在他處撰寫的草稿，或重新整理前在本考卷複製的內容。'**
  String get examMonitorWhyPaste;

  /// No description provided for @examMonitorWhyFullscreenExit.
  ///
  /// In zh, this message translates to:
  /// **'已離開考試要求的全螢幕。也可能是誤按 Esc、系統通知，或瀏覽器自動結束全螢幕。'**
  String get examMonitorWhyFullscreenExit;

  /// No description provided for @examMonitorWhyMultiWindow.
  ///
  /// In zh, this message translates to:
  /// **'考卷與其他 App 並排顯示。也可能是誤觸系統手勢，或裝置原本已處於分割畫面。'**
  String get examMonitorWhyMultiWindow;

  /// No description provided for @examMonitorWhyScreenshot.
  ///
  /// In zh, this message translates to:
  /// **'系統回報有截圖。也可能是誤觸按鍵。'**
  String get examMonitorWhyScreenshot;

  /// No description provided for @examMonitorWhyRecording.
  ///
  /// In zh, this message translates to:
  /// **'系統回報畫面正在錄影或投放。也可能是裝置原本已投放至其他螢幕。'**
  String get examMonitorWhyRecording;

  /// No description provided for @examMonitorSignalPicker.
  ///
  /// In zh, this message translates to:
  /// **'開啟相機、相簿或檔案視窗上傳作答'**
  String get examMonitorSignalPicker;

  /// No description provided for @examMonitorPickerTotal.
  ///
  /// In zh, this message translates to:
  /// **'上傳用的相機或檔案視窗共 {duration}'**
  String examMonitorPickerTotal(String duration);

  /// No description provided for @examMonitorAfterSubmitTotals.
  ///
  /// In zh, this message translates to:
  /// **'交卷後（仍可修改時）：{facts}'**
  String examMonitorAfterSubmitTotals(String facts);

  /// No description provided for @examMonitorAfterLeaves.
  ///
  /// In zh, this message translates to:
  /// **'離開作答畫面 {count} 次，共 {duration}'**
  String examMonitorAfterLeaves(int count, String duration);

  /// No description provided for @examMonitorAfterSignals.
  ///
  /// In zh, this message translates to:
  /// **'其他紀錄 {count} 筆'**
  String examMonitorAfterSignals(int count);

  /// No description provided for @sebAlwaysFullscreen.
  ///
  /// In zh, this message translates to:
  /// **'考試固定以全螢幕顯示，學生無法縮小或切換為視窗模式。'**
  String get sebAlwaysFullscreen;

  /// No description provided for @tatAlwaysLocked.
  ///
  /// In zh, this message translates to:
  /// **'Take a Test 一律鎖定電腦並固定全螢幕，學生無法縮小或切換至其他程式。'**
  String get tatAlwaysLocked;

  /// No description provided for @outboxExamSavedAll.
  ///
  /// In zh, this message translates to:
  /// **'考試時間已到。伺服器已儲存你的答案，並以此計分。'**
  String get outboxExamSavedAll;

  /// No description provided for @outboxExamSavedOnly.
  ///
  /// In zh, this message translates to:
  /// **'此次交卷未送達。計分以伺服器上已儲存或已交出的答案為準，此裝置上未送達的修改不會計入。如有疑問，請聯絡教師。'**
  String get outboxExamSavedOnly;

  /// No description provided for @appearanceToLight.
  ///
  /// In zh, this message translates to:
  /// **'切換為淺色'**
  String get appearanceToLight;

  /// No description provided for @appearanceToDark.
  ///
  /// In zh, this message translates to:
  /// **'切換為深色'**
  String get appearanceToDark;

  /// No description provided for @examEntryIntro.
  ///
  /// In zh, this message translates to:
  /// **'開始作答前，請確認你的個人資料與考試資訊。'**
  String get examEntryIntro;

  /// No description provided for @examEntryName.
  ///
  /// In zh, this message translates to:
  /// **'姓名'**
  String get examEntryName;

  /// No description provided for @examEntryStudentNo.
  ///
  /// In zh, this message translates to:
  /// **'學號'**
  String get examEntryStudentNo;

  /// No description provided for @examEntryStudentNoNone.
  ///
  /// In zh, this message translates to:
  /// **'未設定'**
  String get examEntryStudentNoNone;

  /// No description provided for @examEntryAccount.
  ///
  /// In zh, this message translates to:
  /// **'帳號'**
  String get examEntryAccount;

  /// No description provided for @examEntryQuestions.
  ///
  /// In zh, this message translates to:
  /// **'題數'**
  String get examEntryQuestions;

  /// No description provided for @examEntryEnds.
  ///
  /// In zh, this message translates to:
  /// **'截止時間'**
  String get examEntryEnds;

  /// No description provided for @examEntryNoLimit.
  ///
  /// In zh, this message translates to:
  /// **'不限時'**
  String get examEntryNoLimit;

  /// No description provided for @examEntryClock.
  ///
  /// In zh, this message translates to:
  /// **'停留在此頁時，作答時間仍會繼續倒數。'**
  String get examEntryClock;

  /// No description provided for @examEntryStart.
  ///
  /// In zh, this message translates to:
  /// **'開始作答'**
  String get examEntryStart;

  /// No description provided for @examEntryLeave.
  ///
  /// In zh, this message translates to:
  /// **'不是你本人？離開考試'**
  String get examEntryLeave;

  /// No description provided for @examPageSize.
  ///
  /// In zh, this message translates to:
  /// **'每頁題數'**
  String get examPageSize;

  /// No description provided for @examPageSizeAll.
  ///
  /// In zh, this message translates to:
  /// **'全部同一頁'**
  String get examPageSizeAll;

  /// No description provided for @examPageSizeOwn.
  ///
  /// In zh, this message translates to:
  /// **'自訂題數'**
  String get examPageSizeOwn;

  /// No description provided for @examPageSizeOwnLabel.
  ///
  /// In zh, this message translates to:
  /// **'自訂每頁題數（1 至 50）'**
  String get examPageSizeOwnLabel;

  /// No description provided for @examSetTiming.
  ///
  /// In zh, this message translates to:
  /// **'計時方式'**
  String get examSetTiming;

  /// No description provided for @examSetTimingPersonal.
  ///
  /// In zh, this message translates to:
  /// **'各自計時'**
  String get examSetTimingPersonal;

  /// No description provided for @examSetTimingClass.
  ///
  /// In zh, this message translates to:
  /// **'全班同時結束'**
  String get examSetTimingClass;

  /// No description provided for @examSetTimingPersonalHint.
  ///
  /// In zh, this message translates to:
  /// **'從每位學生按下「開始作答」起算，晚開始的學生也有完整的作答時間。'**
  String get examSetTimingPersonalHint;

  /// No description provided for @examSetTimingClassHint.
  ///
  /// In zh, this message translates to:
  /// **'從開放作答起算，全班在同一時間結束，晚開始的學生時間較少。'**
  String get examSetTimingClassHint;

  /// No description provided for @examSetTimingPersonalNoLimit.
  ///
  /// In zh, this message translates to:
  /// **'未限制作答時間：不倒數，學生可作答到最晚結束時間，或教師結束考試為止。'**
  String get examSetTimingPersonalNoLimit;

  /// No description provided for @examSetTimingClassNoLimit.
  ///
  /// In zh, this message translates to:
  /// **'未限制作答時間：不倒數，學生可作答到教師結束考試為止。'**
  String get examSetTimingClassNoLimit;

  /// No description provided for @examSetLatestEnd.
  ///
  /// In zh, this message translates to:
  /// **'最晚結束時間（選填）'**
  String get examSetLatestEnd;

  /// No description provided for @examSetLatestEndNone.
  ///
  /// In zh, this message translates to:
  /// **'未設定'**
  String get examSetLatestEndNone;

  /// No description provided for @examSetLatestEndHint.
  ///
  /// In zh, this message translates to:
  /// **'考試將於此時間結束，較晚開始的學生僅能使用剩餘時間。未設定時，考試將進行至教師結束為止。以台北時間（UTC+8）計。'**
  String get examSetLatestEndHint;

  /// No description provided for @examSetLatestEndPast.
  ///
  /// In zh, this message translates to:
  /// **'最晚結束時間必須晚於現在'**
  String get examSetLatestEndPast;

  /// No description provided for @examSetReview.
  ///
  /// In zh, this message translates to:
  /// **'考試後學生可查看的內容'**
  String get examSetReview;

  /// No description provided for @examSetReviewFull.
  ///
  /// In zh, this message translates to:
  /// **'題目、作答、正確答案與詳解'**
  String get examSetReviewFull;

  /// No description provided for @examSetReviewPaper.
  ///
  /// In zh, this message translates to:
  /// **'題目與自己的作答'**
  String get examSetReviewPaper;

  /// No description provided for @examSetReviewScore.
  ///
  /// In zh, this message translates to:
  /// **'僅總分'**
  String get examSetReviewScore;

  /// No description provided for @examSetReviewFullHint.
  ///
  /// In zh, this message translates to:
  /// **'交卷後可查看題目與自己的作答；公布結果後，另可查看得分、正確答案與詳解。'**
  String get examSetReviewFullHint;

  /// No description provided for @examSetReviewPaperHint.
  ///
  /// In zh, this message translates to:
  /// **'交卷後可查看題目與自己的作答；公布結果後，另可查看總分與各題得分。不提供正確答案與詳解。'**
  String get examSetReviewPaperHint;

  /// No description provided for @examSetReviewScoreHint.
  ///
  /// In zh, this message translates to:
  /// **'交卷後無法查看題目與自己的作答；公布結果後，僅可查看總分。'**
  String get examSetReviewScoreHint;

  /// No description provided for @examSetScoreOnSubmit.
  ///
  /// In zh, this message translates to:
  /// **'交卷後立即顯示分數'**
  String get examSetScoreOnSubmit;

  /// No description provided for @examSetScoreOnSubmitHint.
  ///
  /// In zh, this message translates to:
  /// **'僅計入自動批改的題目，並註明待教師批改的題數。公布結果前不會顯示正確答案。'**
  String get examSetScoreOnSubmitHint;

  /// No description provided for @examTeachClassEndTitle.
  ///
  /// In zh, this message translates to:
  /// **'最晚結束時間已過'**
  String get examTeachClassEndTitle;

  /// No description provided for @examTeachClassEndBody.
  ///
  /// In zh, this message translates to:
  /// **'請設定新的最晚結束時間；留空時，考試會進行到教師結束為止。'**
  String get examTeachClassEndBody;

  /// No description provided for @examTeachReopenNote.
  ///
  /// In zh, this message translates to:
  /// **'已經開始的學生仍從原本的開始時間起算，不會重新計時。'**
  String get examTeachReopenNote;

  /// No description provided for @examTeachScheduleWhole.
  ///
  /// In zh, this message translates to:
  /// **'整場開放時間（到時全班結束）'**
  String get examTeachScheduleWhole;

  /// No description provided for @examTeachScheduleEach.
  ///
  /// In zh, this message translates to:
  /// **'每位學生的作答時間仍是 {length}，從各自開始起算。'**
  String examTeachScheduleEach(String length);

  /// No description provided for @examTeachScheduleEarlier.
  ///
  /// In zh, this message translates to:
  /// **'與最晚結束時間不同時，以較早的為準。'**
  String get examTeachScheduleEarlier;

  /// No description provided for @examTeachScheduleEndPast.
  ///
  /// In zh, this message translates to:
  /// **'最晚結束時間必須晚於開放時間'**
  String get examTeachScheduleEndPast;

  /// No description provided for @examTeachMinutes.
  ///
  /// In zh, this message translates to:
  /// **'{n} 分鐘'**
  String examTeachMinutes(int n);

  /// No description provided for @examTeachEach.
  ///
  /// In zh, this message translates to:
  /// **'每人 {length}'**
  String examTeachEach(String length);

  /// No description provided for @examTeachLatestEnd.
  ///
  /// In zh, this message translates to:
  /// **'最晚 {time} 結束'**
  String examTeachLatestEnd(String time);

  /// No description provided for @examTeachOwnTimeNote.
  ///
  /// In zh, this message translates to:
  /// **'從各自開始作答起算，每位學生的結束時間不同。'**
  String get examTeachOwnTimeNote;

  /// No description provided for @examTeachExtend.
  ///
  /// In zh, this message translates to:
  /// **'每人加 {n} 秒'**
  String examTeachExtend(int n);

  /// No description provided for @examTeachExtendNote.
  ///
  /// In zh, this message translates to:
  /// **'加時會延長每位學生的作答時間；若設有最晚結束時間，也會一併延後。已交卷或已收卷的考卷不會重新開放。'**
  String get examTeachExtendNote;

  /// No description provided for @examTeachStopConfirm.
  ///
  /// In zh, this message translates to:
  /// **'結束後，作答中的學生將立即停止作答（含作答時間尚未結束者），目前的答案會自動交卷，尚未開始的學生也無法作答。確定要結束嗎？'**
  String get examTeachStopConfirm;

  /// No description provided for @examTeachStopExtended.
  ///
  /// In zh, this message translates to:
  /// **'其他學生將立即停止作答，包括作答時間尚未結束者。以下學生有延長時間，可繼續作答至：'**
  String get examTeachStopExtended;

  /// No description provided for @examTeachStopKeepExtra.
  ///
  /// In zh, this message translates to:
  /// **'結束，保留延長時間'**
  String get examTeachStopKeepExtra;

  /// No description provided for @examTeachRevealRunning.
  ///
  /// In zh, this message translates to:
  /// **'部分學生的作答時間、延時或補考尚未結束，結束後才能公布結果。'**
  String get examTeachRevealRunning;

  /// No description provided for @examTeachTimeUp.
  ///
  /// In zh, this message translates to:
  /// **'時間到，未交卷'**
  String get examTeachTimeUp;

  /// No description provided for @examTeachExtraHint.
  ///
  /// In zh, this message translates to:
  /// **'延長時間會加至該學生的作答時間；若設有最晚結束時間，也會一併延後。'**
  String get examTeachExtraHint;

  /// No description provided for @examTeachMakeupHint.
  ///
  /// In zh, this message translates to:
  /// **'自學生開始作答起算，可使用完整的作答時間，但不得超過補考時段。如需讓學生較晚開始，請將補考時段設定為長於作答時間。'**
  String get examTeachMakeupHint;

  /// No description provided for @examTeachMakeupHintNoLimit.
  ///
  /// In zh, this message translates to:
  /// **'學生可作答到補考時段結束。'**
  String get examTeachMakeupHintNoLimit;

  /// No description provided for @examTeachMakeupLength.
  ///
  /// In zh, this message translates to:
  /// **'補考時段長度（分鐘，最多 180）'**
  String get examTeachMakeupLength;

  /// No description provided for @examTeachMakeupOpenHint.
  ///
  /// In zh, this message translates to:
  /// **'補考進行中：延長時間會加到學生的作答時間，但不會超過補考時段結束。'**
  String get examTeachMakeupOpenHint;

  /// No description provided for @examPagePrev.
  ///
  /// In zh, this message translates to:
  /// **'上一頁'**
  String get examPagePrev;

  /// No description provided for @examPageNext.
  ///
  /// In zh, this message translates to:
  /// **'下一頁'**
  String get examPageNext;

  /// No description provided for @examPageOf.
  ///
  /// In zh, this message translates to:
  /// **'第 {n} 頁，共 {total} 頁'**
  String examPageOf(int n, int total);

  /// No description provided for @examQuestionList.
  ///
  /// In zh, this message translates to:
  /// **'題目一覽'**
  String get examQuestionList;

  /// No description provided for @examQuestionListHide.
  ///
  /// In zh, this message translates to:
  /// **'收合題目一覽'**
  String get examQuestionListHide;

  /// No description provided for @examQuestionListCount.
  ///
  /// In zh, this message translates to:
  /// **'題目一覽 {answered}/{total}'**
  String examQuestionListCount(int answered, int total);

  /// No description provided for @examMark.
  ///
  /// In zh, this message translates to:
  /// **'標記'**
  String get examMark;

  /// No description provided for @examMarked.
  ///
  /// In zh, this message translates to:
  /// **'已標記'**
  String get examMarked;

  /// No description provided for @examListAnswered.
  ///
  /// In zh, this message translates to:
  /// **'已作答'**
  String get examListAnswered;

  /// No description provided for @examListUnanswered.
  ///
  /// In zh, this message translates to:
  /// **'未作答'**
  String get examListUnanswered;

  /// No description provided for @examReview.
  ///
  /// In zh, this message translates to:
  /// **'檢查並交卷'**
  String get examReview;

  /// No description provided for @examReviewTitle.
  ///
  /// In zh, this message translates to:
  /// **'檢查作答'**
  String get examReviewTitle;

  /// No description provided for @examReviewMarked.
  ///
  /// In zh, this message translates to:
  /// **'已標記 {n} 題'**
  String examReviewMarked(int n);

  /// No description provided for @examReviewClear.
  ///
  /// In zh, this message translates to:
  /// **'所有題目皆已作答，沒有標記的題目。'**
  String get examReviewClear;

  /// No description provided for @examReviewHint.
  ///
  /// In zh, this message translates to:
  /// **'點選題號可回到該題。'**
  String get examReviewHint;

  /// No description provided for @examReviewBack.
  ///
  /// In zh, this message translates to:
  /// **'回到題目'**
  String get examReviewBack;

  /// No description provided for @examReceiptResults.
  ///
  /// In zh, this message translates to:
  /// **'教師公布後可查看得分與詳解。'**
  String get examReceiptResults;

  /// No description provided for @examReceiptSubmittedAt.
  ///
  /// In zh, this message translates to:
  /// **'交卷時間'**
  String get examReceiptSubmittedAt;

  /// No description provided for @examReceiptAnswered.
  ///
  /// In zh, this message translates to:
  /// **'已作答'**
  String get examReceiptAnswered;

  /// No description provided for @examReceiptTotalPoints.
  ///
  /// In zh, this message translates to:
  /// **'滿分'**
  String get examReceiptTotalPoints;

  /// No description provided for @examReceiptEarlyScore.
  ///
  /// In zh, this message translates to:
  /// **'目前得分'**
  String get examReceiptEarlyScore;

  /// No description provided for @examReceiptMyAnswers.
  ///
  /// In zh, this message translates to:
  /// **'我的作答'**
  String get examReceiptMyAnswers;

  /// No description provided for @examMyDuration.
  ///
  /// In zh, this message translates to:
  /// **'作答時間'**
  String get examMyDuration;

  /// No description provided for @examMyDurationMinutes.
  ///
  /// In zh, this message translates to:
  /// **'{minutes} 分鐘'**
  String examMyDurationMinutes(int minutes);

  /// No description provided for @examMyDurationSeconds.
  ///
  /// In zh, this message translates to:
  /// **'{minutes} 分 {seconds} 秒'**
  String examMyDurationSeconds(int minutes, int seconds);

  /// No description provided for @examMyLatestEnd.
  ///
  /// In zh, this message translates to:
  /// **'最晚結束時間'**
  String get examMyLatestEnd;

  /// No description provided for @examMyClock.
  ///
  /// In zh, this message translates to:
  /// **'開始作答後才會計時，停留在此頁不會扣除作答時間。'**
  String get examMyClock;

  /// No description provided for @examMyShort.
  ///
  /// In zh, this message translates to:
  /// **'距離最晚結束時間約剩 {minutes} 分鐘。現在開始作答，作答時間將少於原定長度。'**
  String examMyShort(int minutes);

  /// No description provided for @examMyShortLast.
  ///
  /// In zh, this message translates to:
  /// **'距離最晚結束時間不到 1 分鐘。'**
  String get examMyShortLast;

  /// No description provided for @examMyResultsScore.
  ///
  /// In zh, this message translates to:
  /// **'教師公布後可查看得分。'**
  String get examMyResultsScore;

  /// No description provided for @examMyResultsTotal.
  ///
  /// In zh, this message translates to:
  /// **'教師公布後可查看總分。'**
  String get examMyResultsTotal;

  /// No description provided for @examMyNoQuestions.
  ///
  /// In zh, this message translates to:
  /// **'這份考試在作答結束後不顯示題目與作答內容。'**
  String get examMyNoQuestions;

  /// No description provided for @examMyEarlyPending.
  ///
  /// In zh, this message translates to:
  /// **'仍有 {n} 題等待教師批改，得分可能變動。'**
  String examMyEarlyPending(int n);

  /// No description provided for @examReviewUploading.
  ///
  /// In zh, this message translates to:
  /// **'{n} 張圖片尚未上傳完成，現在交卷將不包含這些圖片'**
  String examReviewUploading(int n);

  /// No description provided for @examPictureLate.
  ///
  /// In zh, this message translates to:
  /// **'此圖片於交卷後才上傳完成，未包含在已送出的考卷中。若交卷未成功，將自動加入答案。'**
  String get examPictureLate;

  /// No description provided for @examPictureLateAdd.
  ///
  /// In zh, this message translates to:
  /// **'加入圖片（須再次交卷）'**
  String get examPictureLateAdd;

  /// No description provided for @examReceiptPictureLeftOut.
  ///
  /// In zh, this message translates to:
  /// **'交卷時尚未上傳完成的圖片未包含在內。'**
  String get examReceiptPictureLeftOut;

  /// No description provided for @examListOnPage.
  ///
  /// In zh, this message translates to:
  /// **'在本頁'**
  String get examListOnPage;

  /// No description provided for @examTimeHide.
  ///
  /// In zh, this message translates to:
  /// **'隱藏時間'**
  String get examTimeHide;

  /// No description provided for @examTimeShow.
  ///
  /// In zh, this message translates to:
  /// **'顯示時間'**
  String get examTimeShow;

  /// No description provided for @v_exam_validation_pageSize.
  ///
  /// In zh, this message translates to:
  /// **'每頁題數須為 1 至 50 的整數'**
  String get v_exam_validation_pageSize;

  /// No description provided for @v_exam_validation_review.
  ///
  /// In zh, this message translates to:
  /// **'請選擇學生考後可查看的內容'**
  String get v_exam_validation_review;

  /// No description provided for @v_exam_validation_timing.
  ///
  /// In zh, this message translates to:
  /// **'請選擇計時方式'**
  String get v_exam_validation_timing;

  /// No description provided for @v_exam_validation_latestEndAt.
  ///
  /// In zh, this message translates to:
  /// **'最晚結束時間須晚於現在與開放時間，且只適用於各自計時的考試'**
  String get v_exam_validation_latestEndAt;

  /// No description provided for @v_exam_validation_scoreOnSubmit.
  ///
  /// In zh, this message translates to:
  /// **'交卷後顯示分數的設定不正確'**
  String get v_exam_validation_scoreOnSubmit;

  /// No description provided for @v_exam_validation_extendNoLimit.
  ///
  /// In zh, this message translates to:
  /// **'這場考試沒有設定作答時間或最晚結束時間，無法延長'**
  String get v_exam_validation_extendNoLimit;

  /// No description provided for @actSaveAndNew.
  ///
  /// In zh, this message translates to:
  /// **'儲存並新增下一題'**
  String get actSaveAndNew;

  /// No description provided for @actSavedNext.
  ///
  /// In zh, this message translates to:
  /// **'已儲存，可以繼續新增下一題'**
  String get actSavedNext;

  /// No description provided for @hwGradeOpenFile.
  ///
  /// In zh, this message translates to:
  /// **'開啟檔案'**
  String get hwGradeOpenFile;

  /// No description provided for @hwGradeNothingToOpen.
  ///
  /// In zh, this message translates to:
  /// **'此作業沒有附加檔案或連結'**
  String get hwGradeNothingToOpen;

  /// No description provided for @liveProjectorNewWindow.
  ///
  /// In zh, this message translates to:
  /// **'在新視窗投影'**
  String get liveProjectorNewWindow;

  /// No description provided for @liveProjectorNewWindowBlocked.
  ///
  /// In zh, this message translates to:
  /// **'瀏覽器已封鎖新視窗。請允許本站開啟彈出式視窗，再試一次。'**
  String get liveProjectorNewWindowBlocked;

  /// No description provided for @actNewExam.
  ///
  /// In zh, this message translates to:
  /// **'新增考卷'**
  String get actNewExam;

  /// No description provided for @bankQuestions.
  ///
  /// In zh, this message translates to:
  /// **'題目'**
  String get bankQuestions;

  /// No description provided for @bankExams.
  ///
  /// In zh, this message translates to:
  /// **'考卷'**
  String get bankExams;

  /// No description provided for @bankNoExams.
  ///
  /// In zh, this message translates to:
  /// **'尚無考卷'**
  String get bankNoExams;

  /// No description provided for @bankPickExam.
  ///
  /// In zh, this message translates to:
  /// **'選擇左側考卷，或新增一份'**
  String get bankPickExam;

  /// No description provided for @liveProjectShort.
  ///
  /// In zh, this message translates to:
  /// **'投影'**
  String get liveProjectShort;

  /// No description provided for @hubGroupStudents.
  ///
  /// In zh, this message translates to:
  /// **'學生'**
  String get hubGroupStudents;

  /// No description provided for @hubGroupResults.
  ///
  /// In zh, this message translates to:
  /// **'成績與統計'**
  String get hubGroupResults;

  /// No description provided for @liveShowKey.
  ///
  /// In zh, this message translates to:
  /// **'顯示正確答案'**
  String get liveShowKey;

  /// No description provided for @liveHideKey.
  ///
  /// In zh, this message translates to:
  /// **'隱藏正確答案'**
  String get liveHideKey;

  /// No description provided for @qsetOptionsSingleHint.
  ///
  /// In zh, this message translates to:
  /// **'勾選方框標記正確答案（可不設正確答案）'**
  String get qsetOptionsSingleHint;

  /// No description provided for @tatGateHow.
  ///
  /// In zh, this message translates to:
  /// **'開啟後螢幕會先鎖定，考試再顯示於鎖定畫面上方。如果只看到鎖定畫面，請重新登入電腦，並依 Take a Test 視窗中的說明操作。'**
  String get tatGateHow;

  /// No description provided for @tatUnlockedWaiting.
  ///
  /// In zh, this message translates to:
  /// **'正在等候 Take a Test 鎖定電腦…'**
  String get tatUnlockedWaiting;

  /// No description provided for @tatUnlockedTitle.
  ///
  /// In zh, this message translates to:
  /// **'Take a Test 未鎖定電腦'**
  String get tatUnlockedTitle;

  /// No description provided for @tatUnlockedBody.
  ///
  /// In zh, this message translates to:
  /// **'無法在此視窗開始考試。可能原因：電腦的管理設定限制鎖定，或正在使用遠端電腦。'**
  String get tatUnlockedBody;

  /// No description provided for @tatUnlockedRetry.
  ///
  /// In zh, this message translates to:
  /// **'重新鎖定'**
  String get tatUnlockedRetry;

  /// No description provided for @tatUnlockedRetryHint.
  ///
  /// In zh, this message translates to:
  /// **'鎖定後將自動進入考試。'**
  String get tatUnlockedRetryHint;

  /// No description provided for @tatUnlockedRetryFailed.
  ///
  /// In zh, this message translates to:
  /// **'鎖定失敗，請再試一次。'**
  String get tatUnlockedRetryFailed;

  /// No description provided for @tatUnlockedRetryRefused.
  ///
  /// In zh, this message translates to:
  /// **'Take a Test 回報已鎖定，但考試環境驗證失敗，請稍後再試。'**
  String get tatUnlockedRetryRefused;

  /// No description provided for @tatUnlockedElse.
  ///
  /// In zh, this message translates to:
  /// **'若持續無法鎖定，請關閉此視窗，改用其他 Windows 電腦，並通知教師。'**
  String get tatUnlockedElse;

  /// No description provided for @tatUnlockedElseSeb.
  ///
  /// In zh, this message translates to:
  /// **'若持續無法鎖定，請關閉此視窗，改用其他 Windows 電腦或以 Safe Exam Browser 開啟考試，並通知教師。'**
  String get tatUnlockedElseSeb;

  /// No description provided for @tatUnlockedIt.
  ///
  /// In zh, this message translates to:
  /// **'給資訊人員'**
  String get tatUnlockedIt;

  /// No description provided for @tatUnlockedItPolicies.
  ///
  /// In zh, this message translates to:
  /// **'任一鎖定步驟失敗時，Take a Test 不會套用任何鎖定。依 Microsoft 文件，請勿設定下列群組原則：'**
  String get tatUnlockedItPolicies;

  /// No description provided for @tatUnlockedItUac.
  ///
  /// In zh, this message translates to:
  /// **'User Account Control: Run all administrators in Admin Approval Mode（不可停用）'**
  String get tatUnlockedItUac;

  /// No description provided for @tatUnlockedItLog.
  ///
  /// In zh, this message translates to:
  /// **'記錄檔位置（請先啟用記錄）：事件檢視器 > 應用程式及服務記錄檔 > Microsoft > Windows > Management-SecureAssessment > Operational'**
  String get tatUnlockedItLog;

  /// No description provided for @deletedTitle.
  ///
  /// In zh, this message translates to:
  /// **'最近刪除'**
  String get deletedTitle;

  /// No description provided for @deletedEmpty.
  ///
  /// In zh, this message translates to:
  /// **'30 天內沒有刪除任何東西'**
  String get deletedEmpty;

  /// No description provided for @deletedToast.
  ///
  /// In zh, this message translates to:
  /// **'已刪除'**
  String get deletedToast;

  /// No description provided for @deletedUndo.
  ///
  /// In zh, this message translates to:
  /// **'復原'**
  String get deletedUndo;

  /// No description provided for @deletedRestore.
  ///
  /// In zh, this message translates to:
  /// **'復原'**
  String get deletedRestore;

  /// No description provided for @deletedRestored.
  ///
  /// In zh, this message translates to:
  /// **'已復原'**
  String get deletedRestored;

  /// No description provided for @deletedKindReply.
  ///
  /// In zh, this message translates to:
  /// **'回覆'**
  String get deletedKindReply;

  /// No description provided for @deletedRestoreItem.
  ///
  /// In zh, this message translates to:
  /// **'復原「{title}」'**
  String deletedRestoreItem(String title);

  /// No description provided for @deletedDaysLeft.
  ///
  /// In zh, this message translates to:
  /// **'剩 {n} 天'**
  String deletedDaysLeft(int n);

  /// No description provided for @mcpConnections.
  ///
  /// In zh, this message translates to:
  /// **'AI 工具連線'**
  String get mcpConnections;

  /// No description provided for @mcpConnectedAt.
  ///
  /// In zh, this message translates to:
  /// **'{time} 連接'**
  String mcpConnectedAt(String time);

  /// No description provided for @mcpLastUsed.
  ///
  /// In zh, this message translates to:
  /// **'最後使用 {time}'**
  String mcpLastUsed(String time);

  /// No description provided for @mcpDisconnect.
  ///
  /// In zh, this message translates to:
  /// **'中斷連線'**
  String get mcpDisconnect;

  /// No description provided for @mcpDisconnectItem.
  ///
  /// In zh, this message translates to:
  /// **'中斷「{name}」的連線'**
  String mcpDisconnectItem(String name);

  /// No description provided for @mcpDisconnectConfirm.
  ///
  /// In zh, this message translates to:
  /// **'「{name}」之後無法再使用你的帳號。'**
  String mcpDisconnectConfirm(String name);

  /// No description provided for @mcpDisconnected.
  ///
  /// In zh, this message translates to:
  /// **'已中斷連線'**
  String get mcpDisconnected;

  /// No description provided for @corrVersions.
  ///
  /// In zh, this message translates to:
  /// **'公布版本'**
  String get corrVersions;

  /// No description provided for @corrVersionLine.
  ///
  /// In zh, this message translates to:
  /// **'第 {no} 版 · {reason} · {count} 份有變動'**
  String corrVersionLine(int no, String reason, int count);

  /// No description provided for @corrVersionFirst.
  ///
  /// In zh, this message translates to:
  /// **'第 {no} 版 · {reason}'**
  String corrVersionFirst(int no, String reason);

  /// No description provided for @corrVersionPublished.
  ///
  /// In zh, this message translates to:
  /// **'公布'**
  String get corrVersionPublished;

  /// No description provided for @corrVersionCorrected.
  ///
  /// In zh, this message translates to:
  /// **'更正'**
  String get corrVersionCorrected;

  /// No description provided for @scoreByKey.
  ///
  /// In zh, this message translates to:
  /// **'依正解批改'**
  String get scoreByKey;

  /// No description provided for @scoreByPerson.
  ///
  /// In zh, this message translates to:
  /// **'人工批改'**
  String get scoreByPerson;

  /// No description provided for @scoreChanged.
  ///
  /// In zh, this message translates to:
  /// **'分數 {from} → {to}'**
  String scoreChanged(String from, String to);

  /// No description provided for @appealAsk.
  ///
  /// In zh, this message translates to:
  /// **'申訴'**
  String get appealAsk;

  /// No description provided for @appealCategory.
  ///
  /// In zh, this message translates to:
  /// **'類別'**
  String get appealCategory;

  /// No description provided for @appealCategoryKey.
  ///
  /// In zh, this message translates to:
  /// **'正解有誤'**
  String get appealCategoryKey;

  /// No description provided for @appealCategoryGrading.
  ///
  /// In zh, this message translates to:
  /// **'我的作答批改有誤'**
  String get appealCategoryGrading;

  /// No description provided for @appealCategoryOther.
  ///
  /// In zh, this message translates to:
  /// **'其他'**
  String get appealCategoryOther;

  /// No description provided for @appealText.
  ///
  /// In zh, this message translates to:
  /// **'說明（至少 10 字）'**
  String get appealText;

  /// No description provided for @appealSend.
  ///
  /// In zh, this message translates to:
  /// **'送出'**
  String get appealSend;

  /// No description provided for @appealOpen.
  ///
  /// In zh, this message translates to:
  /// **'申訴待回覆'**
  String get appealOpen;

  /// No description provided for @appealAccepted.
  ///
  /// In zh, this message translates to:
  /// **'申訴成立'**
  String get appealAccepted;

  /// No description provided for @appealRejected.
  ///
  /// In zh, this message translates to:
  /// **'申訴不成立'**
  String get appealRejected;

  /// No description provided for @appealsTitle.
  ///
  /// In zh, this message translates to:
  /// **'申訴'**
  String get appealsTitle;

  /// No description provided for @appealsOpenCount.
  ///
  /// In zh, this message translates to:
  /// **'申訴（{count}）'**
  String appealsOpenCount(int count);

  /// No description provided for @appealsEnabled.
  ///
  /// In zh, this message translates to:
  /// **'開放學生申訴'**
  String get appealsEnabled;

  /// No description provided for @appealsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'目前沒有申訴'**
  String get appealsEmpty;

  /// No description provided for @appealQuestion.
  ///
  /// In zh, this message translates to:
  /// **'第 {n} 題'**
  String appealQuestion(int n);

  /// No description provided for @appealAccept.
  ///
  /// In zh, this message translates to:
  /// **'成立'**
  String get appealAccept;

  /// No description provided for @appealReject.
  ///
  /// In zh, this message translates to:
  /// **'不成立'**
  String get appealReject;

  /// No description provided for @appealAnswer.
  ///
  /// In zh, this message translates to:
  /// **'回覆'**
  String get appealAnswer;

  /// No description provided for @err_exam_errAppealPending.
  ///
  /// In zh, this message translates to:
  /// **'這一題已有申訴待回覆'**
  String get err_exam_errAppealPending;

  /// No description provided for @err_exam_errAppealUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'這一題目前無法申訴'**
  String get err_exam_errAppealUnavailable;

  /// No description provided for @err_exam_errAppealAnswered.
  ///
  /// In zh, this message translates to:
  /// **'這則申訴已經有人回覆'**
  String get err_exam_errAppealAnswered;

  /// No description provided for @v_exam_validation_appealReason.
  ///
  /// In zh, this message translates to:
  /// **'不成立時請填寫原因'**
  String get v_exam_validation_appealReason;

  /// No description provided for @v_exports_validation_versionMissing.
  ///
  /// In zh, this message translates to:
  /// **'沒有這個版本'**
  String get v_exports_validation_versionMissing;

  /// No description provided for @guestTitle.
  ///
  /// In zh, this message translates to:
  /// **'作答'**
  String get guestTitle;

  /// No description provided for @guestCode.
  ///
  /// In zh, this message translates to:
  /// **'代碼'**
  String get guestCode;

  /// No description provided for @guestNickname.
  ///
  /// In zh, this message translates to:
  /// **'暱稱'**
  String get guestNickname;

  /// No description provided for @guestJoin.
  ///
  /// In zh, this message translates to:
  /// **'進入'**
  String get guestJoin;

  /// No description provided for @guestWaiting.
  ///
  /// In zh, this message translates to:
  /// **'等待老師開放下一題'**
  String get guestWaiting;

  /// No description provided for @guestRight.
  ///
  /// In zh, this message translates to:
  /// **'答對了'**
  String get guestRight;

  /// No description provided for @guestWrong.
  ///
  /// In zh, this message translates to:
  /// **'答錯了'**
  String get guestWrong;

  /// No description provided for @guestSignInToKeep.
  ///
  /// In zh, this message translates to:
  /// **'登入以保留作答'**
  String get guestSignInToKeep;

  /// No description provided for @guestClaimNotice.
  ///
  /// In zh, this message translates to:
  /// **'這台裝置上有訪客作答'**
  String get guestClaimNotice;

  /// No description provided for @guestClaimMove.
  ///
  /// In zh, this message translates to:
  /// **'併入我的帳號'**
  String get guestClaimMove;

  /// No description provided for @guestClaimDismiss.
  ///
  /// In zh, this message translates to:
  /// **'不是我的'**
  String get guestClaimDismiss;

  /// No description provided for @guestClaimed.
  ///
  /// In zh, this message translates to:
  /// **'已併入你的帳號'**
  String get guestClaimed;

  /// No description provided for @guestClaimLater.
  ///
  /// In zh, this message translates to:
  /// **'作答結束後才能併入'**
  String get guestClaimLater;

  /// No description provided for @guestAllow.
  ///
  /// In zh, this message translates to:
  /// **'開放訪客作答'**
  String get guestAllow;

  /// No description provided for @guestCount.
  ///
  /// In zh, this message translates to:
  /// **'訪客 {n} 人'**
  String guestCount(int n);

  /// No description provided for @guestQrLabel.
  ///
  /// In zh, this message translates to:
  /// **'訪客作答的 QR code，代碼 {code}'**
  String guestQrLabel(String code);

  /// No description provided for @guestScan.
  ///
  /// In zh, this message translates to:
  /// **'掃描 QR code 作答'**
  String get guestScan;

  /// No description provided for @guestLinkCopy.
  ///
  /// In zh, this message translates to:
  /// **'複製訪客連結'**
  String get guestLinkCopy;

  /// No description provided for @v_public_validation_nicknameChars.
  ///
  /// In zh, this message translates to:
  /// **'暱稱含有不能使用的字元'**
  String get v_public_validation_nicknameChars;
}

class _AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when language+country codes are specified.
  switch (locale.languageCode) {
    case 'zh':
      {
        switch (locale.countryCode) {
          case 'TW':
            return AppLocalizationsZhTw();
        }
        break;
      }
  }

  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
