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
import '../core/network/take_a_test.dart';
import '../core/network/token_store.dart';
import '../core/network/token_stores.dart';
import '../core/platform/projector_window.dart';
import '../core/realtime/live_controller.dart';
import '../core/storage/local_store.dart';
import '../core/storage/page_cache.dart';
import '../core/time/clock.dart';
import '../features/attendance/scan_camera.dart';
import '../features/exam/try_exam.dart';
import '../features/seb/seb_lock.dart';
import '../features/timetable/calendar_feed.dart';
import 'demo_backend.dart';
import 'demo_exams.dart';
import 'demo_frame.dart';
import 'demo_page_native.dart' if (dart.library.js_interop) 'demo_page_web.dart';
import 'demo_welcome.dart';
import 'reload_native.dart' if (dart.library.js_interop) 'reload_web.dart';

/// The demo as the page's query asks for it: `?lang=en` English, `?as=student` the student's side. `?exam=` (with `-en`
/// for English) and SEB's quit address are the student's side too. [page] is the demo's own address.
DemoBackend demoBackendFor(
  Map<String, String> query, {
  Uri? page,
  bool inSeb = false,
  bool inTakeATest = false,
  Future<bool?> Function()? takeATestSecure,
}) {
  final exam = demoExamOf(query);
  final quit = query['quit'];
  return DemoBackend(
    english: query['lang'] == 'en' || (exam?.english ?? false) || quit == 'seb-en',
    student: query['as'] == 'student' || exam != null || quit == 'seb' || quit == 'seb-en',
    page: page,
    inSeb: inSeb,
    inTakeATest: inTakeATest,
    takeATestSecure: takeATestSecure,
  );
}

/// The real App on [backend]: nothing in it has a network client (test/demo/demo_app_test.dart opens every page of it
/// with real clients forbidden). [opened] is the route it starts on, which Safe Exam Browser's lock is made from.
/// [welcome] shows the welcome page in place of the App (demo_welcome.dart).
Future<Widget> demoApp(
  DemoBackend backend, {
  Map<String, String> query = const {},
  String opened = '',
  bool welcome = false,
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
      // Starts over on every load, and has nobody whose pages to keep.
      pageCacheProvider.overrideWith((ref) => PageCache(ref.watch(localStoreProvider), ref.watch(clockProvider), enabled: false)),
      liveConnectorProvider.overrideWithValue(backend.connect),
      sessionProvider.overrideWith(DemoSession.new),
      openCalendarSubscriptionProvider.overrideWithValue((_) async => false),
      initialLanguageProvider.overrideWithValue(backend.english ? LanguagePref.en : LanguagePref.zhTw),
      languageStoreProvider.overrideWithValue(MemoryLanguageStore()),
      tryExamProvider.overrideWith(
        (ref) => (id) {
          final exam = DemoExam.byId(id);
          if (backend.student || exam == null) return null;
          final strip = showDemoBanner(query) ? '' : '&banner=0';
          return () => ref.read(openDemoTabProvider)('?exam=${exam.param(english: backend.english)}$strip');
        },
      ),
      // The quit address in the SEB settings file (tool/gen_demo_seb.dart).
      sebLeaveProvider.overrideWith(
        (ref) =>
            () => ref.read(openDemoProvider)(demoSebQuit(english: backend.english)),
      ),
      // The page and the demo's answers agree on where they are.
      inTakeATestProvider.overrideWithValue(backend.world.inTakeATest),
      if (backend.takeATestSecure case final ask?) takeATestSecureProvider.overrideWithValue(ask),
      if (backend.world.inSeb)
        sebLockAtStartProvider.overrideWithValue(sebLockAtStart(inSeb: true, opened: Uri.parse(opened), stored: storedSebLock())),
      ...extra,
    ],
    child: DemoFrame(
      banner: showDemoBanner(query),
      child: welcome
          ? DemoWelcome(
              start: (ref, role) =>
                  ref.read(openDemoProvider)(demoRoleQuery(role, english: backend.english, banner: showDemoBanner(query))),
            )
          : const UniCouApp(),
    ),
  );
}

/// Loads the page again; replaced in tests.
final reloadDemoProvider = Provider<void Function()>((_) => reloadDemo);

/// Loads the demo with another query; replaced in tests.
final openDemoProvider = Provider<void Function(String query)>((_) => openDemo);

/// Opens the demo with another query in a new tab; replaced in tests.
final openDemoTabProvider = Provider<void Function(String query)>((_) => openDemoTab);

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
