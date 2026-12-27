// What the App starts with while `/config` is still on its way, and how a late answer is taken over.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/config/app_config.dart';

const answer = AppConfig(webAuthMode: 'cookie', supportEmail: 'first@example.edu');
const other = AppConfig(webAuthMode: 'cookie', supportEmail: 'second@example.edu');

void main() {
  group('configForStart', () {
    /// What it gave [after] the start, for an answer that takes [takes]; null while it still waits.
    (AppConfig, Future<AppConfig>?)? startedWith(FakeAsync async, {required bool ios, required Duration takes, required Duration after}) {
      (AppConfig, Future<AppConfig>?)? got;
      unawaited(configForStart(Future.delayed(takes, () => answer), ios: ios).then((r) => got = r));
      async.elapse(after);
      return got;
    }

    test('iOS: a fast answer is used, and nothing comes late', () {
      fakeAsync((async) {
        const soon = Duration(milliseconds: 300);
        expect(startedWith(async, ios: true, takes: soon, after: soon), (answer, null));
      });
    });

    test('iOS: a slow answer does not hold the first screen up; it comes late', () {
      fakeAsync((async) {
        const takes = Duration(seconds: 4);
        expect(startedWith(async, ios: true, takes: takes, after: iosFirstFrameConfigWait - const Duration(milliseconds: 1)), isNull);
        final (config, late) = startedWith(async, ios: true, takes: takes, after: iosFirstFrameConfigWait)!;
        expect(config, same(AppConfig.unreached));
        AppConfig? arrived;
        unawaited(late!.then((c) => arrived = c));
        async.elapse(takes);
        expect(arrived, same(answer));
      });
    });

    test('elsewhere a slow answer is waited for', () {
      fakeAsync((async) {
        const takes = Duration(seconds: 4);
        expect(startedWith(async, ios: false, takes: takes, after: takes - const Duration(milliseconds: 1)), isNull);
        expect(startedWith(async, ios: false, takes: takes, after: takes), (answer, null));
      });
    });
  });

  group('AppConfigSource with a late answer', () {
    late Completer<AppConfig> late;

    ProviderContainer started() {
      late = Completer();
      final c = ProviderContainer(
        overrides: [
          appConfigSourceProvider.overrideWith(() => AppConfigSource(AppConfig.unreached, late.future)),
          appConfigLoaderProvider.overrideWithValue(() async => other),
        ],
      );
      addTearDown(c.dispose);
      expect(c.read(appConfigProvider), same(AppConfig.unreached));
      return c;
    }

    test('the settings are taken over when they arrive', () async {
      final c = started();
      late.complete(answer);
      await pumpEventQueue();
      expect(c.read(appConfigProvider), same(answer));
    });

    test('no answer from the server changes nothing', () async {
      final c = started();
      var changes = 0;
      c.listen(appConfigProvider, (_, _) => changes++);
      // Not the same object as the one in use, so that taking it over would show.
      late.complete(const AppConfig(reached: false, webAuthMode: 'bearer'));
      await pumpEventQueue();
      expect(c.read(appConfigProvider), same(AppConfig.unreached));
      expect(changes, 0);
    });

    test('what Retry already got stays', () async {
      final c = started();
      expect(await c.read(appConfigSourceProvider.notifier).reload(), isTrue);
      late.complete(answer);
      await pumpEventQueue();
      expect(c.read(appConfigProvider), same(other));
    });

    test('an answer after the App has gone is dropped', () async {
      final c = started();
      c.dispose();
      late.complete(answer);
      await pumpEventQueue();
    });
  });
}
