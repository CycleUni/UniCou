import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/shared/ui/ui.dart';

const _cancel = ValueKey('cancel');
const _save = ValueKey('save');

void main() {
  Future<List<String>> open(WidgetTester tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 780);
    addTearDown(tester.view.reset);
    final pressed = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );
    showUDialog<void>(
      context: tester.element(find.byType(SizedBox).first),
      builder: (_) => UDialog(
        title: const Text('編輯課程'),
        titleAction: UIconButton(
          key: const ValueKey('delete'),
          tooltip: '刪除',
          icon: AppIcons.trash2,
          onPressed: () => pressed.add('delete'),
        ),
        scrollable: true,
        content: const SizedBox(height: 900, width: 420),
        actions: [
          UButton.quiet(key: _cancel, onPressed: () => pressed.add('cancel'), label: const Text('取消')),
          UButton(key: _save, onPressed: () => pressed.add('save'), label: const Text('儲存')),
        ],
      ),
    ).ignore();
    await tester.pumpAndSettle();
    return pressed;
  }

  testWidgets('actions are stacked, and side by side while the keyboard is open', (tester) async {
    await open(tester);
    expect(tester.getRect(find.byKey(_save)).bottom, lessThan(tester.getRect(find.byKey(_cancel)).top));
    expect(tester.getSize(find.byKey(_save)).width, tester.getSize(find.byKey(_cancel)).width);
    tester.view.viewInsets = const FakeViewPadding(bottom: 330);
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.byKey(_save)).dy, tester.getCenter(find.byKey(_cancel)).dy);
    expect(tester.getRect(find.byKey(_cancel)).right, lessThan(tester.getRect(find.byKey(_save)).left));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tap that closes the keyboard still presses the button it began on', (tester) async {
    final pressed = await open(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 330);
    await tester.pumpAndSettle();
    final finger = await tester.startGesture(tester.getCenter(find.byKey(_save)));
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();
    await finger.up();
    await tester.pumpAndSettle();
    expect(pressed, ['save']);
  });

  testWidgets('the button of the title is away from the actions; a line shows that content is above', (tester) async {
    final pressed = await open(tester);
    final delete = find.byKey(const ValueKey('delete'));
    expect(tester.getCenter(delete).dy, closeTo(tester.getCenter(find.text('編輯課程')).dy, 2));
    await tester.tap(delete);
    expect(pressed, ['delete']);
    Color line() => tester
        .widgetList<DecoratedBox>(find.ancestor(of: find.byType(SingleChildScrollView), matching: find.byType(DecoratedBox)))
        .map((b) => b.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.border)
        .whereType<Border>()
        .firstWhere((b) => b.bottom == BorderSide.none)
        .top
        .color;
    expect(line(), Colors.transparent);
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(line(), isNot(Colors.transparent));
  });
}
