import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/ui_finders.dart';

const _notice = ValueKey('notice');

Future<void> _pump(WidgetTester tester, UNotice notice, {Size size = const Size(390, 844), double scale = 1, bool dark = false}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.dark() : AppTheme.light(),
      home: Scaffold(body: ListView(children: [notice])),
    ),
  );
}

void main() {
  testWidgets('a rounded card, inside the page margins at the top of a page', (tester) async {
    for (final (width, side) in [(390.0, 16.0), (900.0, 24.0)]) {
      await _pump(
        tester,
        const UNotice(key: _notice, atPageTop: true, message: Text('hello')),
        size: Size(width, 844),
      );
      final card = find.descendant(of: find.byKey(_notice), matching: find.byType(UObjectCard));
      expect((tester.getRect(card).left, tester.getRect(card).right), (side, width - side));
      final box = tester.widget<DecoratedBox>(find.descendant(of: card, matching: find.byType(DecoratedBox)).first);
      expect((box.decoration as BoxDecoration).borderRadius, BorderRadius.circular(AppRadius.object));
    }
  });

  testWidgets('the text opens it, the button closes it, and each says what it does', (tester) async {
    final done = <String>[];
    await _pump(
      tester,
      UNotice(
        icon: AppIcons.sparkles,
        message: const Text('changed'),
        detail: const Text('two things'),
        onTap: () => done.add('open'),
        tapLabel: 'changed, two things, show',
        onClose: () => done.add('close'),
        closeTooltip: 'Close it',
      ),
    );
    await tester.tap(find.text('two things'));
    await tester.tap(byUTooltip('Close it'));
    expect(done, ['open', 'close']);
    expect(find.bySemanticsLabel('changed, two things, show'), findsOneWidget);
  });

  testWidgets('a toast is the same card, read out in one piece, with its action', (tester) async {
    addTearDown(hideToast);
    var undone = false;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Center(
            child: UButton(
              onPressed: () => showToast(context, 'Restored', kind: UToastKind.success, actionLabel: 'Undo', onAction: () => undone = true),
              label: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.descendant(of: anyToast, matching: find.byType(UNotice)), findsOneWidget);
    expect(tester.getSemantics(find.text('Restored')), isSemantics(label: 'Restored', isLiveRegion: true));
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(undone, isTrue);
    expect(anyToast, findsNothing);
  });

  for (final dark in [false, true]) {
    testWidgets('every kind can be read and tapped, on a narrow phone and with large text too: ${dark ? 'dark' : 'light'}', (tester) async {
      for (final kind in UNoticeKind.values) {
        for (final (width, scale) in [(390.0, 1.0), (320.0, 1.0), (320.0, 2.0)]) {
          await _pump(
            tester,
            UNotice(
              kind: kind,
              atPageTop: true,
              message: const Text('The connection was lost and is not coming back'),
              actions: [
                UButton.quiet(onPressed: () {}, label: const Text('Later')),
                UButton.quiet(onPressed: () {}, label: const Text('Try again')),
              ],
            ),
            size: Size(width, 844),
            scale: scale,
            dark: dark,
          );
          expect(tester.takeException(), isNull, reason: '$kind $width x$scale');
          await expectLater(tester, meetsGuideline(textContrastGuideline), reason: '$kind $width x$scale');
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline), reason: '$kind $width x$scale');
        }
      }
    });
  }
}
