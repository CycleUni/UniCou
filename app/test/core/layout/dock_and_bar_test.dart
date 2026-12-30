// A notice that docks above the phone's bottom bar (an app update, a site notice) moves the bar up once, not twice.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/adaptive_scaffold.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/shared/ui/ui.dart';

void main() {
  testWidgets('the bar stands above a notice docked under it', (tester) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1
      ..padding = const FakeViewPadding(bottom: 34)
      ..viewPadding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light().copyWith(platform: TargetPlatform.iOS),
        home: UNoticeDock(
          notice: const UNotice(key: ValueKey('card'), message: Text('Changed')),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: UNavBar(
              destinations: const [
                AdaptiveDestination(icon: AppIcons.house, label: 'a'),
                AdaptiveDestination(icon: AppIcons.users, label: 'b'),
              ],
              selectedIndex: 0,
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final capsule = tester.getRect(find.descendant(of: find.byType(UNavBar), matching: find.byType(DecoratedBox)).first);
    final card = tester.getRect(find.byKey(const ValueKey('card')));
    expect(capsule.bottom, lessThanOrEqualTo(card.top));
    expect(card.top - capsule.bottom, lessThan(32));
    expect(card.bottom, lessThanOrEqualTo(844 - 34));
  });
}
