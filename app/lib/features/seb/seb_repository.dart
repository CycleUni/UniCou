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
    this.prohibitedProcesses = const [],
    this.permittedProcesses = const [],
    this.allowSpellcheck,
    this.allowBackForward,
    this.allowReload,
    this.showTaskbar,
    this.audioControl,
    this.fullscreen,
    this.clearCookies,
    this.useTemplateAsIs = false,
    this.openBook = false,
    this.narrowUrlFilter = false,
  });

  factory SebOptions.fromJson(Map<String, dynamic> j) => SebOptions(
    allowQuit: j['allow_quit'] as bool?,
    allowedHosts: [for (final h in (j['allowed_hosts'] as List<dynamic>? ?? const [])) h as String],
    prohibitedProcesses: [for (final h in (j['prohibited_processes'] as List<dynamic>? ?? const [])) h as String],
    permittedProcesses: [for (final h in (j['permitted_processes'] as List<dynamic>? ?? const [])) h as String],
    allowSpellcheck: j['allow_spellcheck'] as bool?,
    allowBackForward: j['allow_back_forward'] as bool?,
    allowReload: j['allow_reload'] as bool?,
    showTaskbar: j['show_taskbar'] as bool?,
    audioControl: j['audio_control'] as bool?,
    fullscreen: j['view_mode'] == null ? null : j['view_mode'] == 'fullscreen',
    clearCookies: j['clear_cookies'] as bool?,
    useTemplateAsIs: j['use_template_as_is'] as bool? ?? false,
    openBook: j['open_book'] as bool? ?? false,
    narrowUrlFilter: j['narrow_url_filter'] as bool? ?? false,
  );

  final bool? allowQuit;
  final List<String> allowedHosts;

  /// Programs SEB refuses to run next to the exam (blacklist) and programs it lets run (whitelist).
  final List<String> prohibitedProcesses;
  final List<String> permittedProcesses;
  final bool? allowSpellcheck;
  final bool? allowBackForward;
  final bool? allowReload;
  final bool? showTaskbar;
  final bool? audioControl;
  final bool? fullscreen;
  final bool? clearCookies;
  final bool useTemplateAsIs;

  /// Open-book exam: inside SEB the course announcements (its materials) can be opened too.
  final bool openBook;

  /// The settings file allows only the addresses the exam needs, not the whole site (not yet tried on a real SEB).
  final bool narrowUrlFilter;

  Map<String, dynamic> toJson() => {
    'allow_quit': ?allowQuit,
    if (allowedHosts.isNotEmpty) 'allowed_hosts': allowedHosts,
    if (prohibitedProcesses.isNotEmpty) 'prohibited_processes': prohibitedProcesses,
    if (permittedProcesses.isNotEmpty) 'permitted_processes': permittedProcesses,
    'allow_spellcheck': ?allowSpellcheck,
    'allow_back_forward': ?allowBackForward,
    'allow_reload': ?allowReload,
    'show_taskbar': ?showTaskbar,
    'audio_control': ?audioControl,
    if (fullscreen != null) 'view_mode': fullscreen! ? 'fullscreen' : 'window',
    'clear_cookies': ?clearCookies,
    if (useTemplateAsIs) 'use_template_as_is': true,
    if (openBook) 'open_book': true,
    if (narrowUrlFilter) 'narrow_url_filter': true,
  };
}

/// Windows "Take a Test" for the activity. It cannot be checked by the server: the page reports it, so it is a deterrent.
class TatSettings {
  const TatSettings({
    this.mode = SebMode.off,
    this.enforceLockdown = true,
    this.textSuggestions = false,
    this.printing = false,
    this.screenCapture = false,
  });

  factory TatSettings.fromJson(Map<String, dynamic> j) => TatSettings(
    mode: SebMode.of(j['mode'] as String?),
    enforceLockdown: j['enforce_lockdown'] as bool? ?? true,
    textSuggestions: j['text_suggestions'] as bool? ?? false,
    printing: j['printing'] as bool? ?? false,
    screenCapture: j['screen_capture'] as bool? ?? false,
  );

  final SebMode mode;
  final bool enforceLockdown;
  final bool textSuggestions;
  final bool printing;
  final bool screenCapture;

  TatSettings copyWith({SebMode? mode, bool? enforceLockdown, bool? textSuggestions, bool? printing, bool? screenCapture}) => TatSettings(
    mode: mode ?? this.mode,
    enforceLockdown: enforceLockdown ?? this.enforceLockdown,
    textSuggestions: textSuggestions ?? this.textSuggestions,
    printing: printing ?? this.printing,
    screenCapture: screenCapture ?? this.screenCapture,
  );

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'enforce_lockdown': enforceLockdown,
    'text_suggestions': textSuggestions,
    'printing': printing,
    'screen_capture': screenCapture,
  };
}

