import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/shared/ui/ui.dart';

/// The page in front is called [name] although it does not show it: the browser tab says it, a screen reader finds it
/// once as a heading, and it is not drawn in the head.
void expectNamedNotShown(WidgetTester tester, String name) {
  expect(find.descendant(of: find.byType(UTopBar), matching: find.text(name)), findsNothing);
  expect(UDocumentTitle.current, '$name · UniCou');
  final headings = find.semantics.byPredicate((n) => n.flagsCollection.isHeader && n.label == name).evaluate();
  expect(headings, hasLength(1));
}

/// The height of the head of the page in front.
double headHeight(WidgetTester tester) => tester.getSize(find.byType(UTopBar).last).height;
