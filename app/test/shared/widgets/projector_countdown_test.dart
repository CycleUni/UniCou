import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/shared/widgets/projector_countdown.dart';

import '../../helpers/pump.dart';

Widget _cd(int leftMs) => Align(
  alignment: Alignment.topRight,
  child: ProjectorCountdown(endsAt: DateTime.now().millisecondsSinceEpoch + leftMs, offsetMs: 0, style: const TextStyle(fontSize: 30)),
);

Text _digits(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('countdown')));

void main() {
  testWidgets('calm above ten seconds: no icon, no bar', (tester) async {
    await pumpApp(tester, _cd(60000));
    expect(find.byKey(const ValueKey('countdown-bar')), findsNothing);
    expect(find.byKey(const ValueKey('countdown-urgent')), findsNothing);
    expect(_digits(tester).style!.fontWeight, FontWeight.w700);
  });

  testWidgets('last ten seconds: bolder, other color and, beyond color, a timer icon and a draining bar', (tester) async {
    await pumpApp(tester, _cd(8000));
    final calm = Theme.of(tester.element(find.byKey(const ValueKey('countdown')))).colorScheme.onSurface;
    expect(_digits(tester).style!.fontWeight, FontWeight.w800);
    expect(_digits(tester).style!.color, isNot(calm));
    expect(find.byKey(const ValueKey('countdown-bar')), findsOneWidget);
    expect(find.byIcon(AppIcons.timer), findsOneWidget);
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
  });

  testWidgets('last three seconds: 25 % larger, and a disabled-animations platform gets no transition', (tester) async {
    await pumpApp(tester, _cd(2000));
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1.25);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(home: _cd(2000)),
      ),
    );
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).duration, Duration.zero);
  });

  testWidgets('at zero it settles into one still state: icon and "time\'s up", no digits, no scale, no ticker', (tester) async {
    await pumpApp(tester, _cd(-500));
    expect(find.text('時間到'), findsOneWidget);
    expect(find.byIcon(AppIcons.timerOff), findsOneWidget);
    expect(find.byKey(const ValueKey('countdown-timeup')), findsOneWidget);
    expect(find.text('00:00'), findsNothing);
    expect(find.byKey(const ValueKey('countdown-bar')), findsNothing);
    expect(find.byType(AnimatedScale), findsNothing);
    final before = tester.getSize(find.byKey(const ValueKey('countdown-timeup')));
    await tester.pump(const Duration(seconds: 2));
    expect(tester.getSize(find.byKey(const ValueKey('countdown-timeup'))), before);
    expect(find.text('時間到'), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('the last second runs out into the same still state', (tester) async {
    await pumpApp(tester, _cd(600), settle: false);
    expect(find.text('時間到'), findsNothing);
    // The countdown reads the wall clock, which the test clock does not move: let it pass for real.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 700)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('時間到'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('時間到'), findsOneWidget);
  });
}
