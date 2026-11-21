import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/network/api_client.dart';
import 'package:unicou_app/core/network/providers.dart';
import 'package:unicou_app/core/network/token_store.dart';
import 'package:unicou_app/core/network/token_stores.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/shared/turnstile/turnstile.dart';

import 'fake_adapter.dart';

export 'package:dio/dio.dart' show RequestOptions;
export 'package:unicou_app/core/network/token_store.dart' show SessionTokens;

export 'fake_adapter.dart';

/// Route table for a fake backend: `'GET /me'` → handler. Unknown routes answer 404.
typedef Routes = Map<String, Future<FakeResponse> Function(RequestOptions o)>;

FakeResponse json(Object body, [int status = 200]) => FakeResponse(status, body);

Map<String, dynamic> bodyOf(RequestOptions o) => o.data is Map
    ? Map<String, dynamic>.from(o.data as Map)
    : (o.data is String ? jsonDecode(o.data as String) as Map<String, dynamic> : {});

Map<String, dynamic> meJson({String id = 'u1', String role = 'teacher', String name = '王老師', String teacherStatus = 'approved'}) => {
  'id': id,
  'email': '$id@example.edu',
  'display_name': name,
  'role': role,
  'teacher_status': teacherStatus,
  'locale': 'zh-TW',
  'default_student_no': null,
  'email_verified': true,
};

const testConfig = AppConfig(turnstileSiteKey: 'test-key', webAuthMode: 'cookie');

/// A fake backend wired into the providers the app reads.
class FakeApi {
  FakeApi(this.routes, {TokenStore? store}) : store = store ?? MemoryTokenStore() {
    adapter = FakeAdapter((o) async {
      final key = '${o.method} ${o.path}';
      final h = routes[key];
      if (h == null) return FakeResponse.error(404, 'common.errNotFound');
      return h(o);
    });
    client = ApiClient(
      baseUrl: 'http://api.test/api/v1',
      store: this.store,
      adapter: adapter,
      onSessionEnded: () => onSessionEnded?.call(),
    );
  }

  final Routes routes;
  final TokenStore store;
  late final FakeAdapter adapter;
  late final ApiClient client;
  void Function()? onSessionEnded;

  List<RequestOptions> get requests => adapter.requests;
  List<RequestOptions> calls(String method, String path) => [
    for (final r in requests)
      if (r.method == method && r.path == path) r,
  ];

  List<Override> overrides({AppConfig config = testConfig}) => [
    tokenStoreProvider.overrideWithValue(store),
    apiClientProvider.overrideWith((ref) {
      onSessionEnded = () => ref.read(sessionEndedProvider.notifier).signal();
      return client;
    }),
    appConfigProvider.overrideWithValue(config),
    turnstileBuilderProvider.overrideWithValue((siteKey, onToken) => FakeTurnstile(onToken: onToken)),
    // Tests run with an en_US device locale; pin the UI to zh_TW unless a test switches it.
    initialLanguageProvider.overrideWithValue(language),
    languageStoreProvider.overrideWithValue(languageStore),
  ];

  LanguagePref language = LanguagePref.zhTw;
  final languageStore = MemoryLanguageStore();
}

/// Answers the challenge right away with `turnstile-ok`.
class FakeTurnstile extends StatefulWidget {
  const FakeTurnstile({super.key, required this.onToken});
  final ValueChanged<String?> onToken;

  @override
  State<FakeTurnstile> createState() => _FakeTurnstileState();
}

class _FakeTurnstileState extends State<FakeTurnstile> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onToken('turnstile-ok'));
  }

  @override
  Widget build(BuildContext context) => const SizedBox(key: ValueKey('fake-turnstile'), width: 300, height: 65);
}

/// Boots the whole app (router, guards, splash bootstrap) against [api], optionally at [location].
Future<ProviderContainer> bootApp(
  WidgetTester tester,
  FakeApi api, {
  String? location,
  Size size = const Size(390, 844),
  List<Override> extra = const [],
  AppConfig config = testConfig,
}) async {
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...api.overrides(config: config),
        ...extra,
      ],
      child: const UniCouApp(),
    ),
  );
  final c = ProviderScope.containerOf(tester.element(find.byType(UniCouApp)));
  if (location != null) c.read(routerProvider).go(location);
  await tester.pumpAndSettle();
  return c;
}

String currentPath(ProviderContainer c) => c.read(routerProvider).routerDelegate.currentConfiguration.uri.toString();

/// A backend where the user is already signed in (bearer store pre-filled, `/me` answers [me]).
Future<FakeApi> signedInApi(Routes routes, {Map<String, dynamic>? me}) async {
  final api = FakeApi({'GET /me': (o) async => json(me ?? meJson()), ...routes});
  await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
  return api;
}
