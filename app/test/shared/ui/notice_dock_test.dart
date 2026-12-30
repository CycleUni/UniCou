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

  testWidgets('across the bottom of a phone, in the right-hand corner of a wider window, over a page of full height', (tester) async {
    for (final size in const [Size(390, 844), Size(1280, 900)]) {
      await show(tester, size);
      final card = tester.getRect(find.byKey(_card));
      final page = tester.getRect(find.byKey(_page));
      expect(page, Offset.zero & size, reason: '$size');
      expect(card.bottom, inInclusiveRange(size.height - 24, size.height), reason: '$size');
      expect(card.right, closeTo(size.width - (size.width < 600 ? 16 : 24), 1), reason: '$size');
      expect(card.width, size.width < 600 ? closeTo(358, 1) : lessThan(200), reason: '$size');
    }
  });

  testWidgets('a toast and a card in the corner end on the same line, no wider than their words need', (tester) async {
    await show(tester, const Size(900, 700));
    final card = tester.getRect(find.byKey(_card));
    final overlay = tester.element(find.byKey(_page));
    UToaster.of(overlay).show('Saved');
    await tester.pumpAndSettle();
    final toast = tester.getRect(find.descendant(of: find.byType(UToast), matching: find.byType(UNotice)));
    expect(toast.right, closeTo(card.right, 1));
    expect(toast.width, lessThan(200));
    await tester.pumpAndSettle(const Duration(seconds: 10));
  });

  testWidgets('the page is told how much of its bottom the card covers, and no more once it is gone', (tester) async {
    late double covered;
    final page = Builder(
      builder: (context) {
        covered = MediaQuery.paddingOf(context).bottom;
        return const SizedBox.expand(key: _page);
      },
    );
    for (final size in const [Size(390, 844), Size(1280, 900)]) {
      await show(tester, size, page: page);
      expect(size.height - covered, lessThan(tester.getRect(find.byKey(_card)).top), reason: '$size');
      expect(covered, lessThan(140), reason: '$size');
      await show(tester, size, notice: false, page: page);
      expect(covered, 0, reason: '$size');
    }
  });

  testWidgets('nothing is painted beside the card, and the page takes the clicks there', (tester) async {
    var taps = 0;
    await show(
      tester,
      const Size(1280, 900),
      page: GestureDetector(key: _page, behavior: HitTestBehavior.opaque, onTap: () => taps++, child: const SizedBox.expand()),
    );
    final card = tester.getRect(find.byKey(_card));
    await tester.tapAt(Offset(100, card.center.dy));
    await tester.tapAt(Offset(card.left - 8, card.center.dy));
    await tester.tapAt(Offset(card.center.dx, 896));
    expect(taps, 3);
    await tester.tapAt(card.center);
    expect(taps, 3);
    expect(
      find.ancestor(
        of: find.byKey(_card),
        matching: find.descendant(of: find.byType(UNoticeDock), matching: find.byType(ColoredBox)),
      ),
      findsNothing,
    );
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
