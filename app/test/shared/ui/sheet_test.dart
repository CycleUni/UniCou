import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/shared/ui/ui.dart';

void main() {
  testWidgets('a SafeArea in sheet content does not add the status bar height above it', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 160, bottom: 100);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => UButton(
            onPressed: () => showUSheet<void>(
              context: context,
              builder: (_) => const SafeArea(child: Text('sheet body', key: ValueKey('body'))),
            ),
            label: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final sheetTop = tester.getTopLeft(find.byType(CustomPaint).last).dy;
    final bodyTop = tester.getTopLeft(find.byKey(const ValueKey('body'))).dy;
    // Torn edge plus a small gap, not 160 (the status bar inset in physical pixels / dpr).
    expect(bodyTop - sheetTop, lessThan(30));
  });
}
