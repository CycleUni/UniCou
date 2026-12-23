import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/network/retry_policy.dart';
import 'package:unicou_app/core/realtime/course_changed.dart';
import 'package:unicou_app/core/realtime/live_controller.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/seb/seb_gate.dart';

/// Goldens are rendered on a developer Mac and compared on CI's macOS runner. The two rasterise a few edge
/// pixels differently (anti-aliasing), so an exact match always failed on CI with diffs of 0.00–0.02 %.
/// Accept differences up to [goldenTolerance]; real layout changes move far more pixels than that.
const goldenTolerance = 0.005; // 0.5 %

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final current = goldenFileComparator;
  if (current is LocalFileComparator) {
    goldenFileComparator = _TolerantComparator(current.basedir.resolve('_'), tolerance: goldenTolerance);
  }
  // Deferred parts (`deferred as`) load on real time; inside a widget test's fake time the first load never finishes.
  // Sign-out wipes local exam drafts through SharedPreferences, which never answers in a test without a mock store.
  SharedPreferences.setMockInitialValues({});
  // Reads that a class-wide push spreads over a few seconds happen at once here (a test sets its own wait).
  liveFetchDelay = () => Duration.zero;
  liveChangedDelay = () => Duration.zero;
  // Waits of retries and polls are exact here.
  retryJitter = () => 0;
  await preloadSebGateParts();
  await preloadDeferredRoutes();
  await testMain();
}

class _TolerantComparator extends LocalFileComparator {
  _TolerantComparator(super.testFile, {required this.tolerance});

  final double tolerance;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(imageBytes, await getGoldenBytes(golden));
    if (result.passed || result.diffPercent <= tolerance) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }
}
