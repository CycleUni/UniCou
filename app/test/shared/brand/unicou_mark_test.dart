import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/shared/brand/unicou_mark.dart';

Widget _host(Widget child, {bool dark = false}) => MaterialApp(
  theme: dark ? AppTheme.dark() : AppTheme.light(),
  home: Scaffold(body: Center(child: child)),
);

UniCouMarkPainter _painter(WidgetTester t) =>
    t.widget<CustomPaint>(find.descendant(of: find.byType(UniCouMark), matching: find.byType(CustomPaint))).painter! as UniCouMarkPainter;

void main() {
  testWidgets('mark paints at the requested size with light theme colours', (t) async {
    await t.pumpWidget(_host(const UniCouMark(size: 72)));
    expect(t.getSize(find.byType(UniCouMark)), const Size(72, 72));
    expect(_painter(t).bodyColor, const Color(0xFF264A7A));
    expect(_painter(t).spineColor, BrandColors.brickDeep);
    expect(t.takeException(), isNull);
  });

  testWidgets('mark paints in the dark theme with the light spine', (t) async {
    await t.pumpWidget(_host(const UniCouMark(), dark: true));
    expect(t.getSize(find.byType(UniCouMark)), const Size(48, 48));
    expect(_painter(t).spineColor, BrandColors.brickLight);
    expect(_painter(t).bodyColor, const Color(0xFFEDE8DE));
    expect(t.takeException(), isNull);
  });

  testWidgets('explicit colours win', (t) async {
    await t.pumpWidget(_host(const UniCouMark(bodyColor: Colors.black, spineColor: Colors.red)));
    expect(_painter(t).bodyColor, Colors.black);
    expect(_painter(t).spineColor, Colors.red);
  });

  testWidgets('logo shows the word and is announced as UniCou', (t) async {
    final handle = t.ensureSemantics();
    await t.pumpWidget(_host(const UniCouLogo()));
    expect(find.byKey(const ValueKey('unicou-word')), findsOneWidget);
    // Drawn, not typed: no font can change the brand.
    expect(find.descendant(of: find.byType(UniCouLogo), matching: find.byType(Text)), findsNothing);
    expect(find.byType(UniCouMark), findsOneWidget);
    expect(find.bySemanticsLabel('UniCou'), findsOneWidget);
    handle.dispose();
  });
}
