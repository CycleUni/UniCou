import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../shared/paging/paged.dart';

/// How strictly an activity asks for Safe Exam Browser (`seb_settings.mode`).
enum SebMode {
  off,
  record,
  required;

  static SebMode of(String? v) => SebMode.values.firstWhere((m) => m.name == v, orElse: () => SebMode.off);
}

/// Which key a request must prove (`seb_settings.verify`).
enum SebVerify {
  configKey('config_key'),
  browserExamKey('browser_exam_key'),
  either('either'),
  both('both');

  const SebVerify(this.wire);
  final String wire;

  static SebVerify of(String? v) => SebVerify.values.firstWhere((m) => m.wire == v, orElse: () => SebVerify.configKey);
  bool get needsBek => this != SebVerify.configKey;
}

/// The options of the generated settings file. A null member is "not set here": the template or SEB's own default applies.
class SebOptions {
  const SebOptions({
    this.allowQuit,
    this.allowedHosts = const [],
    this.allowSpellcheck,
    this.allowBackForward,
    this.allowReload,
    this.showTaskbar,
    this.audioControl,
    this.fullscreen,
    this.clearCookies,
    this.useTemplateAsIs = false,
  });

  factory SebOptions.fromJson(Map<String, dynamic> j) => SebOptions(
    allowQuit: j['allow_quit'] as bool?,
    allowedHosts: [for (final h in (j['allowed_hosts'] as List<dynamic>? ?? const [])) h as String],
    allowSpellcheck: j['allow_spellcheck'] as bool?,
    allowBackForward: j['allow_back_forward'] as bool?,
    allowReload: j['allow_reload'] as bool?,
    showTaskbar: j['show_taskbar'] as bool?,
    audioControl: j['audio_control'] as bool?,
    fullscreen: j['view_mode'] == null ? null : j['view_mode'] == 'fullscreen',
    clearCookies: j['clear_cookies'] as bool?,
    useTemplateAsIs: j['use_template_as_is'] as bool? ?? false,
  );

  final bool? allowQuit;
  final List<String> allowedHosts;
  final bool? allowSpellcheck;
  final bool? allowBackForward;
  final bool? allowReload;
  final bool? showTaskbar;
  final bool? audioControl;
  final bool? fullscreen;
  final bool? clearCookies;
  final bool useTemplateAsIs;

  Map<String, dynamic> toJson() => {
    'allow_quit': ?allowQuit,
    if (allowedHosts.isNotEmpty) 'allowed_hosts': allowedHosts,
    'allow_spellcheck': ?allowSpellcheck,
    'allow_back_forward': ?allowBackForward,
    'allow_reload': ?allowReload,
    'show_taskbar': ?showTaskbar,
    'audio_control': ?audioControl,
    if (fullscreen != null) 'view_mode': fullscreen! ? 'fullscreen' : 'window',
    'clear_cookies': ?clearCookies,
    if (useTemplateAsIs) 'use_template_as_is': true,
  };
}

class SebExempt {
  const SebExempt({required this.userId, required this.displayName});
  final String userId;
  final String displayName;
}

/// `GET /activities/{aid}/seb/settings`.
class SebSettings {
  const SebSettings({
    required this.mode,
    required this.verify,
    required this.bek,
    required this.options,
    required this.hasQuitPassword,
    required this.templatePresent,
    required this.configKey,
    required this.startUrl,
    required this.exempt,
  });

  factory SebSettings.fromJson(Map<String, dynamic> j) => SebSettings(
    mode: SebMode.of(j['mode'] as String?),
    verify: SebVerify.of(j['verify'] as String?),
    bek: [for (final k in (j['bek'] as List<dynamic>? ?? const [])) k as String],
    options: SebOptions.fromJson(Map<String, dynamic>.from(j['options'] as Map? ?? const {})),
    hasQuitPassword: j['has_quit_password'] as bool? ?? false,
    templatePresent: (j['template'] as Map?)?['present'] as bool? ?? false,
    configKey: j['config_key'] as String? ?? '',
    startUrl: j['start_url'] as String? ?? '',
    exempt: [
      for (final e in (j['exempt'] as List<dynamic>? ?? const []))
        SebExempt(userId: (e as Map)['user_id'] as String, displayName: e['display_name'] as String? ?? ''),
    ],
  );

  final SebMode mode;
  final SebVerify verify;
  final List<String> bek;
  final SebOptions options;
  final bool hasQuitPassword;
  final bool templatePresent;

  /// Derived by the server from the generated file; shown so a teacher can compare it with SEB's own.
  final String configKey;
  final String startUrl;
  final List<SebExempt> exempt;
}

