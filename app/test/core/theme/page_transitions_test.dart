import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/routing/keyed_route.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/core/theme/page_transitions_common.dart';
import 'package:unicou_app/core/theme/page_transitions_web.dart' as web_transitions;
import 'package:unicou_app/shared/ui/ui.dart';

Future<Object?> _sendBackGesture(WidgetTester tester, String method, [Map<String, Object?>? arguments]) async {
  ByteData? reply;
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.backGesture.name,
    SystemChannels.backGesture.codec.encodeMethodCall(MethodCall(method, arguments)),
    (data) => reply = data,
  );
  if (reply == null) return null;
  return SystemChannels.backGesture.codec.decodeEnvelope(reply!);
}

Map<String, Object?> _backEvent({required double progress, double x = 10, double y = 300, SwipeEdge edge = SwipeEdge.left}) => {
  'touchOffset': <double>[x, y],
  'progress': progress,
  'swipeEdge': edge.index,
};

Future<void> _pumpTwoPageApp(
  WidgetTester tester, {
  required Widget secondPage,
  TextDirection textDirection = TextDirection.ltr,
  bool pushImmediately = true,
}) async {
  final navKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navKey,
      theme: AppTheme.light(),
      builder: (context, child) => Directionality(textDirection: textDirection, child: child!),
      home: const ColoredBox(key: ValueKey('first-page'), color: Colors.white, child: SizedBox.expand()),
    ),
  );
  if (pushImmediately) {
    unawaited(navKey.currentState!.push<void>(MaterialPageRoute<void>(builder: (_) => secondPage)));
    await tester.pumpAndSettle();
  }
}

Future<TestGesture> _startTouch(WidgetTester tester, Offset start, {PointerDeviceKind kind = PointerDeviceKind.touch}) =>
    tester.startGesture(start, kind: kind);

