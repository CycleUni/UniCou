import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/network/retry_policy.dart';
import 'package:unicou_app/core/realtime/course_changed.dart';
import 'package:unicou_app/core/realtime/live_controller.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/time/course_zone.dart';
import 'package:unicou_app/features/seb/seb_gate.dart';

/// Goldens are rendered on Ubuntu, by CI's `goldens` job and by tool/goldens.sh. Other systems draw the edges of text
/// differently (macOS: 0.02–4.6 % of the pixels), so there the pages are built but not compared.
/// Two Linux processors may still differ in a few edge pixels: accept up to [goldenTolerance]; a real layout change
/// moves far more than that.
const goldenTolerance = 0.005; // 0.5 %

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final current = goldenFileComparator;
  if (current is LocalFileComparator) {
    goldenFileComparator = _TolerantComparator(current.basedir.resolve('_'), tolerance: goldenTolerance);
  }
  // Deferred parts (`deferred as`) load on real time; inside a widget test's fake time the first load never finishes.
  // Sign-out wipes local exam drafts through SharedPreferences, which never answers in a test without a mock store.
  // Every test is a device of its own: an account saved by the one before would open the App.
  setUp(() => SharedPreferences.setMockInitialValues({}));
  SharedPreferences.setMockInitialValues({});
  // Reads that a class-wide push spreads over a few seconds happen at once here (a test sets its own wait).
  liveFetchDelay = () => Duration.zero;
  liveChangedDelay = () => Duration.zero;
  // The device is in Taiwan, whatever zone the machine is in (a test of other zones sets its own).
  deviceUtcOffset = (_) => const Duration(hours: 8);
  // Waits of retries and polls are exact here.
  retryJitter = () => 0;
  liveMinInterval = (_) => Duration.zero; // a test of the wait itself sets it back
  await preloadSebGateParts();
  await preloadDeferredRoutes();
  await testMain();
}

class _TolerantComparator extends LocalFileComparator {
  _TolerantComparator(super.testFile, {required this.tolerance});

  final double tolerance;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    if (!Platform.isLinux) {
      debugPrint('$golden not compared: goldens are Linux images (tool/goldens.sh)');
      return true;
    }
    final result = await GoldenFileComparator.compareLists(imageBytes, await getGoldenBytes(golden));
    if (result.passed || result.diffPercent <= tolerance) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }

  @override
  Future<void> update(Uri golden, Uint8List imageBytes) {
    if (!Platform.isLinux) throw FlutterError('Goldens are Linux images: run tool/goldens.sh --update');
    return super.update(golden, imageBytes);
  }
}
