import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/shared/widgets/countdown.dart';

import '../../helpers/pump.dart';

Widget _cd(int leftMs, {List<CountdownAnnouncement> announce = const []}) => Align(
  alignment: Alignment.topRight,
  child: Countdown(
    endsAt: DateTime.now().millisecondsSinceEpoch + leftMs,
    offsetMs: 0,
    style: const TextStyle(fontSize: 30),
    urgentWithin: const Duration(minutes: 5),
    urgentColor: const Color(0xFFB00020),
    urgentLabel: '時間快到了',
    semanticsLabel: (m, s) => '剩餘 $m 分 $s 秒',
    announcements: announce,
  ),
);

void main() {
  testWidgets('calm above five minutes: digits only, tabular figures', (tester) async {
    await pumpApp(tester, _cd(10 * 60 * 1000));
    // The icon and label keep their places while hidden, so the digits do not move when they appear.
    for (final f in [find.byKey(const ValueKey('countdown-urgent-icon')), find.text('時間快到了')]) {
      expect(f, findsOneWidget);
      final gate = find.ancestor(of: f, matching: find.byType(Visibility));
      expect(tester.widget<Visibility>(gate).visible, isFalse);
    }
    final style = tester.widget<Text>(find.byKey(const ValueKey('countdown'))).style!;
    expect(style.fontFeatures, contains(const FontFeature.tabularFigures()));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('last five minutes: colour plus an icon and words', (tester) async {
    await pumpApp(tester, _cd(4 * 60 * 1000 + 30 * 1000));
    expect(find.byIcon(AppIcons.circleAlert), findsOneWidget);
    expect(find.text('時間快到了'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('countdown'))).style!.color, const Color(0xFFB00020));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a screen reader reads the time left in words, not the digits', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpApp(tester, _cd(4 * 60 * 1000 + 30 * 1000 - 500));
    expect(find.bySemanticsLabel('剩餘 4 分 30 秒'), findsOneWidget);
    expect(find.bySemanticsLabel('04:30'), findsNothing);
    handle.dispose();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('announces each limit once as time passes it, never for a limit already behind on open', (tester) async {
    final spoken = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, (message) async {
      final m = message as Map<dynamic, dynamic>;
      if (m['type'] == 'announce') spoken.add((m['data'] as Map)['message'] as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(SystemChannels.accessibility, null));
    final notes = [
      const CountdownAnnouncement(Duration(minutes: 5), '剩餘 5 分鐘'),
      const CountdownAnnouncement(Duration(minutes: 1), '剩餘 1 分鐘'),
    ];
    // Opened just above 5 minutes left: the notice is spoken when the time reaches it (the clock is real, so wait for it;
    // far enough above that a busy machine does not open it behind the limit).
    await pumpApp(tester, _cd(5 * 60 * 1000 + 1500, announce: notes));
    expect(spoken, isEmpty);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1800)));
    await tester.pump(const Duration(seconds: 1));
    expect(spoken, ['剩餘 5 分鐘']);
    await tester.pump(const Duration(seconds: 10));
    expect(spoken, ['剩餘 5 分鐘']);
    await tester.pumpWidget(const SizedBox());
    // Opened with 3 minutes left: the 5-minute notice is stale and never spoken.
    spoken.clear();
    await pumpApp(tester, _cd(3 * 60 * 1000, announce: notes));
    await tester.pump(const Duration(seconds: 3));
    expect(spoken, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
