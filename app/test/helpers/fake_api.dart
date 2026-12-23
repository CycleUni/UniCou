import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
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
import 'package:unicou_app/core/platform/device_id.dart';
import 'package:unicou_app/core/platform/file_saver.dart';
import 'package:unicou_app/core/platform/location.dart';
import 'package:unicou_app/core/realtime/live_controller.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/attendance/attendance_repository.dart' show GeoPoint;
import 'package:unicou_app/features/attendance/scan_camera.dart';
import 'package:unicou_app/features/auth/reauth_dialog.dart';
import 'package:unicou_app/shared/apple/apple_sign_in.dart';
import 'package:unicou_app/shared/auth/id_credential.dart';
import 'package:unicou_app/shared/google/google_sign_in_button.dart';
import 'package:unicou_app/shared/legal/legal_links.dart';
import 'package:unicou_app/shared/turnstile/turnstile.dart';

import 'fake_adapter.dart';
import 'fake_live.dart';

export 'package:dio/dio.dart' show RequestOptions;
export 'package:unicou_app/core/network/token_store.dart' show SessionTokens;

export 'fake_adapter.dart';
export 'fake_live.dart';

/// Route table for a fake backend: `'GET /me'` → handler. Unknown routes answer 404.
typedef Routes = Map<String, Future<FakeResponse> Function(RequestOptions o)>;

FakeResponse json(Object body, [int status = 200]) => FakeResponse(status, body);

Map<String, dynamic> bodyOf(RequestOptions o) => o.data is Map
    ? Map<String, dynamic>.from(o.data as Map)
    : (o.data is String ? jsonDecode(o.data as String) as Map<String, dynamic> : {});

Map<String, dynamic> meJson({String id = 'u1', String role = 'teacher', String name = '王老師'}) => {
  'id': id,
  'email': '$id@example.edu',
  'display_name': name,
  'role': role,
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
      onReauthRequired: () => onReauthRequired?.call() ?? Future.value(false),
      onTermsRequired: () => onTermsRequired?.call(),
      appHeader: 'ios/0.1.0+1',
      onAppUpdateRequired: (v) => onAppUpdateRequired?.call(v),
    );
  }

  final Routes routes;
  final TokenStore store;
  late final FakeAdapter adapter;
  late final ApiClient client;
  void Function()? onSessionEnded;
  Future<bool> Function()? onReauthRequired;
  void Function()? onTermsRequired;
  void Function(String? minVersion)? onAppUpdateRequired;

  /// Documents opened through the legal links (url, title).
  final opened = <(String, String)>[];

  List<RequestOptions> get requests => adapter.requests;
  List<RequestOptions> calls(String method, String path) => [
    for (final r in requests)
      if (r.method == method && r.path == path) r,
  ];

  /// [turnstile] replaces the challenge that answers at once (e.g. one the test answers by hand).
  List<Override> overrides({AppConfig config = testConfig, TurnstileBuilder? turnstile}) => [
    tokenStoreProvider.overrideWithValue(store),
    apiClientProvider.overrideWith((ref) {
      onSessionEnded = () => ref.read(sessionEndedProvider.notifier).signal();
      onReauthRequired = () => ref.read(reauthPromptProvider)();
      onTermsRequired = () => ref.read(termsRequiredProvider.notifier).signal();
      onAppUpdateRequired = (v) => ref.read(appUpdateRequiredProvider.notifier).signal(v);
      return client;
    }),
    appConfigSourceProvider.overrideWith(() => AppConfigSource(config)),
    turnstileBuilderProvider.overrideWithValue(turnstile ?? (siteKey, onToken) => FakeTurnstile(onToken: onToken)),
    googleButtonBuilderProvider.overrideWithValue(
      (clientId, {required onCredential, required onError}) => TextButton(
        key: const ValueKey('fake-google'),
        onPressed: () => onCredential(const IdCredential('google-id-token', nonce: 'google-raw-nonce')),
        child: const Text('google-sign-in'),
      ),
    ),
    googleCredentialProvider.overrideWithValue((clientId) async => const IdCredential('google-id-token', nonce: 'google-raw-nonce')),
    appleCredentialProvider.overrideWithValue((config, lang) async => appleCredential),
    // Tests run with an en_US device locale; pin the UI to zh_TW unless a test switches it.
    initialLanguageProvider.overrideWithValue(language),
    languageStoreProvider.overrideWithValue(languageStore),
    liveConnectorProvider.overrideWithValue(live.call),
    connectivityChangesProvider.overrideWith((ref) => connectivity.stream),
    locationServiceProvider.overrideWithValue(location),
    fileSaverProvider.overrideWithValue((name, bytes, mime) async => saved.add((name: name, bytes: bytes, mime: mime))),
    deviceIdProvider.overrideWithValue('device-1'),
    attendanceCameraProvider.overrideWithValue(attendanceCamera),
    openLegalDocumentProvider.overrideWithValue((context, url, title) => opened.add((url, title))),
  ];

  /// What Sign in with Apple answers (null = the user closed Apple's sheet).
  IdCredential? appleCredential = const IdCredential('apple-id-token', nonce: 'apple-raw-nonce', name: '王小明');

  /// Live sockets the app opened (open one and push frames from the test).
  final live = FakeConnector();
  // ignore: close_sinks — lives as long as the test.
  final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
  final location = FakeLocation();

  /// None: tests run as Android, where check-in would open the camera. Those about it set a fake one.
  AttendanceCamera attendanceCamera = AttendanceCamera.none;
  final saved = <({String name, Uint8List bytes, String mime})>[];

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
  TurnstileBuilder? turnstile,
  bool settle = true,
}) async {
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    ProviderScope(
      retry: appRetry,
      overrides: [
        ...api.overrides(config: config, turnstile: turnstile),
        ...extra,
      ],
      child: const UniCouApp(),
    ),
  );
  final c = ProviderScope.containerOf(tester.element(find.byType(UniCouApp)));
  if (location != null) c.read(routerProvider).go(location);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // Pages waiting on the live socket show a spinner; let routing and the bootstrap finish.
    await pumpFrames(tester);
  }
  return c;
}

