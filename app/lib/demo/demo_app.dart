import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/auth/session.dart';
import '../core/config/app_config.dart';
import '../core/errors/error_code_mapper.dart';
import '../core/l10n/locale.dart';
import '../core/network/api_client.dart';
import '../core/network/providers.dart';
import '../core/network/token_store.dart';
import '../core/network/token_stores.dart';
import '../core/push/push_service.dart';
import '../core/realtime/live_controller.dart';
import '../core/routing/router.dart';
import '../core/routing/routes.dart';
import '../features/timetable/calendar_feed.dart';
import '../l10n/gen/app_localizations.dart';
import 'demo_backend.dart';
import 'demo_frame.dart';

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
    overrides: [
      appConfigProvider.overrideWithValue(AppConfig.fromJson({...config! as Map<String, dynamic>, 'web_auth_mode': 'bearer'})),
      webAuthModeProvider.overrideWithValue('bearer'),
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
    child: showDemoBanner(query) ? const DemoFrame(child: UniCouApp()) : const UniCouApp(),
  );
}

/// There is nobody to sign out, and the sign-in page needs other sites (Turnstile, Google, Apple): signing out says so
/// and goes home. The other ways out ask the server first, which refuses (DemoWorld.refused).
class DemoSession extends SessionService {
  DemoSession(this._ref) : super(_ref);
  final Ref _ref;

  @override
  Future<void> logout() async {
    _ref.read(routerProvider).go(Routes.home);
    final messenger = _ref.read(rootMessengerKeyProvider).currentState;
    if (messenger == null) return;
    final l10n = AppLocalizations.of(messenger.context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(ErrorCodeMapper.message(l10n, 'client.errDemoReadOnly'))));
  }
}
