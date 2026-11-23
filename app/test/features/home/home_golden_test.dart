@Tags(['golden'])
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/home/home_page.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';
import 'home_fixtures.dart';

/// Pinned clock and server time, so countdowns, the greeting and the timeline render the same every run.
Future<void> bootHome(WidgetTester tester, Map<String, dynamic> Function() home, {required Size size}) async {
  final api = await signedInApi({...courseRoutes(), 'GET /me/home': (o) async => json(home())});
  await bootApp(tester, api, size: size, extra: [clockProvider.overrideWithValue(() => mondayMorning)]);
}

void main() {
  testWidgets('golden: busy compact light', (tester) async {
    await bootHome(tester, () => busyHome(mondayMorning), size: const Size(390, 1500));
    await expectLater(find.byType(HomePage), matchesGoldenFile('goldens/home_busy_compact_light.png'));
  });

  testWidgets('golden: busy compact dark', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await bootHome(tester, () => busyHome(mondayMorning), size: const Size(390, 1500));
    await expectLater(find.byType(HomePage), matchesGoldenFile('goldens/home_busy_compact_dark.png'));
  });

  testWidgets('golden: busy large', (tester) async {
    await bootHome(tester, () => busyHome(mondayMorning), size: Size(goldenWidths['large']!, 1100));
    await expectLater(find.byType(HomePage), matchesGoldenFile('goldens/home_busy_large.png'));
  });

  testWidgets('golden: all clear compact', (tester) async {
    await bootHome(tester, () => homeJson(serverNow: mondayMorning.millisecondsSinceEpoch), size: const Size(390, 844));
    await expectLater(find.byType(HomePage), matchesGoldenFile('goldens/home_all_clear_compact.png'));
  });

  testWidgets('golden: loading compact', (tester) async {
    final pending = Completer<FakeResponse>();
    final api = await signedInApi({...courseRoutes(), 'GET /me/home': (o) => pending.future});
    await bootApp(tester, api, settle: false);
    await expectLater(find.byType(HomePage), matchesGoldenFile('goldens/home_loading_compact.png'));
    pending.complete(json(homeJson()));
    await tester.pumpAndSettle();
  });
}
