import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/shared/ui/ui.dart';

/// `find.byTooltip` for the UniCou controls (their tooltips are [UTooltip]s, which the stock finder does not
/// see): the control that carries [message].
Finder byUTooltip(String message) => find.byWidgetPredicate((w) => w is UTooltip && w.message == message);

/// Any toast on screen.
final anyToast = find.byType(UToast);

/// Whether the answer option keyed [option] (`option-0`) is the chosen one, as a screen reader is told.
bool isChosen(WidgetTester tester, String option) => tester
    .widgetList<Semantics>(find.descendant(of: find.byKey(ValueKey(option)), matching: find.byType(Semantics)))
    .any((s) => s.properties.checked ?? false);
