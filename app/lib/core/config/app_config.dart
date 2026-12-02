import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'env.dart';

/// Runtime configuration from `GET /api/v1/config` (SDD §9.2 系統), fetched once before `runApp`.
class AppConfig {
  const AppConfig({
    required this.turnstileSiteKey,
    required this.webAuthMode,
    this.googleClientId = Env.googleClientId,
    this.signupEnabled = true,
    this.minAppVersion,
    this.passwordMinLength = 8,
    this.joinCodeLength = 6,
    this.rosterMax = 300,
    this.attOnTimeMinDefault = 3,
    this.attLateMinDefault = 5,
    this.attWindowMaxMin = 180,
    this.gpsRadiusDefault = 100,
    this.gpsRadiusMin = 50,
    this.gpsRadiusMax = 500,
    this.imageTypes = const ['image/jpeg', 'image/png', 'image/webp', 'image/heic'],
    this.imageMaxBytes = 10 * 1024 * 1024,
    this.homeworkMaxBytes = 100 * 1024 * 1024,
    this.courseMeetingsMax = 14,
    this.periodsMax = 20,
    this.periodLabelMax = 8,
  });

  factory AppConfig.fromJson(Map<String, dynamic> j) {
    final policy = j['policy'] is Map ? Map<String, dynamic>.from(j['policy'] as Map) : const <String, dynamic>{};
    int policyInt(String k, int fallback) => policy[k] is int ? policy[k] as int : fallback;
    final siteKey = j['turnstile_site_key'];
    return AppConfig(
      turnstileSiteKey: siteKey is String && siteKey.isNotEmpty ? siteKey : Env.turnstileSiteKey,
      webAuthMode: j['web_auth_mode'] == 'bearer' ? 'bearer' : 'cookie',
      googleClientId: j['google_client_id'] is String ? j['google_client_id'] as String : Env.googleClientId,
      // Older servers did not send it: sign-up was open then.
      signupEnabled: j['signup_enabled'] as bool? ?? true,
      minAppVersion: j['min_app_version'] as String?,
      passwordMinLength: policyInt('PASSWORD_MIN_LEN', 8),
      joinCodeLength: policyInt('JOIN_CODE_LENGTH', 6),
      rosterMax: policyInt('ROSTER_MAX', 300),
      attOnTimeMinDefault: policyInt('ATT_ON_TIME_MIN_DEFAULT', 3),
      attLateMinDefault: policyInt('ATT_LATE_MIN_DEFAULT', 5),
      attWindowMaxMin: policyInt('ATT_WINDOW_MAX_MIN', 180),
      gpsRadiusDefault: policyInt('ATT_GPS_RADIUS_M', 100),
      gpsRadiusMin: policyInt('ATT_GPS_RADIUS_MIN_M', 50),
      gpsRadiusMax: policyInt('ATT_GPS_RADIUS_MAX_M', 500),
      imageTypes: policy['IMAGE_TYPES'] is List ? [for (final t in policy['IMAGE_TYPES'] as List) '$t'] : fallback.imageTypes,
      imageMaxBytes: policyInt('IMAGE_MAX_BYTES', 10 * 1024 * 1024),
      homeworkMaxBytes: policyInt('HOMEWORK_MAX_BYTES', 100 * 1024 * 1024),
      courseMeetingsMax: policyInt('COURSE_MEETINGS_MAX', 14),
      periodsMax: policyInt('PERIODS_MAX', 20),
      periodLabelMax: policyInt('PERIOD_LABEL_MAX', 8),
    );
  }

  /// Used when /config cannot be reached: build-time site key, cookie mode (the backend default).
  static const fallback = AppConfig(turnstileSiteKey: Env.turnstileSiteKey, webAuthMode: 'cookie');

  final String turnstileSiteKey;

  /// Google sign-in web client id (`google_client_id` of /config); empty = Google sign-in is off.
  final String googleClientId;

  /// SDD §22.15: e-mail/password self-registration is open (local / test only); otherwise accounts come from
  /// Google (later Apple and school SSO) and the "sign up" link is hidden.
  final bool signupEnabled;

  /// `cookie` or `bearer` — the backend's WEB_AUTH_MODE (SDD §6.8.4).
  final String webAuthMode;
  final String? minAppVersion;
  final int passwordMinLength;
  final int joinCodeLength;
  final int rosterMax;

  /// D-09 time window defaults and the GPS radius range (D-03), from the backend policy.
  final int attOnTimeMinDefault;
  final int attLateMinDefault;
  final int attWindowMaxMin;
  final int gpsRadiusDefault;
  final int gpsRadiusMin;
  final int gpsRadiusMax;

  /// Upload limits (SDD §13.2, D-15).
  final List<String> imageTypes;
  final int imageMaxBytes;
  final int homeworkMaxBytes;

  /// Timetable: meeting times per course (SDD §22.10).
  final int courseMeetingsMax;

  /// Class-period tables (SDD §22.10): periods per table and label length.
  final int periodsMax;
  final int periodLabelMax;
}

/// Overridden in main() with the fetched config.
final appConfigProvider = Provider<AppConfig>((ref) => AppConfig.fallback);

/// One GET with a short timeout; any failure falls back so the app still starts (the login screen
/// then fails closed on Turnstile if the key is missing).
Future<AppConfig> loadAppConfig(String apiBaseUrl, {HttpClientAdapter? adapter}) async {
  final dio = Dio(BaseOptions(baseUrl: apiBaseUrl, connectTimeout: const Duration(seconds: 5), receiveTimeout: const Duration(seconds: 5)));
  if (adapter != null) dio.httpClientAdapter = adapter;
  try {
    final res = await dio.get<Map<String, dynamic>>('/config');
    return AppConfig.fromJson(res.data ?? const {});
  } on Object {
    return AppConfig.fallback;
  } finally {
    dio.close();
  }
}

/// The URL fragment the app was opened with (`#token=…` on activation / verification links, A-11),
/// captured before the router runs and then removed from the address bar.
final launchFragmentProvider = Provider<String>((ref) => '');

/// `token` from a fragment like `token=abc`.
String? fragmentToken(String fragment) {
  if (fragment.isEmpty) return null;
  final t = Uri.splitQueryString(fragment)['token'];
  return t == null || t.isEmpty ? null : t;
}
