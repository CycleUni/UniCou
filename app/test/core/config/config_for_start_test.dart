// The config the last start got: stored, read back, used at once, and replaced by the server's answer.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/storage/local_store.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

const saved = AppConfig(saved: true, supportEmail: 'saved@example.edu');
const answer = AppConfig(supportEmail: 'first@example.edu');
const key = StoreKey.global('app_config');

/// `/config` answers [body], or fails the connection when it is null.
class _Server implements HttpClientAdapter {
  _Server(this.body);
  final String? body;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final body = this.body;
    if (body == null) throw DioException.connectionError(requestOptions: options, reason: 'offline');
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _StuckStore extends LocalStore {
  const _StuckStore();

  @override
  Future<String?> getString(StoreKey key) => Completer<String?>().future;
}

Future<AppConfig> load(String? body) => loadAppConfig('https://api.test', adapter: _Server(body));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the stored config', () {
    test('a reached answer is stored as the server sent it, and read back as a saved one', () async {
      const json = {'support_email': 'help@example.edu', 'password_sign_in': true, 'min_app_version': '0.0.1'};
      expect((await load(jsonEncode(json))).saved, isFalse);
      await pumpEventQueue();
      expect(jsonDecode((await const LocalStore().getString(key))!), json);

      final read = (await savedConfig())!;
      expect(read.saved, isTrue);
      expect(read.reached, isTrue);
      expect(read.supportEmail, 'help@example.edu');
      expect(read.passwordSignIn, isTrue);
      expect(read.minAppVersion, '0.0.1');
    });

    for (final (name, body) in [('no answer', null), ('not an object', '[1]'), ('one that does not parse', '{"min_app_version": 3}')]) {
      test('$name leaves the stored config alone', () async {
        await const LocalStore().setString(key, '{"support_email":"kept@example.edu"}');
        expect((await load(body)).reached, isFalse);
        await pumpEventQueue();
        expect((await savedConfig())!.supportEmail, 'kept@example.edu');
      });
    }

    test('nothing stored: none', () async => expect(await savedConfig(), isNull));

    for (final (name, stored) in [('broken JSON', '{"support'), ('not an object', '["a"]'), ('a wrong type inside', '{"terms": [1]}')]) {
      test('malformed saved config ($name): waits as today', () async {
        await const LocalStore().setString(key, stored);
        final read = await savedConfig();
        expect(read, isNull);
        final pending = Completer<AppConfig>();
        var started = false;
        final start = configForStart(pending.future, ios: false, saved: read);
        unawaited(start.then((_) => started = true));
        await pumpEventQueue();
        expect(started, isFalse);
        pending.complete(answer);
        expect(await start, (answer, null));
      });
    }

    test('storage that does not answer is given up after a second', () {
      fakeAsync((async) {
        var done = false;
        AppConfig? read;
        unawaited(
          savedConfig(store: const _StuckStore()).then((c) {
            done = true;
            read = c;
          }),
        );
        async.elapse(const Duration(milliseconds: 999));
        expect(done, isFalse);
        async.elapse(const Duration(milliseconds: 1));
        expect(done, isTrue);
        expect(read, isNull);
      });
    });
  });

  for (final ios in [true, false]) {
    test('with a saved config the start does not wait, and pending comes as the late answer (iOS: $ios)', () {
      fakeAsync((async) {
        final pending = Completer<AppConfig>().future;
        (AppConfig, Future<AppConfig>?)? got;
        unawaited(configForStart(pending, ios: ios, saved: saved).then((r) => got = r));
        async.flushMicrotasks();
        expect(got?.$1, same(saved));
        expect(got?.$2, same(pending));
      });
    });
  }

  group('AppConfigSource started with a saved config', () {
    late Completer<AppConfig> late;

    ProviderContainer started({AppConfig reloaded = answer}) {
      late = Completer();
      final c = ProviderContainer(
        overrides: [
          appConfigSourceProvider.overrideWith(() => AppConfigSource(saved, late.future)),
          appConfigLoaderProvider.overrideWithValue(() async => reloaded),
        ],
      );
      addTearDown(c.dispose);
      expect(c.read(appConfigProvider), same(saved));
      return c;
    }

    test('the late answer replaces a saved config', () async {
      final c = started();
      late.complete(answer);
      await pumpEventQueue();
      expect(c.read(appConfigProvider), same(answer));
    });

    test('a saved config with an unreachable server keeps the saved values', () async {
      final c = started(reloaded: AppConfig.unreached);
      late.complete(AppConfig.unreached);
      await pumpEventQueue();
      expect(c.read(appConfigProvider), same(saved));
      expect(await c.read(appConfigSourceProvider.notifier).reload(), isFalse);
      expect(c.read(appConfigProvider), same(saved));
    });

    test('reload replaces it too, and the older late answer then changes nothing', () async {
      final c = started();
      expect(await c.read(appConfigSourceProvider.notifier).reload(), isTrue);
      late.complete(const AppConfig(supportEmail: 'late@example.edu'));
      await pumpEventQueue();
      expect(c.read(appConfigProvider), same(answer));
    });
  });

  testWidgets('a late min_app_version above this build shows the required-update page', (tester) async {
    final late = Completer<AppConfig>();
    await bootApp(tester, await signedInApi(courseRoutes()), config: saved, lateConfig: late.future);
    expect(find.byKey(const ValueKey('update-required')), findsNothing);
    late.complete(const AppConfig(minAppVersion: '99.0.0'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('update-required')), findsOneWidget);
  });
}
