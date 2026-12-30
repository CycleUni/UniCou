import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/config/app_config.dart';
import 'package:unicou_app/core/config/app_version.dart';
import 'package:unicou_app/core/platform/capabilities.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/core/update/store_updates.dart';
import 'package:unicou_app/shared/widgets/app_update_dialog.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

class FakeStore implements StoreUpdates {
  FakeStore(this.listing, {this.osVersion = 'Version 17.2 (Build 21C62)'});
  StoreListing? listing;
  int lookups = 0;

  /// Set: Apple has not answered until it completes.
  Completer<void>? answering;

  @override
  final String? osVersion;

  @override
  Future<StoreListing?> lookup() async {
    lookups++;
    await answering?.future;
    return listing;
  }
}

Finder byKey(String k) => find.byKey(ValueKey(k));

const storeUrl = 'https://apps.apple.com/app/id6848711651';
const ios = PlatformCapabilities(isWeb: false, platform: TargetPlatform.iOS);
const newer = StoreListing(version: '1.1.0', minimumOsVersion: '15.0');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final opened = <Uri>[];
  setUp(opened.clear);

  var now = DateTime(2026, 6, 1);
  setUp(() => now = DateTime(2026, 6, 1));

  /// One start of the App (version 1.0.0 on iOS); what is stored on the device stays between starts.
  Future<void> start(
    WidgetTester tester,
    StoreUpdates store, {
    String? location,
    AppConfig config = testConfig,
    Future<AppConfig>? late,
  }) async {
    await tester.pumpWidget(const SizedBox());
    await bootApp(
      tester,
      await signedInApi(courseRoutes()),
      location: location,
      config: config,
      lateConfig: late,
      settle: location == null,
      extra: [
        platformCapabilitiesProvider.overrideWithValue(ios),
        appHeaderProvider.overrideWithValue('ios/1.0.0+2'),
        storeUpdatesProvider.overrideWithValue(store),
        clockProvider.overrideWithValue(() => now),
        appUpdaterProvider.overrideWithValue(AppUpdater(web: false, storeUrl: storeUrl, open: (u) async => opened.add(u))),
      ],
    );
  }

  testWidgets('a newer App Store version is offered on top-level pages, asked once per start', (tester) async {
    final store = FakeStore(newer);
    await start(tester, store);
    expect(byKey('update-available').hitTestable(), findsOneWidget);
    expect(find.text('有新版本 1.1.0'), findsOneWidget);
    final c = ProviderScope.containerOf(tester.element(byKey('update-available')));
    c.read(routerProvider).go('/timetable');
    await tester.pumpAndSettle();
    expect(store.lookups, 1);
    expect(byKey('update-available').hitTestable(), findsOneWidget);
    c.read(routerProvider).go('/courses/c1/live');
    await pumpFrames(tester);
    expect(byKey('update-available').hitTestable(), findsNothing, reason: 'never over a class');
  });

  for (final (name, store) in [
    ('the same version', FakeStore(const StoreListing(version: '1.0.0', minimumOsVersion: '15.0'))),
    ('an older store version', FakeStore(const StoreListing(version: '0.9.9', minimumOsVersion: '15.0'))),
    ('an iOS too old for it', FakeStore(newer, osVersion: 'Version 14.8 (Build 18H17)')),
    ('no answer', FakeStore(null)),
    ('an unreadable version', FakeStore(const StoreListing(version: 'soon'))),
  ]) {
    testWidgets('not offered: $name', (tester) async {
      await start(tester, store);
      expect(store.lookups, 1);
      expect(byKey('update-available'), findsNothing);
    });
  }

  testWidgets('an OS version that cannot be read, or two-part versions, still offer', (tester) async {
    await start(tester, FakeStore(const StoreListing(version: '1.1', minimumOsVersion: '15.0'), osVersion: null));
    expect(find.text('有新版本 1.1'), findsOneWidget);
  });

  testWidgets('not asked away from a top-level page', (tester) async {
    final store = FakeStore(newer);
    await start(tester, store, location: '/courses/c1/live');
    expect(store.lookups, 0);
  });

  testWidgets('not asked when the version is no longer supported', (tester) async {
    final store = FakeStore(newer);
    await start(tester, store, config: const AppConfig(minAppVersion: '99.0.0'));
    expect(store.lookups, 0);
  });

  testWidgets('settings that arrive after the start neither lose the notice nor ask again', (tester) async {
    final store = FakeStore(newer);
    final late = Completer<AppConfig>();
    await start(tester, store, config: AppConfig.unreached, late: late.future);
    expect(store.lookups, 1);
    late.complete(testConfig);
    await tester.pumpAndSettle();
    expect(store.lookups, 1);
    expect(byKey('update-available'), findsOneWidget);
  });

  testWidgets('settings that arrive while Apple is answering do not lose the answer', (tester) async {
    final store = FakeStore(newer)..answering = Completer();
    final late = Completer<AppConfig>();
    await start(tester, store, config: AppConfig.unreached, late: late.future);
    late.complete(testConfig);
    await tester.pumpAndSettle();
    store.answering!.complete();
    await tester.pumpAndSettle();
    expect(store.lookups, 1);
    expect(byKey('update-available'), findsOneWidget);
  });

  testWidgets('later: quiet for 7 days for that version, 1 day before a newer one', (tester) async {
    final store = FakeStore(newer);
    await start(tester, store);
    await tester.tap(byKey('update-store-later'));
    await tester.pumpAndSettle();
    expect(byKey('update-available'), findsNothing);
    expect(opened, isEmpty);

    now = now.add(const Duration(days: 6));
    await start(tester, store);
    expect(byKey('update-available'), findsNothing);
    now = now.add(const Duration(days: 1));
    await start(tester, store);
    expect(byKey('update-available'), findsOneWidget);

    await tester.tap(byKey('update-store-later'));
    await tester.pumpAndSettle();
    store.listing = const StoreListing(version: '1.2.0');
    now = now.add(const Duration(hours: 23));
    await start(tester, store);
    expect(byKey('update-available'), findsNothing);
    now = now.add(const Duration(hours: 1));
    await start(tester, store);
    expect(find.text('有新版本 1.2.0'), findsOneWidget);
  });

  testWidgets('update opens the store page, hides the notice and keeps the version quiet', (tester) async {
    final store = FakeStore(newer);
    await start(tester, store);
    await tester.tap(byKey('update-store-open'));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse(storeUrl)]);
    expect(byKey('update-available'), findsNothing);
    now = now.add(const Duration(days: 6));
    await start(tester, store);
    expect(byKey('update-available'), findsNothing);
  });

  group('who asks Apple', () {
    StoreUpdates? storeFor(PlatformCapabilities p, {String url = storeUrl}) {
      final c = ProviderContainer(
        overrides: [platformCapabilitiesProvider.overrideWithValue(p), appStoreUrlProvider.overrideWithValue(url)],
      );
      addTearDown(c.dispose);
      return c.read(storeUpdatesProvider);
    }

    test('only iOS, and only with the App id', () {
      expect(storeFor(ios), isA<AppStoreLookup>().having((l) => l.id, 'id', '6848711651'));
      expect(storeFor(ios, url: ''), isNull);
      expect(storeFor(ios, url: 'https://apps.apple.com/app/unicou'), isNull);
      expect(storeFor(const PlatformCapabilities(isWeb: false)), isNull);
      expect(storeFor(const PlatformCapabilities(isWeb: true, platform: TargetPlatform.iOS)), isNull);
      expect(storeFor(const PlatformCapabilities(isWeb: false, platform: TargetPlatform.macOS)), isNull);
    });
  });

  group('the lookup', () {
    FakeResponse reply(Object body, {int status = 200}) => FakeResponse(status, null, const {
      'content-type': 'text/javascript; charset=utf-8',
    }, utf8.encode(body is String ? body : jsonEncode(body)));
    Map<String, Object?> found({String bundleId = 'com.cycleuni.unicou', Object? version = '1.0.0'}) => {
      'resultCount': 1,
      'results': [
        {'version': version, 'minimumOsVersion': '15.0', 'bundleId': bundleId},
      ],
    };
    Future<StoreListing?> lookup(Handler handler) => AppStoreLookup('6848711651', adapter: FakeAdapter(handler)).lookup();

    test('one plain request to Apple with nothing but the App id', () async {
      final adapter = FakeAdapter((o) async => reply(found()));
      final listing = await AppStoreLookup('6848711651', adapter: adapter).lookup();
      expect(listing?.version, '1.0.0');
      expect(listing?.minimumOsVersion, '15.0');
      final request = adapter.requests.single;
      expect(request.method, 'GET');
      expect(request.uri.toString(), 'https://itunes.apple.com/lookup?id=6848711651&country=tw');
      expect(request.headers, isEmpty);
      expect(request.data, isNull);
    });

    test('every failure reads as nothing', () async {
      expect(await lookup((o) async => throw StateError('offline')), isNull);
      expect(await lookup((o) async => reply(found(), status: 503)), isNull);
      expect(await lookup((o) async => reply('<html>')), isNull);
      expect(await lookup((o) async => reply('[]')), isNull);
      expect(await lookup((o) async => reply({'resultCount': 0, 'results': <Object>[]})), isNull);
      expect(await lookup((o) async => reply(found(bundleId: 'com.example.other'))), isNull);
      expect(await lookup((o) async => reply(found(version: 2))), isNull);
    });

    test('gives up after the timeout', () async {
      final slow = FakeAdapter((o) => Completer<FakeResponse>().future);
      expect(await AppStoreLookup('1', adapter: slow, timeout: const Duration(milliseconds: 20)).lookup(), isNull);
    });
  });
}
