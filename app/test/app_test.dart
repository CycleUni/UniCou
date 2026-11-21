import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/app.dart';

void main() {
  testWidgets('app boots into the session splash', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: UniCouApp()));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}
