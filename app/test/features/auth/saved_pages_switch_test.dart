import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/auth/auth_state.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/saved_pages.dart';
import '../home/home_fixtures.dart';
import '../timetable/timetable_test.dart' show withMeetings;

/// Someone else signed in on this browser: the App opened on the copy of the first account, and the server says who it is now.
void main() {
  Map<String, dynamic> course(String id, String title) => withMeetings(courseSummary(id, title), [meetingJson('m-$id', 1, 5, 6)]);
  Map<String, dynamic> club(String id, String title) => {...meetingJson(id, 1, 7, 7), 'title': title};
  Map<String, dynamic> home(String who) => homeJson(
    serverNow: mondayMorning.millisecondsSinceEpoch,
    todo: [todo('h-$who', title: '$who的作業', courseTitle: '$who的課')],
  );

  for (final location in ['/home', '/courses', '/timetable']) {
    testWidgets('$location: nothing of the first account shows under the second', (tester) async {
      await savePages(mondayMorning, home: home('甲'), courses: [course('c1', '甲的課')], classes: [club('p1', '甲的社團')]);
      final who = Completer<FakeResponse>();
      final pages = Completer<void>();
      Future<FakeResponse> later(Object body) async {
        await pages.future;
        return json(body);
      }

      final a = await signedInApi({
        ...courseRoutes(),
        'GET /me': (o) => who.future,
        'GET /me/home': (o) => later(home('乙')),
        'GET /courses': (o) => later({
          'results': [course('c2', '乙的課')],
        }),
        'GET /me/timetable': (o) => later({
          'entries': [club('p2', '乙的社團')],
          'has_history': false,
        }),
      });
      final c = await startOnCopy(tester, a, location: location, clock: () => mondayMorning, size: const Size(390, 1600));
      final first = find.textContaining('甲的');
      expect(first, findsWidgets);

      who.complete(json({...savedMe(), 'id': 'u2', 'display_name': '乙'}));
      var frames = 0;
      Future<void> look() async {
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          final auth = c.read(authStateProvider);
          if (auth is! SignedIn || auth.userId != 'u2') continue;
          frames++;
          expect(first, findsNothing, reason: 'frame $i');
        }
      }

      await look();
      expect(frames, greaterThan(0));
      expect(find.textContaining('乙的'), findsNothing, reason: 'not answered yet');
      pages.complete();
      await look();
      await tester.pumpAndSettle();
      expect(first, findsNothing);
      expect(find.textContaining('乙的'), findsWidgets);
    });
  }
}