void main() {
  group('Android predictive back gesture', () {
    final android = TargetPlatformVariant.only(TargetPlatform.android);

    testWidgets('starts, scales during update, and stays when cancelled', variant: android, (tester) async {
      await _pumpTwoPageApp(
        tester,
        secondPage: const ColoredBox(key: ValueKey('second-page'), color: Colors.blue, child: SizedBox.expand()),
      );

      final started = await _sendBackGesture(tester, 'startBackGesture', _backEvent(progress: 0.0));
      expect(started, isTrue);

      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      expect(nav.userGestureInProgress, isTrue);

      await _sendBackGesture(tester, 'updateBackGestureProgress', _backEvent(progress: 0.4, x: 160));
      await tester.pump();
      expect(find.byKey(const ValueKey('second-page')), findsOneWidget);
      final secondWidth = tester.getRect(find.byKey(const ValueKey('second-page'))).width;
      expect(secondWidth, lessThan(tester.view.physicalSize.width / tester.view.devicePixelRatio));

      await _sendBackGesture(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsOneWidget);
      expect(nav.userGestureInProgress, isFalse);
    });

    testWidgets('commits and pops the current route', variant: android, (tester) async {
      await _pumpTwoPageApp(
        tester,
        secondPage: const ColoredBox(key: ValueKey('second-page'), color: Colors.blue, child: SizedBox.expand()),
      );

      expect(await _sendBackGesture(tester, 'startBackGesture', _backEvent(progress: 0.0)), isTrue);
      await _sendBackGesture(tester, 'updateBackGestureProgress', _backEvent(progress: 0.6, x: 240));
      await tester.pump();
      await _sendBackGesture(tester, 'commitBackGesture');
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('second-page')), findsNothing);
      expect(find.byKey(const ValueKey('first-page')), findsOneWidget);
    });

    testWidgets('returns false on root route and when PopScope blocks pop', variant: android, (tester) async {
      await _pumpTwoPageApp(tester, secondPage: const SizedBox.shrink(), pushImmediately: false);
      expect(await _sendBackGesture(tester, 'startBackGesture', _backEvent(progress: 0.0)), isFalse);

      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        nav.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const PopScope<Object?>(
              canPop: false,
              child: ColoredBox(key: ValueKey('blocked-page'), color: Colors.red, child: SizedBox.expand()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(await _sendBackGesture(tester, 'startBackGesture', _backEvent(progress: 0.0)), isFalse);
      expect(find.byKey(const ValueKey('blocked-page')), findsOneWidget);
    });
  });

  group('iOS interactive pop gesture', () {
    final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

    testWidgets('leading-edge right-swipe pops past half width and snaps back when short', variant: ios, (tester) async {
      await _pumpTwoPageApp(
        tester,
        secondPage: const ColoredBox(key: ValueKey('second-page'), color: Colors.blue, child: SizedBox.expand()),
      );

      // Short slow drag cancels.
      final shortGesture = await _startTouch(tester, const Offset(5, 300));
      await shortGesture.moveBy(const Offset(80, 0));
      await tester.pump();
      expect(tester.getTopLeft(find.byKey(const ValueKey('second-page'))).dx, greaterThan(0));
      await shortGesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsOneWidget);
      expect(tester.getTopLeft(find.byKey(const ValueKey('second-page'))).dx, 0);

      // Drag past 50% pops.
      final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
      final popGesture = await _startTouch(tester, const Offset(5, 300));
      await popGesture.moveBy(Offset(width * 0.6, 0));
      await tester.pump();
      await popGesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsNothing);
    });

    testWidgets('content-area right-swipe slides interactively, pops past half or on fling, and cancels when short', variant: ios, (
      tester,
    ) async {
      await _pumpTwoPageApp(
        tester,
        secondPage: const ColoredBox(key: ValueKey('second-page'), color: Colors.blue, child: SizedBox.expand()),
      );
      final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
      final start = Offset(width / 2, 300);

      // Short slow content swipe slides and cancels.
      final shortGesture = await _startTouch(tester, start);
      await shortGesture.moveBy(const Offset(30, 0));
      await shortGesture.moveBy(const Offset(70, 0));
      await tester.pump();
      expect(tester.getTopLeft(find.byKey(const ValueKey('second-page'))).dx, greaterThan(0));
      await shortGesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsOneWidget);
      expect(tester.getTopLeft(find.byKey(const ValueKey('second-page'))).dx, 0);

      // Drag past half pops.
      final dragGesture = await _startTouch(tester, start);
      await dragGesture.moveBy(const Offset(30, 0));
      await dragGesture.moveBy(Offset(width * 0.55, 0));
      await tester.pump();
      await dragGesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsNothing);

      // Re-push and verify fast fling pops.
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        nav.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const ColoredBox(key: ValueKey('second-page'), color: Colors.blue, child: SizedBox.expand()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.flingFrom(start, const Offset(200, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsNothing);
    });

    testWidgets('content-area left-swipe does not pop or move the page', variant: ios, (tester) async {
      await _pumpTwoPageApp(
        tester,
        secondPage: const ColoredBox(key: ValueKey('second-page'), color: Colors.blue, child: SizedBox.expand()),
      );

      final gesture = await _startTouch(tester, const Offset(400, 300));
      await gesture.moveBy(const Offset(-30, 0));
      await gesture.moveBy(const Offset(-250, 0));
      await tester.pump();
      expect(tester.getTopLeft(find.byKey(const ValueKey('second-page'))).dx, 0);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsOneWidget);
    });

    testWidgets('vertical drag on ListView scrolls instead of popping', variant: ios, (tester) async {
      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);
      await _pumpTwoPageApp(
        tester,
        secondPage: Material(
          key: const ValueKey('second-page'),
          child: ListView.builder(
            controller: scrollController,
            itemCount: 40,
            itemBuilder: (_, i) => SizedBox(height: 60, child: Text('Item $i')),
          ),
        ),
      );

      await tester.dragFrom(const Offset(300, 400), const Offset(0, -250));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsOneWidget);
      expect(scrollController.offset, greaterThan(0));
    });

    testWidgets('content swipe yields to horizontal scroll view while edge swipe still pops', variant: ios, (tester) async {
      final scrollController = ScrollController(initialScrollOffset: 300);
      addTearDown(scrollController.dispose);
      await _pumpTwoPageApp(
        tester,
        secondPage: ColoredBox(
          key: const ValueKey('second-page'),
          color: Colors.white,
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: 120,
              child: SingleChildScrollView(
                key: const ValueKey('h-scroll'),
                controller: scrollController,
                scrollDirection: Axis.horizontal,
                child: const SizedBox(width: 2000, height: 120),
              ),
            ),
          ),
        ),
      );

      final before = scrollController.offset;
      await tester.dragFrom(const Offset(250, 60), const Offset(200, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsOneWidget);
      expect(scrollController.offset, lessThan(before));

      // Leading-edge swipe still pops even over the horizontal scroll area.
      final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
      final edge = await _startTouch(tester, const Offset(5, 60));
      await edge.moveBy(Offset(width * 0.65, 0));
      await tester.pump();
      await edge.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsNothing);
    });

    testWidgets('content swipe yields to USlider', variant: ios, (tester) async {
      var value = 0.2;
      await _pumpTwoPageApp(
        tester,
        secondPage: ColoredBox(
          key: const ValueKey('second-page'),
          color: Colors.white,
          child: Center(
            child: StatefulBuilder(
              builder: (context, setState) => SizedBox(
                width: 300,
                child: USlider(key: const ValueKey('slider'), value: value, onChanged: (next) => setState(() => value = next)),
              ),
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.byKey(const ValueKey('slider')));
      await tester.dragFrom(center, const Offset(200, 0));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsOneWidget);
      expect(value, greaterThan(0.2));
    });

    testWidgets('mouse drag in content area does not pop', variant: ios, (tester) async {
      await _pumpTwoPageApp(
        tester,
        secondPage: const ColoredBox(key: ValueKey('second-page'), color: Colors.blue, child: SizedBox.expand()),
      );

      final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
      final gesture = await _startTouch(tester, const Offset(250, 300), kind: PointerDeviceKind.mouse);
      await gesture.moveBy(Offset(width * 0.6, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsOneWidget);
    });

    testWidgets('RTL pops on right-to-left content swipe and ignores left-to-right', variant: ios, (tester) async {
      await _pumpTwoPageApp(
        tester,
        textDirection: TextDirection.rtl,
        secondPage: const ColoredBox(key: ValueKey('second-page'), color: Colors.blue, child: SizedBox.expand()),
      );
      final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;

      // Left-to-right is reverse in RTL and must not pop.
      final wrong = await _startTouch(tester, Offset(width / 2, 300));
      await wrong.moveBy(const Offset(30, 0));
      await wrong.moveBy(Offset(width * 0.5, 0));
      await tester.pump();
      expect(tester.getTopLeft(find.byKey(const ValueKey('second-page'))).dx, 0);
      await wrong.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsOneWidget);

      // Right-to-left pops in RTL.
      final rightToLeft = await _startTouch(tester, Offset(width / 2, 300));
      await rightToLeft.moveBy(const Offset(-30, 0));
      await rightToLeft.moveBy(Offset(-width * 0.6, 0));
      await tester.pump();
      await rightToLeft.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsNothing);
    });

    testWidgets('PopScope(canPop: false) blocks both edge and content pop gestures', variant: ios, (tester) async {
      await _pumpTwoPageApp(
        tester,
        secondPage: const PopScope<Object?>(
          canPop: false,
          child: ColoredBox(key: ValueKey('second-page'), color: Colors.blue, child: SizedBox.expand()),
        ),
      );
      final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;

      for (final start in [const Offset(5, 300), Offset(width / 2, 300)]) {
        final gesture = await _startTouch(tester, start);
        await gesture.moveBy(Offset(width * 0.65, 0));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('second-page')), findsOneWidget);
      }
    });
  });

  group('macOS interactive pop gesture', () {
    final macos = TargetPlatformVariant.only(TargetPlatform.macOS);

    testWidgets('leading-edge swipe pops while content-area swipe does not', variant: macos, (tester) async {
      await _pumpTwoPageApp(
        tester,
        secondPage: const ColoredBox(key: ValueKey('second-page'), color: Colors.blue, child: SizedBox.expand()),
      );
      final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;

      // Content swipe is disabled on macOS.
      final content = await _startTouch(tester, Offset(width / 2, 300));
      await content.moveBy(const Offset(30, 0));
      await content.moveBy(Offset(width * 0.6, 0));
      await tester.pump();
      await content.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsOneWidget);

      // Edge swipe pops on macOS.
      final edge = await _startTouch(tester, const Offset(5, 300));
      await edge.moveBy(Offset(width * 0.65, 0));
      await tester.pump();
      await edge.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('second-page')), findsNothing);
    });
  });

  group('BuiltOnTop reveal during back gestures', () {
    Future<GoRouter> pumpRouterWithBuiltOnTop(WidgetTester tester, VoidCallback onBuilt) async {
      final router = GoRouter(
        initialLocation: '/second',
        routes: [
          GoRoute(
            path: '/',
            builder: (_, state) => BuiltOnTop(
              location: state.matchedLocation,
              builder: (_) {
                onBuilt();
                return const ColoredBox(key: ValueKey('underlying-built'), color: Colors.green, child: SizedBox.expand());
              },
            ),
            routes: [
              GoRoute(
                path: 'second',
                builder: (_, _) => const ColoredBox(key: ValueKey('top-page'), color: Colors.blue, child: SizedBox.expand()),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp.router(theme: AppTheme.light(), routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      return router;
    }

    testWidgets('iOS content-area pop builds underlying BuiltOnTop route', variant: TargetPlatformVariant.only(TargetPlatform.iOS), (
      tester,
    ) async {
      var built = 0;
      await pumpRouterWithBuiltOnTop(tester, () => built++);
      expect(built, 0);

      final gesture = await _startTouch(tester, const Offset(300, 300));
      await gesture.moveBy(const Offset(30, 0));
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();
      await tester.pump();
      expect(built, 1);

      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('Android predictive back builds underlying BuiltOnTop route', variant: TargetPlatformVariant.only(TargetPlatform.android), (
      tester,
    ) async {
      var built = 0;
      await pumpRouterWithBuiltOnTop(tester, () => built++);
      expect(built, 0);

      expect(await _sendBackGesture(tester, 'startBackGesture', _backEvent(progress: 0.0)), isTrue);
      await _sendBackGesture(tester, 'updateBackGestureProgress', _backEvent(progress: 0.25, x: 120));
      await tester.pump();
      await tester.pump();
      expect(built, 1);

      await _sendBackGesture(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
    });
  });

  group('reduced motion and web transitions', () {
    final mobile = TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});

    testWidgets('disableAnimations skips transition animations on Android and iOS', variant: mobile, (tester) async {
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!),
          home: const ColoredBox(key: ValueKey('first-page'), color: Colors.white, child: SizedBox.expand()),
        ),
      );
      unawaited(
        navKey.currentState!.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => const ColoredBox(key: ValueKey('second-page'), color: Colors.blue, child: SizedBox.expand()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getTopLeft(find.byKey(const ValueKey('second-page'))).dx, 0);
      expect(
        tester.getRect(find.byKey(const ValueKey('second-page'))).width,
        tester.view.physicalSize.width / tester.view.devicePixelRatio,
      );
      await tester.pumpAndSettle();
    });

    test('web transitions use AppPageTransitionsBuilder for every platform', () {
      final theme = web_transitions.buildAppPageTransitions();
      for (final platform in TargetPlatform.values) {
        expect(theme.builders[platform], isA<AppPageTransitionsBuilder>(), reason: '$platform');
      }
    });
  });
}
