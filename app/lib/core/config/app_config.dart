import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/api_base.dart';
import '../storage/local_store.dart';
import '../time/region_terms.dart';
import 'env.dart';

/// Runtime configuration from `GET /api/v1/config` (SDD §9.2, system), fetched once at the start. The last answer is
/// kept ([savedConfig]), so that the next start need not wait for it.
class AppConfig {
  const AppConfig({
    this.reached = true,
    this.saved = false,
    this.passwordSignIn = false,
    this.googleClientId = Env.googleClientId,
    this.googleEnabled = false,
    this.appleEnabled = false,
    this.appleServicesId = Env.appleServicesId,
    this.minAppVersion,
    this.joinCodeLength = 6,
    this.rosterMax = 1000,
    this.assignmentAttachMax = 20,
    this.courseIdleDays = 365,
    this.courseRangeMaxDays = 1096,
    this.terms = const [],
    this.attOnTimeMinDefault = 3,
    this.attLateMinDefault = 5,
    this.attWindowMaxMin = 180,
    this.gpsRadiusDefault = 100,
    this.gpsRadiusMin = 50,
    this.gpsRadiusMax = 500,
    this.attCodeDigits = 6,
    this.imageTypes = const ['image/jpeg', 'image/png', 'image/webp', 'image/heic'],
    this.imageMaxBytes = 10 * 1024 * 1024,
    this.homeworkMaxBytes = 95 * 1024 * 1024,
    this.courseMeetingsMax = 14,
    this.periodsMax = 20,
    this.periodLabelMax = 8,
    this.questionSetItemsMax = 500,
    this.privacyUrl = '',
    this.termsUrl = '',
    this.termsVersion = '',
    this.accountCenterUrl = '',
    this.registerUrl = '',
    this.supportEmail = '',
    this.slidesEnabled = false,
    this.orderingEnabled = false,
    this.decisionCardEnabled = false,
  });

  factory AppConfig.fromJson(Map<String, dynamic> j, {bool saved = false}) {
    final policy = j['policy'] is Map ? Map<String, dynamic>.from(j['policy'] as Map) : const <String, dynamic>{};
    int policyInt(String k, int fallback) => policy[k] is int ? policy[k] as int : fallback;
    return AppConfig(
      saved: saved,
      passwordSignIn: j['password_sign_in'] == true,
      googleClientId: j['google_client_id'] is String ? j['google_client_id'] as String : Env.googleClientId,
      googleEnabled: j['google_enabled'] == true,
      appleEnabled: j['apple_enabled'] == true,
      appleServicesId: j['apple_services_id'] is String ? j['apple_services_id'] as String : Env.appleServicesId,
      minAppVersion: j['min_app_version'] as String?,
      joinCodeLength: policyInt('JOIN_CODE_LENGTH', 6),
      rosterMax: policyInt('ROSTER_MAX', 1000),
      assignmentAttachMax: policyInt('ASSIGNMENT_ATTACH_MAX', 20),
      courseIdleDays: policyInt('COURSE_IDLE_DAYS', 0),
      courseRangeMaxDays: policyInt('COURSE_RANGE_MAX_DAYS', 1096),
      terms: [
        if (j['terms'] is List)
          for (final r in j['terms'] as List) RegionTerms.fromJson(Map<String, dynamic>.from(r as Map)),
      ],
      attOnTimeMinDefault: policyInt('ATT_ON_TIME_MIN_DEFAULT', 3),
      attLateMinDefault: policyInt('ATT_LATE_MIN_DEFAULT', 5),
      attWindowMaxMin: policyInt('ATT_WINDOW_MAX_MIN', 180),
      gpsRadiusDefault: policyInt('ATT_GPS_RADIUS_M', 100),
      gpsRadiusMin: policyInt('ATT_GPS_RADIUS_MIN_M', 50),
      gpsRadiusMax: policyInt('ATT_GPS_RADIUS_MAX_M', 500),
      attCodeDigits: policyInt('ATT_CODE_DIGITS', 6),
      imageTypes: policy['IMAGE_TYPES'] is List ? [for (final t in policy['IMAGE_TYPES'] as List) '$t'] : fallback.imageTypes,
      imageMaxBytes: policyInt('IMAGE_MAX_BYTES', 10 * 1024 * 1024),
      homeworkMaxBytes: policyInt('HOMEWORK_MAX_BYTES', 95 * 1024 * 1024),
      courseMeetingsMax: policyInt('COURSE_MEETINGS_MAX', 14),
      periodsMax: policyInt('PERIODS_MAX', 20),
      periodLabelMax: policyInt('PERIOD_LABEL_MAX', 8),
      questionSetItemsMax: policyInt('QUESTION_SET_ITEMS_MAX', 500),
      privacyUrl: j['privacy_url'] is String ? j['privacy_url'] as String : '',
      termsUrl: j['terms_url'] is String ? j['terms_url'] as String : '',
      termsVersion: j['terms_version'] is String ? j['terms_version'] as String : '',
      accountCenterUrl: j['account_center_url'] is String ? j['account_center_url'] as String : '',
      registerUrl: j['register_url'] is String ? j['register_url'] as String : '',
      supportEmail: j['support_email'] is String ? j['support_email'] as String : '',
      slidesEnabled: j['slides_enabled'] == true,
      orderingEnabled: j['ordering_enabled'] == true,
      decisionCardEnabled: j['decision_card_enabled'] == true,
    );
  }