/// A few frames without settling: course pages land on the live tab, whose spinner waits for a socket.
Future<void> pumpFrames(WidgetTester tester, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// The page in front when it was opened over another one (`push`), which [currentPath] does not show.
String topPath(ProviderContainer c) => c.read(routerProvider).routerDelegate.currentConfiguration.last.matchedLocation;

String currentPath(ProviderContainer c) => c.read(routerProvider).routerDelegate.currentConfiguration.uri.toString();

/// A backend where the user is already signed in (bearer store pre-filled, `/me` answers [me]).
Future<FakeApi> signedInApi(Routes routes, {Map<String, dynamic>? me}) async {
  final api = FakeApi({'GET /me': (o) async => json(me ?? meJson()), ...routes});
  await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
  return api;
}

/// Location that answers [point] or throws [problem].
class FakeLocation implements LocationService {
  GeoPoint point = const GeoPoint(lat: 25.0173, lng: 121.5398, accuracyM: 12);
  LocationProblem? problem;
  int calls = 0;
  bool settingsOpened = false;

  @override
  Future<GeoPoint> current() async {
    calls++;
    final p = problem;
    if (p != null) throw LocationException(p);
    return point;
  }

  @override
  Future<bool> openSettings() async => settingsOpened = true;
}

/// Opens the most recent socket and sends a snapshot, like the DO answering `hello`.
Future<void> connectLive(
  WidgetTester tester,
  FakeApi api, {
  List<Object> attendance = const [],
  List<Object> activities = const [],
  int seq = 1,
  bool settle = true,
}) async {
  await tester.pump();
  api.live.last.open();
  await tester.pump();
  api.live.last.push(
    'snapshot',
    seq: seq,
    ts: DateTime.now().millisecondsSinceEpoch,
    data: {'server_now': 0, 'attendance': attendance, 'activities': activities},
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await pumpFrames(tester);
  }
}

/// Live ticket route every course page with a socket needs.
Routes liveTicketRoutes() => {
  'POST /courses/c1/live/ticket': (o) async => json({
    'ticket': 't',
    'expires_in': 60,
    'protocols': ['unicou.v1', 'ticket.t'],
  }),
  'GET /courses/c1/live': (o) async => json({'server_now': 0, 'attendance': <Object>[], 'activities': <Object>[]}),
};