/// Checks made in an ordinary browser, with no app: the exam page reports tab switches, leaving full screen and
/// copy / paste / context-menu use. They are recorded for the teacher and never block a student.
class BrowserChecks {
  const BrowserChecks({
    this.enabled = false,
    this.tabSwitch = true,
    this.fullscreen = false,
    this.clipboard = true,
    this.contextMenu = true,
  });

  factory BrowserChecks.fromJson(Map<String, dynamic> j) => BrowserChecks(
    enabled: j['enabled'] as bool? ?? false,
    tabSwitch: j['tab_switch'] as bool? ?? true,
    fullscreen: j['fullscreen'] as bool? ?? false,
    clipboard: j['clipboard'] as bool? ?? true,
    contextMenu: j['context_menu'] as bool? ?? true,
  );

  final bool enabled;
  final bool tabSwitch;
  final bool fullscreen;
  final bool clipboard;
  final bool contextMenu;

  BrowserChecks copyWith({bool? enabled, bool? tabSwitch, bool? fullscreen, bool? clipboard, bool? contextMenu}) => BrowserChecks(
    enabled: enabled ?? this.enabled,
    tabSwitch: tabSwitch ?? this.tabSwitch,
    fullscreen: fullscreen ?? this.fullscreen,
    clipboard: clipboard ?? this.clipboard,
    contextMenu: contextMenu ?? this.contextMenu,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'tab_switch': tabSwitch,
    'fullscreen': fullscreen,
    'clipboard': clipboard,
    'context_menu': contextMenu,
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
    this.templateStartUrl,
    this.tat = const TatSettings(),
    this.browser = const BrowserChecks(),
    this.tatUrl = '',
    this.strictNonce = false,
    this.ipAllow = const [],
    this.hasProctorPassword = false,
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
    templateStartUrl: (j['template'] as Map?)?['start_url'] as String?,
    tat: TatSettings.fromJson(Map<String, dynamic>.from(j['take_a_test'] as Map? ?? const {})),
    browser: BrowserChecks.fromJson(Map<String, dynamic>.from(j['browser_checks'] as Map? ?? const {})),
    tatUrl: j['take_a_test_url'] as String? ?? '',
    strictNonce: j['strict_nonce'] as bool? ?? false,
    ipAllow: [for (final r in (j['ip_allow'] as List<dynamic>? ?? const [])) r as String],
    hasProctorPassword: j['has_proctor_password'] as bool? ?? false,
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

  /// The uploaded template's own start URL (null without one): what SEB opens when it is used as it is.
  final String? templateStartUrl;
  final List<SebExempt> exempt;
  final TatSettings tat;
  final BrowserChecks browser;

  /// The link that opens this exam in Take a Test (shown so staff can try it).
  final String tatUrl;

  /// Every protected request needs a recent nonce under the hash (docs/05-seb-api.md §2.7).
  final bool strictNonce;

  /// Classroom network ranges (CIDR); empty = anywhere (§2.8).
  final List<String> ipAllow;

  /// The handed-out `.seb` files are encrypted with a proctor password (the password itself is never sent back).
  final bool hasProctorPassword;
}

/// What the page sends when saving. [quitPassword]: null keeps it, '' removes it, other text sets it.
class SebSettingsInput {
  const SebSettingsInput({
    required this.mode,
    required this.verify,
    required this.bek,
    required this.options,
    this.tat = const TatSettings(),
    this.browser = const BrowserChecks(),
    this.quitPassword,
    this.strictNonce = false,
    this.ipAllow = const [],
    this.proctorPassword,
  });
  final SebMode mode;
  final SebVerify verify;
  final List<String> bek;
  final SebOptions options;
  final TatSettings tat;
  final BrowserChecks browser;
  final String? quitPassword;
  final bool strictNonce;
  final List<String> ipAllow;

  /// Like [quitPassword]: null keeps it, '' removes it, other text sets it.
  final String? proctorPassword;

