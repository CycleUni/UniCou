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
  testWidgets('toast floats in the lower half, centred and within side margins', (tester) async {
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
}
