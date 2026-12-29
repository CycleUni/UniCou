import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/adaptive_scaffold.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/ui_finders.dart';

Future<void> _pumpToastHost(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  EdgeInsets padding = EdgeInsets.zero,
  EdgeInsets viewInsets = EdgeInsets.zero,
  required Widget home,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      theme: AppTheme.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(padding: padding, viewInsets: viewInsets),
        child: child!,
      ),
      home: home,
    ),
  );
}

Future<void> _triggerToast(WidgetTester tester, {String label = 'go'}) async {
  await tester.tap(find.text(label));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

void main() {
  testWidgets('toast floats in the lower half: in the middle of a phone, in the right-hand corner of a wider window', (tester) async {
    addTearDown(hideToast);
    for (final width in [390.0, 900.0]) {
      await _pumpToastHost(
        tester,
        size: Size(width, 844),
        padding: const EdgeInsets.only(bottom: 34),
        home: Builder(
          builder: (context) => Center(
            child: UButton(onPressed: () => showToast(context, 'Saved'), label: const Text('go')),
          ),
        ),
      );
      await _triggerToast(tester);
      final card = find.descendant(of: anyToast, matching: find.byType(UNotice));
      final rect = tester.getRect(card);
      expect(rect.top, greaterThan(844 / 2), reason: 'width $width');
      expect(rect.bottom, lessThanOrEqualTo(844 - 34), reason: 'width $width');
      expect(rect.width, lessThanOrEqualTo(560), reason: 'width $width');
      expect(rect.left, greaterThanOrEqualTo(16), reason: 'width $width');
      expect(rect.right, lessThanOrEqualTo(width - 16), reason: 'width $width');
      if (width < 600) {
        expect(rect.center.dx, closeTo(width / 2, 1));
      } else {
        expect(rect.right, closeTo(width - 24, 1));
      }
      hideToast();
      await tester.pump();
    }
  });

  testWidgets('toast sits above the keyboard when viewInsets.bottom is set', (tester) async {
    addTearDown(hideToast);
    const keyboardHeight = 300.0;
    await _pumpToastHost(
      tester,
      size: const Size(390, 844),
      viewInsets: const EdgeInsets.only(bottom: keyboardHeight),
      home: Builder(
        builder: (context) => Align(
          alignment: Alignment.topCenter,
          child: UButton(onPressed: () => showToast(context, 'Saved'), label: const Text('go')),
        ),
      ),
    );
    await _triggerToast(tester);
    final rect = tester.getRect(find.descendant(of: anyToast, matching: find.byType(UNotice)));
    expect(rect.bottom, lessThanOrEqualTo(844 - keyboardHeight));
  });

  testWidgets('toast sits above a compact bottom navigation bar', (tester) async {
    addTearDown(hideToast);
    await _pumpToastHost(
      tester,
      size: const Size(390, 844),
      padding: const EdgeInsets.only(bottom: 34),
      home: AdaptiveScaffold(
        selectedIndex: 0,
        onDestinationSelected: (_) {},
        destinations: const [
          AdaptiveDestination(icon: AppIcons.house, label: 'Home'),
          AdaptiveDestination(icon: AppIcons.graduationCap, label: 'Courses'),
        ],
        body: Builder(
          builder: (context) => Center(
            child: UButton(onPressed: () => showToast(context, 'Saved'), label: const Text('go')),
          ),
        ),
      ),
    );
    await _triggerToast(tester);
    final toastRect = tester.getRect(find.descendant(of: anyToast, matching: find.byType(UNotice)));
    final navRect = tester.getRect(find.byType(UNavBar));
    expect(toastRect.bottom, lessThanOrEqualTo(navRect.top));
  });

  testWidgets('without a navigation bar on a phone it rests just above the safe area', (tester) async {
    addTearDown(hideToast);
    await _pumpToastHost(
      tester,
      padding: const EdgeInsets.only(bottom: 34),
      home: Builder(
        builder: (context) => Center(
          child: UButton(onPressed: () => showToast(context, 'Saved'), label: const Text('go')),
        ),
      ),
    );
    await _triggerToast(tester);
    expect(tester.getRect(find.descendant(of: anyToast, matching: find.byType(UNotice))).bottom, closeTo(844 - 34 - 16, 1));
  });

  testWidgets('comes down when a page without the navigation bar opens over it', (tester) async {
    addTearDown(hideToast);
    await _pumpToastHost(
      tester,
      home: AdaptiveScaffold(
        selectedIndex: 0,
        onDestinationSelected: (_) {},
        destinations: const [
          AdaptiveDestination(icon: AppIcons.house, label: 'Home'),
          AdaptiveDestination(icon: AppIcons.graduationCap, label: 'Courses'),
        ],
        body: Builder(
          builder: (context) => Center(
            child: UButton(onPressed: () => showToast(context, 'Saved'), label: const Text('go')),
          ),
        ),
      ),
    );
    await _triggerToast(tester);
    final card = find.descendant(of: anyToast, matching: find.byType(UNotice));
    expect(tester.getRect(card).bottom, closeTo(tester.getRect(find.byType(UNavBar)).top - 8, 1));
    unawaited(
      tester.state<NavigatorState>(find.byType(Navigator)).push<void>(PageRouteBuilder(pageBuilder: (_, _, _) => const SizedBox.expand())),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.getRect(card).bottom, closeTo(844 - 16, 1));
  });

  testWidgets('sits above the navigation bar also where the App does not start at the top of the screen (the demo strip)', (tester) async {
    addTearDown(hideToast);
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            const SizedBox(height: 60),
            Expanded(
              child: MaterialApp(
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                theme: AppTheme.light(),
                home: AdaptiveScaffold(
                  selectedIndex: 0,
                  onDestinationSelected: (_) {},
                  destinations: const [
                    AdaptiveDestination(icon: AppIcons.house, label: 'Home'),
                    AdaptiveDestination(icon: AppIcons.graduationCap, label: 'Courses'),
                  ],
                  body: Builder(
                    builder: (context) => Center(
                      child: UButton(onPressed: () => showToast(context, 'Saved'), label: const Text('go')),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    await _triggerToast(tester);
    final card = tester.getRect(find.descendant(of: anyToast, matching: find.byType(UNotice)));
    expect(card.bottom, closeTo(tester.getRect(find.byType(UNavBar)).top - 8, 1));
  });

  testWidgets('floats above a sheet that opens under it, so its last choice can be tapped', (tester) async {
    addTearDown(hideToast);
    await _pumpToastHost(
      tester,
      home: Builder(
        builder: (context) => Center(
          child: UButton(
            onPressed: () {
              showToast(context, 'Saved');
              unawaited(
                showUSheet<void>(
                  context: context,
                  builder: (_) => const SizedBox(key: ValueKey('sheet'), height: 200, width: double.infinity),
                ),
              );
            },
            label: const Text('go'),
          ),
        ),
      ),
    );
    await _triggerToast(tester);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final card = tester.getRect(find.descendant(of: anyToast, matching: find.byType(UNotice)));
    expect(card.bottom, lessThanOrEqualTo(tester.getRect(find.byKey(const ValueKey('sheet'))).top));
  });

  testWidgets('a tap beside the toast card reaches the page', (tester) async {
    addTearDown(hideToast);
    Offset? tappedAt;
    await _pumpToastHost(
      tester,
      size: const Size(900, 844),
      home: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => tappedAt = d.globalPosition,
        child: Builder(
          builder: (context) => Center(
            child: UButton(onPressed: () => showToast(context, 'Saved'), label: const Text('go')),
          ),
        ),
      ),
    );
    await _triggerToast(tester);
    final cardRect = tester.getRect(find.descendant(of: anyToast, matching: find.byType(UNotice)));
    expect(cardRect.left, greaterThan(48));
    await tester.tapAt(Offset(32, cardRect.center.dy));
    expect(tappedAt, isNotNull);
  });

  testWidgets('toast stays on screen and does not overflow on very short windows', (tester) async {
    addTearDown(hideToast);
    await _pumpToastHost(
      tester,
      size: const Size(390, 180),
      home: Builder(
        builder: (context) => Align(
          alignment: Alignment.topCenter,
          child: UButton(
            onPressed: () => showToast(context, 'Long message ' * 12, detail: 'Detail ' * 12),
            label: const Text('go'),
          ),
        ),
      ),
    );
    await _triggerToast(tester);
    expect(tester.takeException(), isNull);
    final toastRect = tester.getRect(anyToast);
    expect(toastRect.top, greaterThanOrEqualTo(0));
    expect(toastRect.bottom, lessThanOrEqualTo(180));
  });

  testWidgets('floats above the buttons where it would be, wherever they are, and comes down once they are gone', (tester) async {
    addTearDown(hideToast);
    Future<Rect> open({required double bottom, bool button = true}) async {
      await _pumpToastHost(
        tester,
        home: Builder(
          builder: (context) => Stack(
            children: [
              Center(
                child: UButton(onPressed: () => showToast(context, 'Saved'), label: const Text('go')),
              ),
              if (button)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: bottom,
                  child: UKeepClear(child: SizedBox(key: const ValueKey('save'), height: 120)),
                ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      return find.byType(UToast).evaluate().isEmpty
          ? Rect.zero
          : tester.getRect(find.descendant(of: anyToast, matching: find.byType(UNotice)));
    }

    await open(bottom: 0);
    await _triggerToast(tester);
    final save = tester.getRect(find.byKey(const ValueKey('save')));
    expect(tester.getRect(find.descendant(of: anyToast, matching: find.byType(UNotice))).bottom, lessThanOrEqualTo(save.top - 8));
    // The page changes under the toast.
    final higher = await open(bottom: 60);
    expect(higher.bottom, lessThanOrEqualTo(844 - 180 - 8));
    final free = await open(bottom: 0, button: false);
    expect(free.bottom, closeTo(844 - 16, 1));
  });

  testWidgets('buttons of a page below the one in front do not lift it', (tester) async {
    addTearDown(hideToast);
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: AppTheme.light(),
        home: const Align(
          alignment: Alignment.bottomCenter,
          child: UKeepClear(child: SizedBox(width: 400, height: 200)),
        ),
      ),
    );
    unawaited(
      nav.currentState!.push<void>(
        PageRouteBuilder(
          pageBuilder: (context, _, _) => Center(
            child: UButton(onPressed: () => showToast(context, 'Saved'), label: const Text('go')),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _triggerToast(tester);
    final screen = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(tester.getRect(find.descendant(of: anyToast, matching: find.byType(UNotice))).bottom, closeTo(screen - 24, 1));
  });
}
