import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/legal/document_body.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/pump.dart';

void main() {
  final bar = find.byKey(const ValueKey('document-loading'));

  testWidgets('a bar over the page while it loads: its progress when known, a sweep when not', (tester) async {
    await pumpApp(tester, const DocumentBody(loading: true, progress: 0.4, child: SizedBox.expand()));
    expect(tester.widget<UProgressBar>(bar).value, 0.4);

    await pumpApp(tester, const DocumentBody(loading: true, child: SizedBox.expand()), settle: false);
    expect(tester.widget<UProgressBar>(bar).value, isNull);
  });

  testWidgets('no bar once the page has loaded', (tester) async {
    await pumpApp(tester, const DocumentBody(loading: false, progress: 1, child: SizedBox.expand()));
    expect(bar, findsNothing);
  });
}
