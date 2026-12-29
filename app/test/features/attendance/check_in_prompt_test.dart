import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';

Future<FakeApi> studentApi([Routes extra = const {}]) =>
    signedInApi({...attendanceRoutes(role: 'student'), ...extra}, me: meJson(id: 's1', role: 'student'));

Future<void> openLive(WidgetTester tester, FakeApi api, [List<Object> attendance = const []]) async {
  await bootApp(tester, api, location: '/courses/c1/live', settle: false);
  await connectLive(tester, api, attendance: attendance);
}

/// The dot on the "attendance" course tab (AdaptiveDestination.dot).
final attendanceDot = find.byWidgetPredicate((w) => w is UBadge && '${w.key}'.contains('nav-dot-'));

void main() {
  testWidgets('open sheet not signed: Live shows the prompt and the attendance tab a dot; the button goes to check-in', (tester) async {
    final api = await studentApi();
    await openLive(tester, api, [liveSheet()]);
    expect(find.byKey(const ValueKey('check-in-prompt')), findsOneWidget);
    expect(find.text('點名進行中，尚未簽到'), findsOneWidget);
    expect(attendanceDot, findsWidgets);
    await tester.tap(find.byKey(const ValueKey('go-check-in')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('checkin-a1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('already signed: no prompt, no dot', (tester) async {
    final api = await studentApi();
    await openLive(tester, api, [
      liveSheet(mine: {'status': 'on_time', 'checked_in_at': DateTime.now().millisecondsSinceEpoch, 'gps_flag': 'none'}),
    ]);
    expect(find.byKey(const ValueKey('check-in-prompt')), findsNothing);
    expect(attendanceDot, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('nothing open, or the sheet closes: no prompt, no dot', (tester) async {
    final api = await studentApi();
    await openLive(tester, api);
    expect(find.byKey(const ValueKey('check-in-prompt')), findsNothing);
    expect(attendanceDot, findsNothing);
    api.live.last.push(
      'snapshot',
      seq: 2,
      data: {
        'server_now': 0,
        'attendance': [liveSheet(phase: 'closed')],
        'activities': <Object>[],
      },
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('check-in-prompt')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('checking in clears the dot and the Live prompt without waiting for an event', (tester) async {
    final api = await studentApi({
      'POST /attendance/a1/check-in': (o) async =>
          json({'status': 'on_time', 'checked_in_at': DateTime.now().millisecondsSinceEpoch, 'gps_flag': 'none'}),
    });
    await openLive(tester, api, [liveSheet()]);
    await tester.tap(find.byKey(const ValueKey('go-check-in')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('check-in')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('check-in-result')), findsOneWidget);
    expect(attendanceDot, findsNothing);
    await tester.tap(find.byKey(const ValueKey('back-to-class')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('check-in-prompt')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
