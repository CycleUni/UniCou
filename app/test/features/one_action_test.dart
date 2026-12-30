import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/empty_view.dart';

import '../helpers/course_fixtures.dart';
import '../helpers/fake_api.dart';

/// An empty view offers what to do next; the tools above it do not offer the same again, and a page of two panes has one
/// illustration, not a second one asking to pick from nothing.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Map<String, Object?> empty() => {'results': <Object>[], 'next_cursor': null, 'unread_count': 0};

  for (final size in const [Size(390, 844), Size(1920, 1080)]) {
    for (final (page, path, offered, gone, stays) in const [
      ('assignments', '/courses/c1/assignments', 'hw-empty-new', 'hw-new', null),
      ('announcements', '/courses/c1/announcements', 'ann-empty-new', 'ann-new', null),
      ('discussions', '/courses/c1/discussions', 'disc-empty-new', 'disc-new', null),
      ('attendance', '/courses/c1/attendance', 'attendance-empty-start', 'start-attendance', 'attendance-summary'),
      ('activities', '/courses/c1/activities', 'activities-empty-new', 'new-activity', 'bank-search'),
      ('schedules', '/courses/c1/attendance/schedules', 'schedules-empty-new', 'new-schedule', null),
      ('groups', '/courses/c1/roster/groups', 'groups-empty-add', 'add-group', 'auto-group'),
      ('roster', '/courses/c1/roster', 'roster-empty-add', 'add-member', 'roster-more'),
    ]) {
      testWidgets('$page, empty (${size.width.toInt()}): one button to start with', (tester) async {
        final api = await signedInApi({
          ...courseRoutes(),
          for (final list in ['assignments', 'announcements', 'discussions', 'attendance', 'activities', 'members'])
            'GET /courses/c1/$list': (o) async => json(empty()),
          'GET /courses/c1/attendance-schedules': (o) async => json({'results': <Object>[]}),
          'GET /courses/c1/folders': (o) async => json({'results': <Object>[]}),
          'GET /courses/c1/groups': (o) async => json({'groups': <Object>[], 'ungrouped': <Object>[]}),
        });
        await bootApp(tester, api, location: path, size: size);
        expect(find.byKey(ValueKey(offered)).hitTestable(), findsOneWidget);
        expect(find.byKey(ValueKey(gone)), findsNothing);
        if (stays != null) expect(find.byKey(ValueKey(stays)), findsOneWidget);
        expect(find.byType(EmptyView), findsOneWidget);
        // No two buttons on the screen say the same.
        final labels = [
          for (final e in find.descendant(of: find.byType(UButton), matching: find.byType(Text)).hitTestable().evaluate())
            (e.widget as Text).data,
        ];
        expect(labels.toSet().length, labels.length, reason: '$labels');
      });
    }
  }
}
