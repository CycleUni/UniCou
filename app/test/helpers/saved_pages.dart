import 'package:dio/dio.dart' show DioException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/app.dart';
import 'package:unicou_app/core/network/api_client.dart' show appRetry;
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/storage/local_store.dart';
import 'package:unicou_app/core/storage/page_cache.dart';
import 'package:unicou_app/core/time/clock.dart';

import 'fake_api.dart';

/// The account a start may open on: one that has accepted the terms.
Map<String, dynamic> savedMe({String role = 'teacher'}) => {
  ...meJson(role: role),
  'terms': {'version': '1', 'accepted_at': 1},
};

/// What an earlier run, at [at], left on this device.
Future<void> savePages(
  DateTime at, {
  Map<String, dynamic>? me,
  Map<String, dynamic>? home,
  List<Map<String, dynamic>>? courses,
  List<Map<String, dynamic>>? classes,
}) async {
  final cache = PageCache(const LocalStore(), () => at);
  await cache.write('u1', CacheEntry.account, me ?? savedMe());
  if (home != null) await cache.write('u1', CacheEntry.home, home);
  if (courses != null) await cache.write('u1', CacheEntry.courses, {'results': courses});
  if (classes != null) await cache.write('u1', CacheEntry.timetable, {'entries': classes, 'has_history': false});
}

/// What is on this device now, as the next start would read it.
Future<PageCache> keptPages(DateTime now) async {
  final cache = PageCache(const LocalStore(), () => now);
  await cache.load('u1');
  return cache;
}

Never offline(RequestOptions o) => throw DioException.connectionError(requestOptions: o, reason: 'offline');

/// Starts the whole app like `bootApp`, looking at every frame ([eachFrame]) and without waiting for it to settle.
Future<ProviderContainer> startOnCopy(
  WidgetTester tester,
  FakeApi api, {
  required DateTime Function() clock,
  String location = '/home',
  Size size = const Size(390, 844),
  List<Override> extra = const [],
  VoidCallback? eachFrame,
}) async {
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    ProviderScope(
      retry: appRetry,
      overrides: [...api.overrides(), clockProvider.overrideWithValue(clock), ...extra],
      child: const UniCouApp(),
    ),
  );
  final c = ProviderScope.containerOf(tester.element(find.byType(UniCouApp)));
  c.read(routerProvider).go(location);
  eachFrame?.call();
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    eachFrame?.call();
  }
  return c;
}
