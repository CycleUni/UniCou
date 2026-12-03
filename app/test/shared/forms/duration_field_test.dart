import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/forms/duration_field.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/pump.dart';

void main() {
  final reported = <int?>[];

  Future<void> pump(WidgetTester tester, int? sec) async {
    reported.clear();
    await pumpApp(
      tester,
      Scaffold(
        // A fresh field per case.
        key: UniqueKey(),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              DurationField(id: 'd', label: '作答時間', valueSec: sec, onChanged: reported.add),
              const TextField(key: ValueKey('other')),
            ],
          ),
        ),
      ),
    );
  }

  Finder value() => find.byKey(const ValueKey('d-value'));
  String text(WidgetTester tester) =>
      tester.widget<TextField>(find.descendant(of: value(), matching: find.byType(TextField))).controller!.text;

  testWidgets('shows seconds as the largest whole unit; null is no limit', (tester) async {
    for (final (sec, n, unit) in [(90, '90', '秒'), (120, '2', '分鐘'), (7200, '2', '小時')]) {
      await pump(tester, sec);
      expect(text(tester), n);
      expect(find.text(unit), findsOneWidget);
    }
    await pump(tester, null);
    expect(value(), findsNothing);
    expect(find.text('不限時'), findsOneWidget);
  });

  testWidgets('the arrows and the ↑ / ↓ keys step the number; 1 is the floor', (tester) async {
    await pump(tester, 120);
    await tester.tap(find.byKey(const ValueKey('d-up')));
    await tester.pump();
    expect(reported.last, 180);
    await tester.tap(value());
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(reported.last, 240);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(text(tester), '1');
    expect(reported.last, 60);
    expect(
      tester.widget<UTappable>(find.descendant(of: find.byKey(const ValueKey('d-down')), matching: find.byType(UTappable))).onTap,
      isNull,
    );
  });

  testWidgets('typing: valid numbers report; too long or empty shows an error and is put back on leaving', (tester) async {
    await pump(tester, 300);
    await tester.enterText(value(), '45');
    await tester.pump();
    expect(reported.last, 45 * 60);
    reported.clear();
    await tester.enterText(value(), '200');
    await tester.pump();
    expect(find.text('最長 3 小時'), findsOneWidget);
    expect(reported, isEmpty);
    await tester.enterText(value(), '');
    await tester.pump();
    expect(find.text('請輸入 1 以上的整數'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('other')));
    await tester.pump();
    expect(text(tester), '45');
    expect(find.text('請輸入 1 以上的整數'), findsNothing);
  });

  testWidgets('units: from no limit to minutes, to hours (capped at 3), back to no limit', (tester) async {
    await pump(tester, null);
    await tester.tap(find.byKey(const ValueKey('d-unit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分鐘').last);
    await tester.pumpAndSettle();
    expect(reported.last, 60);
    await tester.enterText(value(), '5');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('d-unit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('小時').last);
    await tester.pumpAndSettle();
    expect(text(tester), '3');
    expect(reported.last, 3 * 3600);
    await tester.tap(find.byKey(const ValueKey('d-unit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不限時').last);
    await tester.pumpAndSettle();
    expect(reported.last, isNull);
  });
}
