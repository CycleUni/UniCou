import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/shared/ui/ui.dart';

/// `find.byTooltip` for the UniCou controls (their tooltips are [UTooltip]s, which the stock finder does not
/// see): the control that carries [message].
Finder byUTooltip(String message) => find.byWidgetPredicate((w) => w is UTooltip && w.message == message);

/// Any toast on screen.
final anyToast = find.byType(UToast);