  /// Used when /config cannot be reached.
  static const fallback = AppConfig();

  /// [fallback], because the server did not answer when the App started: nothing is known about how to sign in.
  static const unreached = AppConfig(reached: false);

  /// False: the server did not answer (see [unreached]).
  final bool reached;

  /// The answer an earlier start got ([savedConfig]): in use until the server answers again.
  final bool saved;

  /// The e-mail / password form: a local development server only (`password_sign_in` of /config).
  final bool passwordSignIn;

  /// Web client id for a Google sign-in made here (`google_client_id` of /config, local accounts only); empty = none.
  final String googleClientId;

  /// With shared accounts: CycleUni's page offers Google (`google_enabled`), so a Google button leads there.
  final bool googleEnabled;

  /// Sign in with Apple is configured on the server (`apple_enabled` of /config).
  final bool appleEnabled;

  /// Sign in with Apple on the web: the Services ID (`apple_services_id` of /config); empty = no Apple button there.
  final String appleServicesId;

  final String? minAppVersion;

  final int joinCodeLength;
  final int rosterMax;

  /// Brief attachments of one assignment (SDD §22.62).
  final int assignmentAttachMax;

  /// SDD §22.71: days without activity before a course with no end is archived (0: the server only knows terms), and how
  /// far from today, and how long, dates picked by hand may be.
  final int courseIdleDays;
  final int courseRangeMaxDays;

  /// SDD §22.75: every region's current and next term when the config was read; empty from an older server.
  final List<RegionTerms> terms;

  /// D-09 time window defaults and the GPS radius range (D-03), from the backend policy.
  final int attOnTimeMinDefault;
  final int attLateMinDefault;
  final int attWindowMaxMin;
  final int gpsRadiusDefault;
  final int gpsRadiusMin;
  final int gpsRadiusMax;

  /// Digits of the rotating check-in code.
  final int attCodeDigits;

  /// Upload limits (SDD §13.2, D-15).
  final List<String> imageTypes;
  final int imageMaxBytes;
  final int homeworkMaxBytes;

  /// Timetable: meeting times per course (SDD §22.10).
  final int courseMeetingsMax;

  /// Class-period tables (SDD §22.10): periods per table and label length.
  final int periodsMax;
  final int periodLabelMax;

  /// Questions one personal set may hold (SDD §22.95).
  final int questionSetItemsMax;

  /// Privacy Policy and Terms of Service, published separately (`PRIVACY_URL` / `TERMS_URL` vars); empty = no link.
  final String privacyUrl;
  final String termsUrl;

  /// The terms version users must accept (`POLICY.TERMS_VERSION`); the account (`GET /me`) carries it too.
  final String termsVersion;

  /// The shared account center, where a person manages their own accounts; empty = none (local accounts).
  final String accountCenterUrl;

  /// The account center's sign-up page; empty = not offered.
  final String registerUrl;

  /// Support mailbox (`support_email` of /config, SDD §22.44); empty = none given.
  final String supportEmail;

  /// SDD §22.51.3: the backend has slides with live questions switched on.
  final bool slidesEnabled;

  /// SDD §22.59.4: the backend takes new ordering questions.
  final bool orderingEnabled;

  /// SDD §22.57.2: the decision card after a choice question is switched on.
  final bool decisionCardEnabled;
}

