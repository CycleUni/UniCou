import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/shared/ui/dialog.dart';

void main() {
  for (final (name, theme) in [('light', AppTheme.light()), ('dark', AppTheme.dark())]) {
    testWidgets('a dialog darkens the page behind it, $name', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      showUDialog<void>(context: context, builder: (_) => const SizedBox()).ignore();
      await tester.pumpAndSettle();
      final barrier = tester.widgetList<ModalBarrier>(find.byType(ModalBarrier)).last.color!;
      final paper = theme.scaffoldBackgroundColor;
      expect(Color.alphaBlend(barrier, paper).computeLuminance(), lessThan(paper.computeLuminance()));
    });
  }

  // The pages inside the course frame have no Scaffold: on iOS and macOS two of them were drawn through each other.
  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets('a page without a ground of its own hides the one it slides over, $platform', (tester) async {
      final theme = AppTheme.light().copyWith(platform: platform);
      await tester.pumpWidget(MaterialApp(theme: theme, home: const SizedBox()));
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(MaterialPageRoute<void>(builder: (_) => const Text('bare page'))).ignore();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final ground = find.ancestor(
        of: find.text('bare page'),
        matching: find.byWidgetPredicate((w) => w is ColoredBox && w.color == theme.scaffoldBackgroundColor),
      );
      expect(ground, findsOneWidget);
      expect(tester.getTopLeft(ground).dx, greaterThan(0), reason: 'it moves with the page');
      await tester.pumpAndSettle();
    });
  }
}
