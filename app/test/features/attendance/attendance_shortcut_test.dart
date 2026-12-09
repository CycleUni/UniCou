import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/attendance_fixtures.dart';
import '../../helpers/fake_api.dart';

Future<FakeApi> staffApi([Routes extra = const {}]) => signedInApi({
  ...attendanceRoutes(history: [sheetJson(id: 'old', records: 3)]),
  ...extra,
});

void main() {
  testWidgets('staff live tab: no sheet open → "start attendance" opens the same dialog without leaving Live', (tester) async {
    Map<String, dynamic>? created;
    final api = await staffApi({
      'POST /courses/c1/attendance': (o) async {
        created = bodyOf(o);
        return json(sheetJson(status: 'open'), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live', size: const Size(1280, 900), settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('attendance-running')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('live-start-attendance')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('create-attendance')));
    await tester.pumpAndSettle();
    expect(created, isNotNull);
    // Still on the Live tab; once the sheet opens the shortcut turns into the running banner.
    api.live.last.push('attendance.opened', seq: 2, data: liveSheet());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-start-attendance')), findsNothing);
    expect(find.byKey(const ValueKey('attendance-running')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('go-attendance')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('live-sheet')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('staff live tab: a sheet already open shows the banner at once', (tester) async {
    final api = await staffApi();
    await bootApp(tester, api, location: '/courses/c1/live', size: const Size(1280, 900), settle: false);
    await connectLive(tester, api, attendance: [liveSheet()]);
    expect(find.byKey(const ValueKey('attendance-running')), findsOneWidget);
    expect(find.text('點名進行中'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-start-attendance')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
