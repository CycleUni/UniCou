import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:unicou_app/core/routing/router.dart';

/// Every route's full path, depth first. Shell routes add no segment of their own.
Set<String> _pathsOf(List<RouteBase> routes, [String prefix = '']) {
  final out = <String>{};
  for (final r in routes) {
    switch (r) {
      case GoRoute(:final path, :final routes):
        final full = path.startsWith('/') ? path : '${prefix == '/' ? '' : prefix}/$path';
        out.add(full);
        out.addAll(_pathsOf(routes, full));
      case StatefulShellRoute(:final branches):
        for (final b in branches) {
          out.addAll(_pathsOf(b.routes, prefix));
        }
      default:
        out.addAll(_pathsOf(r.routes, prefix));
    }
  }
  return out;
}

/// The URL space is a public contract (deep links, push routes, share links, `docs`): moving where a route is
/// declared must not change it. Adding or removing a path must be a deliberate edit of this list.
const expectedPaths = <String>{
  '/',
  '/@:username',
  '/consent',
  '/courses',
  '/courses/:cid',
  '/courses/:cid/activities',
  '/courses/:cid/activities/:aid',
  '/courses/:cid/activities/:aid/answer-patterns',
  '/courses/:cid/activities/:aid/appeals',
  '/courses/:cid/activities/:aid/clusters',
  '/courses/:cid/activities/:aid/corrections',
  '/courses/:cid/activities/:aid/exam-stats',
  '/courses/:cid/activities/:aid/grading',
  '/courses/:cid/activities/:aid/item-analysis',
  '/courses/:cid/activities/:aid/monitor',
  '/courses/:cid/activities/:aid/review',
  '/courses/:cid/activities/:aid/seb',
  '/courses/:cid/activities/:aid/windows',
  '/courses/:cid/activities/import',
  '/courses/:cid/activities/new',
  '/courses/:cid/announcements',
  '/courses/:cid/announcements/:nid',
  '/courses/:cid/announcements/:nid/edit',
  '/courses/:cid/announcements/new',
  '/courses/:cid/assignments',
  '/courses/:cid/assignments/:hid',
  '/courses/:cid/assignments/:hid/edit',
  '/courses/:cid/assignments/:hid/feedback-first',
  '/courses/:cid/assignments/new',
  '/courses/:cid/attendance',
  '/courses/:cid/attendance/:atid',
  '/courses/:cid/attendance/:atid/code',
  '/courses/:cid/attendance/:atid/map',
  '/courses/:cid/attendance/check-in',
  '/courses/:cid/attendance/mine',
  '/courses/:cid/attendance/schedules',
  '/courses/:cid/attendance/summary',
  '/courses/:cid/discussions',
  '/courses/:cid/discussions/:did',
  '/courses/:cid/discussions/messages/:uid',
  '/courses/:cid/exam/:aid',
  '/courses/:cid/exams',
  '/courses/:cid/hub',
  '/courses/:cid/hub/activities',
  '/courses/:cid/hub/activities/:aid',
  '/courses/:cid/hub/grades',
  '/courses/:cid/hub/stats',
  '/courses/:cid/live',
  '/courses/:cid/live/:aid',
  '/courses/:cid/live/:aid/peer-projector',
  '/courses/:cid/live/:aid/projector',
  '/courses/:cid/live/feedback',
  '/courses/:cid/live/qa',
  '/courses/:cid/live/qa-projector',
  '/courses/:cid/live/remote',
  '/courses/:cid/live/slides',
  '/courses/:cid/live/slides/:sid',
  '/courses/:cid/roster',
  '/courses/:cid/roster/enrolment',
  '/courses/:cid/roster/groups',
  '/courses/:cid/settings/deleted',
  '/courses/:cid/roster/import',
  '/courses/:cid/roster/tas',
  '/courses/:cid/settings',
  '/courses/:cid/setup',
  '/courses/:cid/stats',
  '/courses/:cid/stats/alerts',
  '/courses/:cid/stats/attendance',
  '/courses/:cid/stats/class-report',
  '/courses/:cid/stats/early-warning',
  '/courses/:cid/stats/exports',
  '/courses/:cid/stats/gradebook',
  '/courses/archived',
  '/courses/join',
  '/exam-code',
  '/exam-ended',
  '/exam-session',
  '/help/teacher',
  '/teacher-invite',
  '/home',
  '/login',
  '/me',
  '/me/:section',
  '/notifications',
  '/questions',
  '/questions/:id',
  '/questions/:id/edit',
  '/questions/:id/practice',
  '/questions/import',
  '/seb/quit',
  '/guest',
  '/shared-questions',
  '/study',
  '/timetable',
};

void main() {
  test('the set of route paths is unchanged', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final paths = _pathsOf(c.read(routerProvider).configuration.routes);
    expect(paths.toList()..sort(), (expectedPaths.toList()..sort()), reason: 'actual:\n${(paths.toList()..sort()).join('\n')}');
  });
}
