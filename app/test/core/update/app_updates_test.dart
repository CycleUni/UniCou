import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/config/app_version.dart';
import 'package:unicou_app/core/platform/capabilities.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/storage/local_store.dart';
import 'package:unicou_app/core/update/app_updates.dart';
import 'package:unicou_app/core/update/last_route.dart';
import 'package:unicou_app/core/update/play_updates.dart';
import 'package:unicou_app/features/home/home_page.dart';
import 'package:unicou_app/shared/widgets/app_update_dialog.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

class FakePlay implements PlayUpdates {
  FakePlay(this.info);
  PlayUpdateInfo? info;
  final calls = <String>[];

  @override
  void Function()? onDownloaded;

  @override
  Future<PlayUpdateInfo?> check() async {
    calls.add('check');
    return info;
  }

  @override
  Future<bool> startFlexible() async {
    calls.add('flexible');
    return true;
  }

  @override
  Future<bool> startImmediate() async {
    calls.add('immediate');
    return true;
  }

  @override
  Future<bool> complete() async {
    calls.add('complete');
    return true;
  }
}

Finder byKey(String k) => find.byKey(ValueKey(k));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const newer = PlayUpdateInfo(available: true, flexible: true, immediate: true, versionCode: 7);
  // Above any version we ship: these tests run as the app's own version.
  const old = AppConfig(minAppVersion: '99.0.0');

  test('isBelowMinVersion', () {
    expect(isBelowMinVersion('ios/0.1.0+1', '0.2.0'), isTrue);
    expect(isBelowMinVersion('ios/0.1.9+1', '0.1.10'), isTrue);
    expect(isBelowMinVersion('ios/0.2.0+1', '0.2.0'), isFalse);
    expect(isBelowMinVersion('ios/1.0.0', '0.9.9'), isFalse);
    expect(isBelowMinVersion('ios/0.1.0+1', '0.0.0'), isFalse);
    expect(isBelowMinVersion('ios/0.1.0+1', null), isFalse);
    expect(isBelowMinVersion('ios/0.1.0+1', 'soon'), isFalse);
  });

  testWidgets('Play is asked once per start; the ready bar shows only on top-level pages and restarts', (tester) async {
    final play = FakePlay(newer);
    final api = await signedInApi(courseRoutes());
    final c = await bootApp(tester, api, extra: [playUpdatesProvider.overrideWithValue(play)]);
    expect(play.calls, ['check', 'flexible']);
    c.read(routerProvider).go('/timetable');
    await tester.pumpAndSettle();
    expect(play.calls, ['check', 'flexible'], reason: 'one check per start');
    expect(byKey('update-ready'), findsNothing);

    play.onDownloaded!();
    await tester.pumpAndSettle();
    expect(byKey('update-ready').hitTestable(), findsOneWidget);
    c.read(routerProvider).go('/courses/c1/live');
    await pumpFrames(tester);
    expect(byKey('update-ready').hitTestable(), findsNothing, reason: 'never over a class');
    c.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    await tester.tap(byKey('update-restart'));
    await tester.pumpAndSettle();
    expect(play.calls.last, 'complete');
  });

  // Above no version we ship, so nothing is required by either.
  for (final (name, min) in [('the same', null), ('another', '0.0.0')]) {
    testWidgets('a fresh config with $name min_app_version keeps the ready bar and the page to come back to', (tester) async {
      final play = FakePlay(newer);
      final late = Completer<AppConfig>();
      final c = await bootApp(
        tester,
        await signedInApi(courseRoutes()),
        config: const AppConfig(saved: true),
        lateConfig: late.future,
        extra: [playUpdatesProvider.overrideWithValue(play)],
      );
      c.read(routerProvider).go('/timetable');
      await tester.pumpAndSettle();
      play.onDownloaded!();
      await tester.pumpAndSettle();
      expect(byKey('update-ready'), findsOneWidget);

      late.complete(AppConfig(minAppVersion: min));
      await tester.pumpAndSettle();
      expect(byKey('update-ready'), findsOneWidget);
      await c.read(appUpdatesProvider.notifier).savePage();
      expect(await const LocalStore().getString(lastRouteKey), contains('"path":"/timetable"'));
    });
  }

  testWidgets('a version turned down is not offered again the next day', (tester) async {
    SharedPreferences.setMockInitialValues({
      'uc.v1.g.update_asked': '{"code":7,"at":${DateTime.now().subtract(const Duration(days: 2)).millisecondsSinceEpoch}}',
    });
    final play = FakePlay(newer);
    await bootApp(tester, await signedInApi(courseRoutes()), extra: [playUpdatesProvider.overrideWithValue(play)]);
    expect(play.calls, ['check']);
  });

  testWidgets('started in a course, Play is asked nothing there', (tester) async {
    final play = FakePlay(newer);
    await bootApp(
      tester,
      await signedInApi(courseRoutes()),
      location: '/courses/c1/live',
      extra: [playUpdatesProvider.overrideWithValue(play)],
      settle: false,
    );
    expect(play.calls, isEmpty);
  });

  testWidgets("a version the server no longer supports: Play's full-screen update, or carry on", (tester) async {
    final play = FakePlay(newer);
    await bootApp(tester, await signedInApi(courseRoutes()), config: old, extra: [playUpdatesProvider.overrideWithValue(play)]);
    expect(find.text('這個版本已停止支援，請更新 UniCou。'), findsOneWidget);
    expect(play.calls, isEmpty);
    await tester.tap(byKey('get-newest-app'));
    await tester.pumpAndSettle();
    expect(play.calls, ['check', 'immediate']);
    await tester.tap(byKey('update-required-continue'));
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);
  });

  testWidgets('iOS opens the App Store page; the web reloads', (tester) async {
    final opened = <Uri>[];
    await bootApp(
      tester,
      await signedInApi(courseRoutes()),
      config: old,
      extra: [
        platformCapabilitiesProvider.overrideWithValue(const PlatformCapabilities(isWeb: false, platform: TargetPlatform.iOS)),
        appUpdaterProvider.overrideWithValue(
          AppUpdater(web: false, storeUrl: 'https://apps.apple.com/app/id1', open: (u) async => opened.add(u)),
        ),
      ],
    );
    await tester.tap(byKey('get-newest-app'));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://apps.apple.com/app/id1')]);
  });

  group('a page this version does not have', () {
    testWidgets('cold start: signs in as usual, then says to update; Home is one tap away', (tester) async {
      var reloads = 0;
      final c = await bootApp(
        tester,
        await signedInApi(courseRoutes()),
        location: '/brand-new/page',
        extra: [appUpdaterProvider.overrideWithValue(AppUpdater(web: true, reload: () => reloads++))],
      );
      expect(byKey('update-needed'), findsOneWidget);
      expect(find.text('目前版本不支援此頁面，請重新整理。'), findsOneWidget);
      await tester.tap(byKey('get-newest-app'));
      expect(reloads, 1);
      await tester.tap(byKey('update-needed-home'));
      await tester.pumpAndSettle();
      expect(currentPath(c), '/home');
    });

    testWidgets('a new page of a course, opened over another page', (tester) async {
      final c = await bootApp(tester, await signedInApi(courseRoutes()), extra: [appHeaderProvider.overrideWithValue('android/0.1.0+1')]);
      unawaited(c.read(routerProvider).push('/courses/c1/hologram'));
      await tester.pumpAndSettle();
      expect(byKey('update-needed'), findsOneWidget);
      expect(byKey('get-newest-app'), findsOneWidget, reason: 'Android: the Play page is known');
    });
  });
}
