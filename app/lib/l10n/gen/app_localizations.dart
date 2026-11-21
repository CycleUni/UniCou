import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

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
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates = <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('zh'), Locale('zh', 'TW')];

  /// Application name
  ///
  /// In zh, this message translates to:
  /// **'UniCou'**
  String get appTitle;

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

  /// No description provided for @requestIdLabel.
  ///
  /// In zh, this message translates to:
  /// **'錯誤代碼：{requestId}'**
  String requestIdLabel(String requestId);

  /// No description provided for @copied.
  ///
  /// In zh, this message translates to:
  /// **'已複製'**
  String get copied;

  /// No description provided for @err_admin_errSelfModify.
  ///
  /// In zh, this message translates to:
  /// **'無法修改自己的帳號權限'**
  String get err_admin_errSelfModify;

  /// No description provided for @err_attendance_errAnotherOpen.
  ///
  /// In zh, this message translates to:
  /// **'已有進行中的點名，請先結束再開新的'**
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

  /// No description provided for @err_auth_errInvalidToken.
  ///
  /// In zh, this message translates to:
  /// **'連結無效或已過期'**
  String get err_auth_errInvalidToken;

  /// No description provided for @err_auth_errRecentSignInRequired.
  ///
  /// In zh, this message translates to:
  /// **'為了安全，請重新登入後再操作'**
  String get err_auth_errRecentSignInRequired;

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

  /// No description provided for @err_auth_errTurnstileFailed.
  ///
  /// In zh, this message translates to:
  /// **'機器人驗證失敗，請再試一次'**
  String get err_auth_errTurnstileFailed;

  /// No description provided for @err_client_errNetwork.
  ///
  /// In zh, this message translates to:
  /// **'目前離線或網路不穩，請檢查網路後再試'**
  String get err_client_errNetwork;

  /// No description provided for @err_client_errUnknown.
  ///
  /// In zh, this message translates to:
  /// **'發生未知錯誤，請稍後再試'**
  String get err_client_errUnknown;

  /// No description provided for @err_common_errConflict.
  ///
  /// In zh, this message translates to:
  /// **'資料已被其他人修改，請重新載入'**
  String get err_common_errConflict;

  /// No description provided for @err_common_errForbidden.
  ///
  /// In zh, this message translates to:
  /// **'沒有權限執行這個操作'**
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

  /// No description provided for @err_common_errNotFound.
  ///
  /// In zh, this message translates to:
  /// **'找不到資料'**
  String get err_common_errNotFound;

  /// No description provided for @err_common_errPayloadTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'資料太大，無法上傳'**
  String get err_common_errPayloadTooLarge;

  /// No description provided for @err_common_errThrottled.
  ///
  /// In zh, this message translates to:
  /// **'操作太頻繁，請稍後再試'**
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

  /// No description provided for @err_courses_errNotStudentAccount.
  ///
  /// In zh, this message translates to:
  /// **'只有學生帳號可以加入課程'**
  String get err_courses_errNotStudentAccount;

  /// No description provided for @err_courses_errRosterFull.
  ///
  /// In zh, this message translates to:
  /// **'課程人數已達上限'**
  String get err_courses_errRosterFull;

  /// No description provided for @err_export_errExpired.
  ///
  /// In zh, this message translates to:
  /// **'匯出檔已過期，請重新匯出'**
  String get err_export_errExpired;

  /// No description provided for @err_export_errNotReady.
  ///
  /// In zh, this message translates to:
  /// **'匯出檔尚未完成'**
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

  /// No description provided for @err_live_errAlreadyAnswered.
  ///
  /// In zh, this message translates to:
  /// **'已作答，這題不開放修改'**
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
  /// **'題目已播放，無法修改內容'**
  String get err_live_errNotEditable;

  /// No description provided for @err_live_errNotOpenable.
  ///
  /// In zh, this message translates to:
  /// **'題目尚未完成，無法播放'**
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
  /// **'無法移除教師或助教'**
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
}

class _AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>['zh'].contains(locale.languageCode);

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
