import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/shared/ui/ui.dart';

void main() {
  // The key map of a desktop app, then the one WidgetsApp uses in a browser: tests run on the VM, so it is laid out here.
  for (final (where, enter) in [('a desktop app', const ActivateIntent()), ('a browser', const ButtonActivateIntent())]) {
    testWidgets('Enter and Space press a focused button in $where', (tester) async {
      var presses = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          // In place of the app's own map: an Enter nobody took would go on to that one, and press after all.
          shortcuts: {
            const SingleActivator(LogicalKeyboardKey.enter): enter,
            const SingleActivator(LogicalKeyboardKey.space): const ActivateIntent(),
          },
          home: Center(
            child: UButton(autofocus: true, onPressed: () => presses++, label: const Text('Go')),
          ),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(presses, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(presses, 2);
    });
  }
}
