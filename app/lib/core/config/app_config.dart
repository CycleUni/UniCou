import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'env.dart';

/// Runtime configuration from `GET /api/v1/config` (SDD §9.2 系統), fetched once before `runApp`.
class AppConfig {
  const AppConfig({
    required this.turnstileSiteKey,
    required this.webAuthMode,
    this.minAppVersion,
    this.passwordMinLength = 8,
    this.joinCodeLength = 6,
    this.rosterMax = 300,
  });

  factory AppConfig.fromJson(Map<String, dynamic> j) {
    final policy = j['policy'] is Map ? Map<String, dynamic>.from(j['policy'] as Map) : const <String, dynamic>{};
    int policyInt(String k, int fallback) => policy[k] is int ? policy[k] as int : fallback;
    final siteKey = j['turnstile_site_key'];
    return AppConfig(
      turnstileSiteKey: siteKey is String && siteKey.isNotEmpty ? siteKey : Env.turnstileSiteKey,
      webAuthMode: j['web_auth_mode'] == 'bearer' ? 'bearer' : 'cookie',
      minAppVersion: j['min_app_version'] as String?,
      passwordMinLength: policyInt('PASSWORD_MIN_LEN', 8),
      joinCodeLength: policyInt('JOIN_CODE_LENGTH', 6),
      rosterMax: policyInt('ROSTER_MAX', 300),
    );
  }

  /// Used when /config cannot be reached: build-time site key, cookie mode (the backend default).
  static const fallback = AppConfig(turnstileSiteKey: Env.turnstileSiteKey, webAuthMode: 'cookie');

  final String turnstileSiteKey;

  /// `cookie` or `bearer` — the backend's WEB_AUTH_MODE (SDD §6.8.4).
  final String webAuthMode;
  final String? minAppVersion;
  final int passwordMinLength;
  final int joinCodeLength;
  final int rosterMax;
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
