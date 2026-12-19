import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/config/app_config.dart';
import 'core/l10n/locale.dart';
import 'core/network/api_client.dart';
import 'core/network/providers.dart';
import 'core/network/token_store.dart';
import 'core/network/token_stores.dart';
import 'core/realtime/live_controller.dart';
import 'core/theme/web_fonts.dart';
import 'demo/demo_backend.dart';

/// The help centre's "立刻體驗" build (`flutter build web -t lib/main_demo.dart`): the real App against
/// [DemoBackend], an in-memory course with made-up people. It never calls unicou.app, CycleUni's sign-in or any
/// database, sends no analytics, and forgets everything on reload. `?lang=en` picks English; the hash picks the
/// page, e.g. `#/courses/<id>/attendance`.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Saved settings live in memory too: the demo shares unicou.app's origin, so the real App's localStorage
  // (pending answers, device id, dismissed cards) must stay untouched, and a reload starts over.
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues({});
  LucideIcons.forceCompileTimeTreeShaking();
  final cjkFont = kIsWeb ? loadWebCjkFont() : null;
  final backend = DemoBackend();
  final english = Uri.base.queryParameters['lang'] == 'en';
  final store = MemoryTokenStore();
  // Signed in as the demo course's teacher: the backend answers /me with them; the token is never checked.
  await store.save(SessionTokens(accessToken: 'demo', refreshToken: 'demo', accessExpiresAt: DateTime.now().add(const Duration(days: 1))));
  final (_, config) = await backend.handle('GET', '/config', '', null);
  await cjkFont;
  runApp(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(AppConfig.fromJson({...config! as Map<String, dynamic>, 'web_auth_mode': 'bearer'})),
        webAuthModeProvider.overrideWithValue('bearer'),
        tokenStoreProvider.overrideWithValue(store),
        apiClientProvider.overrideWith(
          (ref) => ApiClient(
            baseUrl: 'https://demo.invalid/api/v1',
            store: store,
            adapter: DemoAdapter(backend),
            onSessionEnded: () => ref.read(sessionEndedProvider.notifier).signal(),
          ),
        ),
        liveConnectorProvider.overrideWithValue(backend.connect),
        initialLanguageProvider.overrideWithValue(english ? LanguagePref.en : LanguagePref.zhTw),
        languageStoreProvider.overrideWithValue(MemoryLanguageStore()),
      ],
      child: _DemoFrame(english: english, child: const UniCouApp()),
    ),
  );
}

/// A small tag in the corner so nobody mistakes the demo for their own account.
class _DemoFrame extends StatelessWidget {
  const _DemoFrame({required this.english, required this.child});
  final bool english;
  final Widget child;

  // A strip above the App rather than a badge over it, so it never covers a button.
  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ColoredBox(
          color: const Color(0xFF1F3A5F),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 4,
            ).add(EdgeInsets.only(top: MediaQueryData.fromView(View.of(context)).padding.top)),
            child: Text(
              english ? 'Demo: made-up data, resets on reload' : '示範模式：資料都是假的，重新整理就會重來',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 12, fontFamily: webCjkFontFamily, decoration: TextDecoration.none),
            ),
          ),
        ),
        // The App sizes itself from MediaQuery, so give it the space under the strip.
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final mq = MediaQueryData.fromView(View.of(context));
              return MediaQuery(
                data: mq.copyWith(size: box.biggest, padding: mq.padding.copyWith(top: 0), viewPadding: mq.viewPadding.copyWith(top: 0)),
                child: child,
              );
            },
          ),
        ),
      ],
    ),
  );
}