/// What the page sends when saving. [quitPassword]: null keeps it, '' removes it, other text sets it.
class SebSettingsInput {
  const SebSettingsInput({required this.mode, required this.verify, required this.bek, required this.options, this.quitPassword});
  final SebMode mode;
  final SebVerify verify;
  final List<String> bek;
  final SebOptions options;
  final String? quitPassword;

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'verify': verify.wire,
    'bek': bek,
    'options': options.toJson(),
    if (quitPassword != null) 'quit_password': quitPassword!.isEmpty ? null : quitPassword,
  };
}

/// `GET /activities/{aid}/seb/status`: does this very request satisfy the activity's SEB setting.
class SebStatus {
  const SebStatus({required this.mode, required this.required, required this.exempt, required this.satisfied});
  factory SebStatus.fromJson(Map<String, dynamic> j) => SebStatus(
    mode: SebMode.of(j['mode'] as String?),
    required: j['required'] as bool? ?? false,
    exempt: j['exempt'] as bool? ?? false,
    satisfied: j['satisfied'] as bool? ?? true,
  );
  final SebMode mode;
  final bool required;
  final bool exempt;
  final bool satisfied;
}

class SebLaunch {
  const SebLaunch({required this.launchUrl, required this.downloadUrl});
  factory SebLaunch.fromJson(Map<String, dynamic> j) =>
      SebLaunch(launchUrl: j['launch_url'] as String, downloadUrl: j['download_url'] as String);
  final String launchUrl;
  final String downloadUrl;
}

class SebEvent {
  const SebEvent({required this.id, required this.userId, required this.displayName, required this.reason, required this.enforced, required this.at});
  factory SebEvent.fromJson(Map<String, dynamic> j) => SebEvent(
    id: j['id'] as String,
    userId: j['user_id'] as String,
    displayName: j['display_name'] as String? ?? '',
    reason: j['reason'] as String? ?? '',
    enforced: j['enforced'] as bool? ?? false,
    at: DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt()),
  );
  final String id;
  final String userId;
  final String displayName;

  /// `seb.required` (no SEB keys at all) or `seb.invalid` (keys that do not match).
  final String reason;
  final bool enforced;
  final DateTime at;
}

/// The Safe Exam Browser endpoints (docs/05-seb-api.md §4).
class SebRepository {
  SebRepository(this._api);
  final ApiClient _api;

  Future<SebSettings> settings(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/seb/settings');
    return SebSettings.fromJson(res.data!);
  });

  Future<SebSettings> save(String aid, SebSettingsInput input) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/activities/$aid/seb/settings', data: input.toJson());
    return SebSettings.fromJson(res.data!);
  });

  /// A `.seb` exported from SEB's Config Tool. An encrypted one needs its [password]; the server answers 400 with
  /// `reason` `seb.password` (missing or wrong), `seb.template` (not a settings file) or `seb.unsupported`.
  Future<SebSettings> uploadTemplate(String aid, Uint8List file, {String? password}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/activities/$aid/seb/template',
      data: {'file': base64Encode(file), 'password': ?password},
    );
    return SebSettings.fromJson(res.data!);
  });

  Future<SebSettings> removeTemplate(String aid) => apiCall(() async {
    final res = await _api.dio.delete<Map<String, dynamic>>('/activities/$aid/seb/template');
    return SebSettings.fromJson(res.data!);
  });

  Future<Uint8List> configFile(String aid) => apiCall(() async {
    final res = await _api.dio.get<List<int>>('/activities/$aid/seb/config', options: Options(responseType: ResponseType.bytes));
    return Uint8List.fromList(res.data!);
  });

  Future<SebLaunch> launch(String aid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/activities/$aid/seb/launch');
    return SebLaunch.fromJson(res.data!);
  });

  Future<SebStatus> status(String aid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/activities/$aid/seb/status');
    return SebStatus.fromJson(res.data!);
  });

  Future<Page<SebEvent>> events(String aid, {String? cursor, int limit = 50}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/activities/$aid/seb/events',
      queryParameters: {'limit': limit, 'cursor': ?cursor},
    );
    return Page.fromJson(res.data!, SebEvent.fromJson);
  });

  Future<void> setExempt(String aid, String userId, {required bool exempt}) => apiCall(() async {
    await _api.dio.put<Map<String, dynamic>>('/activities/$aid/seb/exempt/$userId', data: {'exempt': exempt});
  });
}

final sebRepositoryProvider = Provider<SebRepository>((ref) => SebRepository(ref.watch(apiClientProvider)));
