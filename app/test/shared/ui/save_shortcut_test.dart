import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

void main() {
  Future<void> press(WidgetTester t, LogicalKeyboardKey mod) async {
    await t.sendKeyDownEvent(mod);
    await t.sendKeyDownEvent(LogicalKeyboardKey.keyS);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.keyS);
    await t.sendKeyUpEvent(LogicalKeyboardKey.keyS);
    await t.sendKeyUpEvent(mod);
    await t.pump();
  }

  testWidgets('saves once with nothing focused, not under a dialog, and not while saving is disabled', (t) async {
    var saves = 0;
    late BuildContext ctx;
    Widget page(VoidCallback? onSave) => MaterialApp(
      home: Builder(
        builder: (c) {
          ctx = c;
          return SaveShortcut(onSave: onSave, child: const SizedBox.expand());
        },
      ),
    );
    await t.pumpWidget(page(() => saves++));
    await press(t, LogicalKeyboardKey.controlLeft);
    expect(saves, 1);
    await t.sendKeyEvent(LogicalKeyboardKey.keyS);
    expect(saves, 1);

    showDialog<void>(context: ctx, builder: (_) => const SizedBox()).ignore();
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.controlLeft);
    expect(saves, 1);
    Navigator.of(ctx).pop();
    await t.pumpAndSettle();

    await t.pumpWidget(page(null));
    await press(t, LogicalKeyboardKey.controlLeft);
    expect(saves, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a page in a navigator of its own waits too while a dialog is over the whole App', (t) async {
    var saves = 0;
    final outer = GlobalKey<NavigatorState>();
    await t.pumpWidget(
      MaterialApp(
        navigatorKey: outer,
        home: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => SaveShortcut(onSave: () => saves++, child: const SizedBox.expand()),
          ),
        ),
      ),
    );
    showDialog<void>(context: outer.currentContext!, builder: (_) => const SizedBox()).ignore();
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.controlLeft);
    expect(saves, 0);
    outer.currentState!.pop();
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.controlLeft);
    expect(saves, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('a Mac uses Command', (t) async {
    var saves = 0;
    await t.pumpWidget(
      MaterialApp(
        home: SaveShortcut(onSave: () => saves++, child: const SizedBox.expand()),
      ),
    );
    await press(t, LogicalKeyboardKey.controlLeft);
    expect(saves, 0);
    await press(t, LogicalKeyboardKey.metaLeft);
    expect(saves, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
