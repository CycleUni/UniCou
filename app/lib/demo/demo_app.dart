import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/auth/session.dart';
import '../core/config/app_config.dart';
import '../core/l10n/locale.dart';
import '../core/network/api_client.dart';
import '../core/network/providers.dart';
import '../core/network/token_store.dart';
import '../core/network/token_stores.dart';
import '../core/platform/projector_window.dart';
import '../core/realtime/live_controller.dart';
import '../features/attendance/scan_camera.dart';
import '../features/timetable/calendar_feed.dart';
import 'demo_backend.dart';
import 'demo_frame.dart';
import 'reload_native.dart' if (dart.library.js_interop) 'reload_web.dart';

/// The demo as the page's query asks for it: `?lang=en` English, `?as=student` the student's side.
DemoBackend demoBackendFor(Map<String, String> query) => DemoBackend(english: query['lang'] == 'en', student: query['as'] == 'student');

/// The real App on [backend]: nothing in it has a network client (test/demo/demo_app_test.dart opens every page of it
/// with real clients forbidden).
Future<Widget> demoApp(
  DemoBackend backend, {
  Map<String, String> query = const {},
  Future<List<int>?> Function(String path)? staticFile,
  List<Override> extra = const [],
}) async {
  final store = MemoryTokenStore();
  // Signed in from the start: the backend answers /me; the token is never checked.
  await store.save(SessionTokens(accessToken: 'demo', refreshToken: 'demo', accessExpiresAt: DateTime.now().add(const Duration(days: 1))));
  final (_, config) = await backend.handle('GET', '/config', '', null);
  return ProviderScope(
    retry: appRetry,
    overrides: [
      appConfigProvider.overrideWithValue(AppConfig.fromJson(config! as Map<String, dynamic>)),
      // The session is in this page's memory only: a new window would open on the sign-in page.
      projectorWindowAvailableProvider.overrideWithValue(false),
      // There is no code to scan here, so no visitor is asked for their camera.
      attendanceCameraProvider.overrideWithValue(AttendanceCamera.none),
      tokenStoreProvider.overrideWithValue(store),
      apiClientProvider.overrideWith(
        (ref) => ApiClient(
          baseUrl: 'https://demo.invalid/api/v1',
          store: store,
          adapter: DemoAdapter(backend, staticFile: staticFile),
          onSessionEnded: () => ref.read(sessionEndedProvider.notifier).signal(),
        ),
      ),
      liveConnectorProvider.overrideWithValue(backend.connect),
      sessionProvider.overrideWith(DemoSession.new),
      openCalendarSubscriptionProvider.overrideWithValue((_) async => false),
      initialLanguageProvider.overrideWithValue(backend.english ? LanguagePref.en : LanguagePref.zhTw),
      languageStoreProvider.overrideWithValue(MemoryLanguageStore()),
      ...extra,
    ],
    child: DemoFrame(banner: showDemoBanner(query), child: const UniCouApp()),
  );
}

/// Loads the page again; replaced in tests.
final reloadDemoProvider = Provider<void Function()>((_) => reloadDemo);

/// There is nobody to sign out, and the sign-in page needs other sites (CycleUni, Google, Apple): signing out loads
/// the demo again, which is all it takes to drop what was changed (everything lives in memory, main_demo.dart).
class DemoSession extends SessionService {
  DemoSession(this._ref) : super(_ref);
  final Ref _ref;

  @override
  bool get startsOver => true;

  @override
  Future<void> logout() async => _ref.read(reloadDemoProvider)();

  @override
  Future<void> logoutAll() => logout();
}
