import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/activity/activity_monitor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final binding = TestWidgetsFlutterBinding.instance;

  void pointer() => GestureBinding.instance.pointerRouter.route(const PointerHoverEvent(position: Offset(1, 1)));

  testWidgets('idle after ${ActivityMonitor.defaultIdleAfter.inMinutes} min without input; the next input is back', (tester) async {
    final m = ActivityMonitor();
    addTearDown(m.dispose);
    expect(m.active.value, isTrue);

    await tester.pump(ActivityMonitor.defaultIdleAfter - const Duration(minutes: 2));
    pointer();
    await tester.pump(ActivityMonitor.defaultIdleAfter - const Duration(minutes: 1));
    expect(m.active.value, isTrue, reason: 'input restarted the idle clock');

    await tester.pump(const Duration(minutes: 2));
    expect(m.idle, isTrue);
    expect(m.active.value, isFalse);

    pointer();
    expect(m.active.value, isTrue);
  });

  testWidgets('a background app or tab, or no network, is not active; a shown unfocused window is', (tester) async {
    final net = StreamController<List<ConnectivityResult>>();
    final m = ActivityMonitor(connectivity: net.stream);
    addTearDown(() async {
      m.dispose();
      await net.close();
    });

    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(m.active.value, isTrue);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(m.active.value, isFalse);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(m.active.value, isTrue);

    net.add([ConnectivityResult.none]);
    await tester.pump();
    expect(m.active.value, isFalse);
    net.add([ConnectivityResult.wifi]);
    await tester.pump();
    expect(m.active.value, isTrue);
  });
}
