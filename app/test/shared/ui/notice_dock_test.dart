import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/shared/ui/ui.dart';

const _card = ValueKey('card');
const _page = ValueKey('page');

void main() {
  Future<void> show(WidgetTester tester, Size size, {bool notice = true, Widget page = const SizedBox.expand(key: _page)}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: UNoticeDock(
            notice: notice ? const UNotice(key: _card, message: Text('Changed')) : null,
            child: page,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('across the bottom of a phone, in the right-hand corner of a wider window, never over the page', (tester) async {
    for (final size in const [Size(390, 844), Size(1280, 900)]) {
      await show(tester, size);
      final card = tester.getRect(find.byKey(_card));
      final page = tester.getRect(find.byKey(_page));
      expect(card.top, greaterThanOrEqualTo(page.bottom), reason: '$size');
      expect(card.bottom, inInclusiveRange(size.height - 24, size.height), reason: '$size');
      expect(card.right, closeTo(size.width - (size.width < 600 ? 16 : 24), 1), reason: '$size');
      expect(card.width, size.width < 600 ? closeTo(358, 1) : lessThanOrEqualTo(UNoticeDock.cornerWidth), reason: '$size');
    }
  });

  testWidgets('the page keeps its state as the notice comes and goes, and gets the room back', (tester) async {
    const field = TextField(key: _page, expands: true, maxLines: null);
    await show(tester, const Size(390, 844), notice: false, page: field);
    await tester.enterText(find.byKey(_page), 'typed');
    await show(tester, const Size(390, 844), page: field);
    expect(find.text('typed'), findsOneWidget);
    await show(tester, const Size(390, 844), notice: false, page: field);
    expect(find.text('typed'), findsOneWidget);
    expect(tester.getRect(find.byKey(_page)).bottom, 844);
  });

  testWidgets('away while the keyboard is up', (tester) async {
    await show(tester, const Size(390, 844));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(find.byKey(_card), findsNothing);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.byKey(_card), findsOneWidget);
  });

  testWidgets('a toast floats above it', (tester) async {
    addTearDown(hideToast);
    await show(
      tester,
      const Size(1280, 900),
      page: Builder(
        builder: (context) => Center(
          child: UButton(onPressed: () => showToast(context, 'Saved'), label: const Text('go')),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final toast = tester.getRect(find.descendant(of: find.byType(UToast), matching: find.byType(UNotice)));
    expect(toast.bottom, lessThan(tester.getRect(find.byKey(_card)).top));
  });
}