/// The configuration in use.
final appConfigProvider = Provider<AppConfig>((ref) => ref.watch(appConfigSourceProvider));

/// Overridden in main() with the config fetched before the first frame, or on its way ([configForStart]).
final appConfigSourceProvider = NotifierProvider<AppConfigSource, AppConfig>(AppConfigSource.new);

/// Fetches the config; tests answer in its place.
final appConfigLoaderProvider = Provider<Future<AppConfig> Function()>(
  (ref) =>
      () => loadAppConfig(apiBaseUrl(Env.apiBase, Uri.base)),
);

class AppConfigSource extends Notifier<AppConfig> {
  AppConfigSource([this._start = AppConfig.fallback, this._late]);

  final AppConfig _start;

  /// The answer the App did not wait for ([configForStart]).
  final Future<AppConfig>? _late;

  @override
  AppConfig build() {
    if (_late case final late?) unawaited(_takeOver(late));
    return _start;
  }

  /// Nothing changes without an answer, or when Retry ([reload]) already got one. A saved config gives way to it.
  Future<void> _takeOver(Future<AppConfig> late) async {
    final config = await late;
    if (ref.mounted && config.reached && (!state.reached || state.saved)) state = config;
  }

  /// The App was started without a connection: asks again. False: still no answer.
  Future<bool> reload() async {
    final config = await ref.read(appConfigLoaderProvider)();
    if (!ref.mounted) return false;
    if (config.reached) state = config;
    return config.reached;
  }
}

/// iOS hands a link that opened the App over only once the first frame is drawn, and gives it up without a word 3 s after
/// the start (`sendDeepLinkToFramework` in `FlutterEngine.mm`), so a slow `/config` must not hold that frame up.
const iosFirstFrameConfigWait = Duration(milliseconds: 1500);

/// What the App starts with, and the answer that is still on its way when it does not wait for it.
///
/// With a [saved] config nothing is waited for. Without one, iOS waits [iosFirstFrameConfigWait] at most (the sign-in
/// page says that there is no connection until the answer arrives) and the other platforms wait for [pending].
Future<(AppConfig, Future<AppConfig>?)> configForStart(Future<AppConfig> pending, {required bool ios, AppConfig? saved}) async {
  if (saved != null) return (saved, pending);
  if (!ios) return (await pending, null);
  return pending
      .then<(AppConfig, Future<AppConfig>?)>((config) => (config, null))
      .timeout(iosFirstFrameConfigWait, onTimeout: () => (AppConfig.unreached, pending));
}

/// Where the last answer of `/config` is kept, as the server sent it. Nothing in it is personal: it stays through
/// sign-out.
const _savedConfigKey = StoreKey.global('app_config');

/// The config of an earlier start, or null when there is none that can be read within [wait]: the start then goes on
/// as if nothing had been stored.
Future<AppConfig?> savedConfig({LocalStore store = const LocalStore(), Duration wait = const Duration(seconds: 1)}) async {
  try {
    final raw = await store.getString(_savedConfigKey).timeout(wait, onTimeout: () => null);
    if (raw == null) return null;
    final json = jsonDecode(raw);
    return json is Map<String, dynamic> ? AppConfig.fromJson(json, saved: true) : null;
  } on Object {
    return null;
  }
}

/// One GET with a short timeout; any failure falls back so the app still starts (the login screen
/// then says that there is no connection and offers to try again). An answer is kept for [savedConfig]; a failure
/// leaves the last one in place.
Future<AppConfig> loadAppConfig(String apiBaseUrl, {HttpClientAdapter? adapter, LocalStore store = const LocalStore()}) async {
  final dio = Dio(BaseOptions(baseUrl: apiBaseUrl, connectTimeout: const Duration(seconds: 5), receiveTimeout: const Duration(seconds: 5)));
  if (adapter != null) dio.httpClientAdapter = adapter;
  try {
    final res = await dio.get<Map<String, dynamic>>('/config');
    final data = res.data;
    final config = AppConfig.fromJson(data ?? const {});
    // Not waited for: the start does not hang on storage, and [LocalStore] does not throw.
    if (data != null) unawaited(store.setString(_savedConfigKey, jsonEncode(data)));
    return config;
  } on Object {
    return AppConfig.unreached;
  } finally {
    dio.close();
  }
}
