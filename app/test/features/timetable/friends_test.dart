import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/time/clock.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';

final mondayMorning = DateTime.utc(2026, 11, 23, 2, 30);
const friendId = '01900000-0000-7000-8000-0000000000f1';

void main() {
  testWidgets('pick a friend: their week shows read-only; back to me; back again uses the cache', (tester) async {
    var fetched = 0;
    final api = await signedInApi({
      ...courseRoutes(),
      'GET /me/timetable': (o) async => json({'periods': periodTable(), 'entries': <Object>[]}),
      'GET /me/friends': (o) async => json({
        'friends': [
          {'user_id': friendId, 'display_name': '林同學', 'since': 0},
        ],
        'incoming': <Object>[],
        'outgoing': <Object>[],
      }),
      'GET /me/friends/$friendId/timetable': (o) async => (
        fetched++,
        json({
          'user_id': friendId,
          'display_name': '林同學',
          'periods': periodTable(),
          'courses': [
            {
              'id': 'c9',
              'title': '資料庫管理系統',
              'owner_name': '鍾老師',
              'periods': periodTable(),
              'meetings': [meetingJson('m9', 1, 0, 1)],
            },
          ],
          'entries': [
            {...meetingJson('p9', 3, 4, 5), 'title': '社團', 'teacher': null},
          ],
        }),
      ).$2,
    });
    await bootApp(
      tester,
      api,
      location: '/timetable',
      size: const Size(1280, 900),
      extra: [clockProvider.overrideWithValue(() => mondayMorning)],
    );
    expect(find.byKey(const ValueKey('friends-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('timetable-add-personal')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('friend-chip-$friendId')));
    await tester.pumpAndSettle();
    expect(find.text('資料庫管理系統'), findsOneWidget);
    expect(find.text('社團'), findsOneWidget);
    // The friend being viewed stays full strength; everyone else (me included) steps back.
    double opacityOf(String chip) => tester.widget<AnimatedOpacity>(find.byKey(ValueKey('friend-chip-opacity-$chip'))).opacity;
    expect(opacityOf(friendId), 1);
    expect(opacityOf('me'), lessThan(1));
    // Read-only: no add button, a tap opens nothing.
    expect(find.byKey(const ValueKey('timetable-add-personal')), findsNothing);
    await tester.tap(find.text('資料庫管理系統'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('personal-entry-dialog')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('friend-chip-me')));
    await tester.pumpAndSettle();
    expect(find.text('資料庫管理系統'), findsNothing);
    // My own week: nobody is dimmed.
    expect(opacityOf('me'), 1);
    expect(opacityOf(friendId), 1);

    await tester.tap(find.byKey(const ValueKey('friend-chip-$friendId')));
    await tester.pumpAndSettle();
    expect(find.text('資料庫管理系統'), findsOneWidget);
    expect(fetched, 1);
  });
}