  Map<String, dynamic> toJson() => {
    'mode': mode.name,
    'verify': verify.wire,
    'bek': bek,
    'options': options.toJson(),
    'take_a_test': tat.toJson(),
    'browser_checks': browser.toJson(),
    'strict_nonce': strictNonce,
    'ip_allow': ipAllow,
    if (quitPassword != null) 'quit_password': quitPassword!.isEmpty ? null : quitPassword,
    if (proctorPassword != null) 'proctor_password': proctorPassword!.isEmpty ? null : proctorPassword,
  };
}

/// `GET /activities/{aid}/seb/status`: does this very request satisfy the activity's SEB setting.
class SebStatus {
  const SebStatus({
    required this.mode,
    required this.required,
    required this.exempt,
    required this.satisfied,
    this.sebAvailable = true,
    this.tatAvailable = false,
    this.browser = const BrowserChecks(),
    this.reason,
    this.strictNonce = false,
    this.openBook = false,
  });
  factory SebStatus.fromJson(Map<String, dynamic> j) {
    final methods = Map<String, dynamic>.from(j['methods'] as Map? ?? const {});
    return SebStatus(
      mode: SebMode.of(j['mode'] as String?),
      required: j['required'] as bool? ?? false,
      exempt: j['exempt'] as bool? ?? false,
      satisfied: j['satisfied'] as bool? ?? true,
      sebAvailable: methods['seb'] as bool? ?? true,
      tatAvailable: methods['take_a_test'] as bool? ?? false,
      browser: BrowserChecks.fromJson(Map<String, dynamic>.from(j['browser_checks'] as Map? ?? const {})),
      reason: j['reason'] as String?,
      strictNonce: j['strict_nonce'] as bool? ?? false,
      openBook: j['open_book'] as bool? ?? false,
    );
  }
  final SebMode mode;
  final bool required;
  final bool exempt;
  final bool satisfied;

  /// The ways a student can satisfy the setting: Safe Exam Browser and / or Windows Take a Test.
  final bool sebAvailable;
  final bool tatAvailable;

  /// What the exam page watches for in an ordinary browser.
  final BrowserChecks browser;

  /// Why the request is not good enough, e.g. `seb.network` (outside the classroom network).
  final String? reason;

  /// Protected requests need a recent nonce; each answer carries the next one (`SebNonces`).
  final bool strictNonce;

  /// Open-book exam: inside SEB the App also lets the student open the course materials (seb_lock.dart).
  final bool openBook;
}

class SebLaunch {
  const SebLaunch({required this.launchUrl, required this.downloadUrl});
  factory SebLaunch.fromJson(Map<String, dynamic> j) =>
      SebLaunch(launchUrl: j['launch_url'] as String, downloadUrl: j['download_url'] as String);
  final String launchUrl;
  final String downloadUrl;
}

class SebEvent {
  const SebEvent({
    required this.id,
    required this.userId,
    required this.displayName,
    required this.reason,
    required this.enforced,
    required this.at,
  });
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

  /// The class-wide settings file (staff only: preview and testing).
  Future<Uint8List> configFile(String aid) => apiCall(() async {
    final res = await _api.dio.get<List<int>>('/activities/$aid/seb/config', options: Options(responseType: ResponseType.bytes));
    return Uint8List.fromList(res.data!);
  });

  /// The student's own settings file, behind a fresh launch link: only its Config Key gets them in
  /// (docs/05-seb-api.md §2.5). The link is a short-lived token, so no sign-in goes with the download.
  Future<Uint8List> personalConfigFile(String aid) => apiCall(() async {
    final link = await launch(aid);
    final res = await _api.dio.get<List<int>>(link.downloadUrl, options: Options(responseType: ResponseType.bytes));
    return Uint8List.fromList(res.data!);
  });

  Future<SebLaunch> launch(String aid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/activities/$aid/seb/launch');
    return SebLaunch.fromJson(res.data!);
  });

  /// The `ms-edu-secureassessment:` link that opens the exam in Windows Take a Test.
  Future<String> tatLaunch(String aid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/activities/$aid/take-a-test/launch');
    return res.data!['launch_url'] as String;
  });

  /// A short code (`ABCD-EFGH`) to type in the exam browser to sign in there (docs/05-seb-api.md §4.3), and how many
  /// seconds it lasts.
  Future<({String code, int expiresIn})> shortCode(String aid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/activities/$aid/seb/short-code');
    return (code: res.data!['code'] as String, expiresIn: (res.data!['expires_in'] as num).toInt());
  });

  /// Reports that something changed in the browser (`tab_switch`, `fullscreen_exit`, `clipboard`, `context_menu`).
  /// Best effort: a failed report never disturbs the student.
  Future<void> browserEvent(String aid, String kind) async {
    try {
      await _api.dio.post<void>('/activities/$aid/seb/browser-events', data: {'kind': kind});
    } on Object {
      // Not worth interrupting an exam for.
    }
  }

  /// For a `strict_nonce` exam the answer also carries the first nonce, which the interceptor keeps (`SebNonces`).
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
