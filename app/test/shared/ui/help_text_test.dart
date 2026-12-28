import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/pump.dart';

void main() {
  final more = find.byKey(const ValueKey('help-more'));
  final less = find.byKey(const ValueKey('help-less'));
  final long = List.filled(40, 'explanation').join(' ');

  testWidgets('a long explanation shows two lines, all of it after a tap, and folds again', (tester) async {
    await pumpApp(tester, UPage(body: ListView(children: [UHelpText(long)])));
    final folded = tester.getSize(find.byType(UHelpText)).height;
    expect(tester.widget<Text>(find.text(long)).maxLines, 2);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(more, findsNothing);
    expect(tester.widget<Text>(find.text(long)).maxLines, isNull);
    expect(tester.getSize(find.byType(UHelpText)).height, greaterThan(folded));
    await tester.tap(less);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(UHelpText)).height, folded);
  });

  testWidgets('a short one is a plain text', (tester) async {
    await pumpApp(tester, UPage(body: ListView(children: const [UHelpText('Short.')])));
    expect(find.text('Short.'), findsOneWidget);
    expect(more, findsNothing);
  });

  testWidgets('screen readers get all of a folded one', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(tester, UPage(body: ListView(children: [UHelpText(long)])));
    expect(find.bySemanticsLabel(long), findsOneWidget);
    handle.dispose();
  });
}
