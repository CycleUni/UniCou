import 'dart:async';

import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/platform/capabilities.dart';
import 'package:unicou_app/shared/auth/passkey_offer.dart';

import '../../helpers/fake_api.dart';

const shared = AppConfig(
  turnstileSiteKey: 'test-key',
  webAuthMode: 'cookie',
  accountCenterUrl: 'https://cycleuni.com/account/',
  googleClientId: 'cid.apps.googleusercontent.com',
);

/// The system's side: remembers what it was asked and answers when the test says so.
class FakeSystem implements PasskeySystem {
  final asked = <Map<String, dynamic>>[];
  Completer<Map<String, dynamic>?>? _open;
  bool get offering => _open != null;

  void answer(Map<String, dynamic>? response) {
    final open = _open;
    _open = null;
    open?.complete(response);
  }

  @override
  Future<Map<String, dynamic>?> get(Map<String, dynamic> options) {
    asked.add(options);
    return (_open = Completer()).future;
  }

  @override
  Future<void> cancel() async => answer(null);
}

void main() {
  late FakeSystem system;
  var challenges = 0;
  setUp(() {
    system = FakeSystem();
    challenges = 0;
  });

  Routes routes({Future<FakeResponse> Function(RequestOptions o)? signIn}) => {
    'POST /auth/passkey/options': (o) async => json({
      'challenge_id': 'c${++challenges}',
      'options': {'challenge': 'AAAA', 'rpId': 'cycleuni.com'},
    }),
    'POST /auth/passkey': signIn ?? (o) async => json({'access_token': 'at', 'refresh_token': 'rt', 'user': meJson()}),
    'GET /courses': (o) async => json({'results': <Object>[]}),
  };
  List<Override> on(TargetPlatform platform, {bool web = false}) => [
    passkeySystemProvider.overrideWithValue(system),
    platformCapabilitiesProvider.overrideWithValue(PlatformCapabilities(isWeb: web, platform: platform)),
  ];
  final email = find.byKey(const ValueKey('login-email'));

  testWidgets('a passkey the system offers signs in; there is no button for it', (tester) async {
    final api = FakeApi(routes());
    final c = await bootApp(tester, api, location: '/me', config: shared, extra: on(TargetPlatform.iOS));
    expect(system.asked.single, {'challenge': 'AAAA', 'rpId': 'cycleuni.com'});
    expect(find.textContaining('通行密鑰'), findsNothing);
    system.answer({'id': 'cred'});
    await tester.pumpAndSettle();
    final sent = bodyOf(api.calls('POST', '/auth/passkey').single);
    expect(sent, containsPair('challenge_id', 'c1'));
    expect(sent, containsPair('response', {'id': 'cred'}));
    expect(currentPath(c), '/me');
    expect(system.offering, isFalse);
  });

  testWidgets('opening the form puts the cursor in the e-mail field, a user name field for iOS', (tester) async {
    await bootApp(tester, FakeApi(routes()), location: '/login', config: shared, extra: on(TargetPlatform.iOS));
    expect(email, findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('sso-open')));
    await tester.tap(find.byKey(const ValueKey('sso-open')));
    await tester.pumpAndSettle();
    final field = tester.widget<EditableText>(find.descendant(of: email, matching: find.byType(EditableText)));
    expect(field.focusNode.hasFocus, isTrue);
    expect(field.autofillHints!.first, AutofillHints.username);
    expect(challenges, 1); // still the offer the page opened with
  });

  testWidgets('a refused passkey is shown, and offered again with a new challenge from the field', (tester) async {
    final api = FakeApi(routes(signIn: (o) async => FakeResponse.error(401, 'auth.errPasskeyInvalid')));
    await bootApp(tester, api, location: '/login', config: shared, extra: on(TargetPlatform.iOS));
    system.answer({'id': 'cred'});
    await tester.pumpAndSettle();
    expect(find.text('通行密鑰驗證失敗，請再試一次。'), findsOneWidget);
    expect(system.offering, isFalse);
    await tester.ensureVisible(find.byKey(const ValueKey('sso-open')));
    await tester.tap(find.byKey(const ValueKey('sso-open')));
    await tester.pumpAndSettle();
    expect(system.offering, isTrue);
    expect(challenges, 2);
  });

  testWidgets('another sign-in withdraws the offer', (tester) async {
    final google = Completer<FakeResponse>();
    final api = FakeApi({...routes(), 'POST /auth/google': (o) => google.future});
    await bootApp(tester, api, location: '/login', config: shared, extra: on(TargetPlatform.iOS));
    expect(system.offering, isTrue);
    await tester.tap(find.byKey(const ValueKey('google-button')));
    await tester.pump();
    expect(system.offering, isFalse);
    google.complete(FakeResponse.error(401, 'auth.errInvalidCredentials'));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/auth/passkey'), isEmpty);
  });

  testWidgets('Android asks once: closing the sheet is an answer', (tester) async {
    await bootApp(tester, FakeApi(routes()), location: '/login', config: shared, extra: on(TargetPlatform.android));
    expect(system.offering, isTrue);
    system.answer(null);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('sso-open')));
    await tester.tap(find.byKey(const ValueKey('sso-open')));
    await tester.pumpAndSettle();
    expect(system.asked, hasLength(1));
    expect(find.byKey(const ValueKey('error-banner')), findsNothing);
  });

  testWidgets('no passkeys on the web, with local accounts, or from an API that has none: nothing is said', (tester) async {
    await bootApp(tester, FakeApi(routes()), location: '/login', extra: on(TargetPlatform.iOS));
    expect(challenges, 0);
    await tester.pumpWidget(const SizedBox());
    await bootApp(tester, FakeApi(routes()), location: '/login', config: shared, extra: on(TargetPlatform.iOS, web: true));
    expect(challenges, 0);
    await tester.pumpWidget(const SizedBox());
    await bootApp(tester, FakeApi({}), location: '/login', config: shared, extra: on(TargetPlatform.iOS));
    expect(system.asked, isEmpty);
    expect(find.byKey(const ValueKey('error-banner')), findsNothing);
  });

  group('PasskeyOffer', () {
    PasskeyOffer offer(TargetPlatform platform, List<String> picked) => PasskeyOffer(
      system: system,
      platform: PlatformCapabilities(isWeb: false, platform: platform),
      challenge: () async => (id: 'c${++challenges}', options: const <String, dynamic>{}),
      picked: (id, _) => picked.add(id),
    );

    testWidgets('iOS renews the challenge before it runs out', (tester) async {
      final picked = <String>[];
      final o = offer(TargetPlatform.iOS, picked)..start();
      await tester.pump();
      await tester.pump(PasskeyOffer.renewAfter);
      await tester.pump();
      expect(challenges, 2);
      system.answer({'id': 'cred'});
      await tester.pump();
      expect(picked, ['c2']);
      o.stop();
    });

    testWidgets('stopped while the challenge is on its way: the system is never asked', (tester) async {
      final o = offer(TargetPlatform.iOS, [])..start();
      o.stop();
      await tester.pump();
      expect(system.asked, isEmpty);
      o.start();
      await tester.pump();
      expect(system.offering, isTrue);
      o.stop();
      await tester.pump();
      expect(system.offering, isFalse);
    });
  });
}
