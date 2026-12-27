import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/shared/widgets/empty_view.dart';

Widget _host(Widget child, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? AppTheme.light(),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  for (final (kind, defaultIcon) in [
    (EmptyKind.empty, AppIcons.inbox),
    (EmptyKind.ended, AppIcons.check),
    (EmptyKind.notFound, AppIcons.searchX),
  ]) {
    testWidgets('$kind shows a 96x64 roll-book slip with its 20 px corner icon, no circle, excluded from semantics', (tester) async {
      for (final theme in [AppTheme.light(), AppTheme.dark(), AppTheme.projector()]) {
        await tester.pumpWidget(
          _host(
            EmptyView(kind: kind, message: '沒有內容', hint: '稍後再查看'),
            theme: theme,
          ),
        );
        final slip = find.descendant(of: find.byType(EmptyView), matching: find.byType(CustomPaint));
        expect(slip, findsOneWidget);
        expect(tester.getSize(slip), const Size(96, 64));

        final iconFinder = find.descendant(of: find.byType(EmptyView), matching: find.byIcon(defaultIcon));
        expect(iconFinder, findsOneWidget);
        expect(tester.widget<Icon>(iconFinder).size, 20);

        final circle = find.descendant(
          of: find.byType(EmptyView),
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).shape == BoxShape.circle,
          ),
        );
        expect(circle, findsNothing);
        expect(find.ancestor(of: slip, matching: find.byType(ExcludeSemantics)), findsWidgets);
        expect(tester.takeException(), isNull);
        expect(tester.getSemantics(find.text('沒有內容')).flagsCollection.isHeader, isTrue);
      }
    });
  }

  testWidgets('custom icon overrides the slip corner icon', (tester) async {
    await tester.pumpWidget(_host(const EmptyView(icon: AppIcons.graduationCap, message: '尚無課程')));
    expect(find.byIcon(AppIcons.graduationCap), findsOneWidget);
    expect(tester.widget<Icon>(find.byIcon(AppIcons.graduationCap)).size, 20);
  });

  for (final (kind, defaultIcon) in [(EmptyKind.noPermission, AppIcons.lock), (EmptyKind.error, AppIcons.circleAlert)]) {
    testWidgets('$kind keeps a plain icon without circle or roll-book slip', (tester) async {
      await tester.pumpWidget(_host(EmptyView(kind: kind, message: '無法檢視')));
      expect(find.descendant(of: find.byType(EmptyView), matching: find.byType(CustomPaint)), findsNothing);
      expect(find.byIcon(defaultIcon), findsOneWidget);
      final circle = find.descendant(
        of: find.byType(EmptyView),
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.decoration is BoxDecoration && (w.decoration! as BoxDecoration).shape == BoxShape.circle,
        ),
      );
      expect(circle, findsNothing);
      expect(find.ancestor(of: find.byIcon(defaultIcon), matching: find.byType(ExcludeSemantics)), findsWidgets);
      expect(tester.getSemantics(find.text('無法檢視')).flagsCollection.isHeader, isTrue);
    });
  }
}
