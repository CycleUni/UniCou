import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'assignments_test.dart' show hwJson, subJson, future;

Finder key(String k) => find.byKey(ValueKey(k));

Map<String, Object?> event(String id, String op, {Map<String, Object?>? item, int rev = 3, String? author}) => {
  'course_id': 'c1',
  'id': id,
  'op': op,
  'rev': rev,
  'updated_at': 5,
  'title': '標題',
  'author_id': ?author,
  'item': ?item,
};

Future<FakeApi> student(WidgetTester tester) async {
  final api = await signedInApi({
    ...courseRoutes(detail: courseDetail(role: 'student')),
    ...liveTicketRoutes(),
    'GET /courses/c1/assignments': (o) async => json({
      'results': [hwJson('h1', staff: false)],
      'next_cursor': null,
    }),
    'GET /courses/c1/badges': (o) async => json({'announcements': 0, 'assignments': 1, 'discussions': 0}),
  }, me: meJson(id: 's1', role: 'student', name: '小明'));
  await bootApp(tester, api, location: '/courses/c1/assignments');
  await connectLive(tester, api);
  return api;
}

Future<FakeApi> staff(WidgetTester tester) async {
  final api = await signedInApi({
    ...courseRoutes(),
    ...liveTicketRoutes(),
    'GET /courses/c1/assignments': (o) async => json({
      'results': [hwJson('h1')],
      'next_cursor': null,
    }),
    'GET /assignments/h1/submissions': (o) async => json({
      'results': [subJson('u1', 1, fileId: 'f9', gradedAt: null), subJson('u2', 2)],
      'next_cursor': null,
    }),
  });
  await bootApp(tester, api, location: '/courses/c1/assignments', size: const Size(1280, 900));
  await connectLive(tester, api);
  return api;
}

void main() {
  testWidgets('student: a new assignment is a chip, not a list move; the chip adds it; no read at all', (tester) async {
    final api = await student(tester);
    final new2 = hwJson('h2', title: '期末報告', staff: false, due: future - 1000);
    api.live.last.push('assignment.changed', data: event('h2', 'create', item: new2..remove('my_submission'), rev: 1));
    await tester.pumpAndSettle();
    expect(key('new-content-chip'), findsOneWidget);
    expect(find.text('期末報告'), findsNothing);
    await tester.tap(key('new-content-chip'));
    await tester.pumpAndSettle();
    expect(key('hw-h2'), findsOneWidget);
    expect(key('new-content-chip'), findsNothing);
    expect(api.calls('GET', '/courses/c1/assignments'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('student: an edit changes the row in place; a delete removes it; neither reads', (tester) async {
    final api = await student(tester);
    expect(find.text('作業一'), findsOneWidget);
    api.live.last.push(
      'assignment.changed',
      data: event('h1', 'update', item: hwJson('h1', title: '作業一（改）', staff: false, rev: 5)..remove('my_submission'), rev: 5),
    );
    await tester.pumpAndSettle();
    expect(find.text('作業一（改）'), findsOneWidget);
    api.live.last.push('assignment.changed', data: event('h1', 'delete'));
    await tester.pumpAndSettle();
    expect(key('hw-h1'), findsNothing);
    expect(api.calls('GET', '/courses/c1/assignments'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a course.changed hint for assignments reads the list once; an unknown scope or another one does not', (tester) async {
    final api = await student(tester);
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'from_the_future'});
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'roster'});
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/assignments'), hasLength(1));
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'assignments', 'id': 'h1'});
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/assignments'), hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('student: the tab badge goes up on a new assignment with no read, and is read once when one is deleted', (tester) async {
    final api = await student(tester);
    final reads = api.calls('GET', '/courses/c1/badges').length;
    api.live.last.push(
      'assignment.changed',
      data: event('h2', 'create', item: hwJson('h2', staff: false)..remove('my_submission'), rev: 1),
    );
    await tester.pumpAndSettle();
    expect(find.descendant(of: key('nav-badge-作業'), matching: find.text('2')), findsOneWidget); // was 1
    expect(api.calls('GET', '/courses/c1/badges'), hasLength(reads));
    api.live.last.push('assignment.changed', data: event('h2', 'delete'));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/courses/c1/badges'), hasLength(reads + 1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('staff: a hand-in and another teacher\'s grade update the rows in place, with the counts, and no read', (tester) async {
    final api = await staff(tester);
    await tester.tap(key('hw-h1'));
    await tester.pumpAndSettle();
    expect(find.text('已繳 1 / 2 人 · 已評分 0 / 1 份'), findsOneWidget);
    expect(find.descendant(of: key('sub-u2'), matching: find.text('未繳交')), findsOneWidget);
    api.live.last.push(
      'submission.changed',
      data: {
        'course_id': 'c1',
        'id': 'h1',
        'op': 'submit',
        'updated_at': 5,
        'rows': [
          {'user_id': 'u2', 'submitted': true, 'submitted_at': 77, 'version': 1},
        ],
      },
    );
    await tester.pumpAndSettle();
    expect(find.text('已繳 2 / 2 人 · 已評分 0 / 2 份'), findsOneWidget);
    expect(find.descendant(of: key('sub-u2'), matching: find.text('未繳交')), findsNothing);
    expect(key('sub-stale-u2'), findsOneWidget); // its files are not known until the list is read again
    expect(key('sub-download-u2'), findsNothing);
    api.live.last.push(
      'submission.changed',
      data: {
        'course_id': 'c1',
        'id': 'h1',
        'op': 'grade',
        'updated_at': 6,
        'rows': [
          {'user_id': 'u1', 'submitted': true, 'score': null, 'feedback': '很好', 'graded_at': 60},
        ],
      },
    );
    await tester.pumpAndSettle();
    expect(find.descendant(of: key('sub-u1'), matching: find.textContaining('很好')), findsOneWidget);
    expect(api.calls('GET', '/assignments/h1/submissions'), hasLength(1));
    // The reload button reads the list.
    await tester.tap(key('sub-stale-u2'));
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/assignments/h1/submissions'), hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('staff: a submissions hint reads the list once', (tester) async {
    final api = await staff(tester);
    await tester.tap(key('hw-h1'));
    await tester.pumpAndSettle();
    api.live.last.push('course.changed', data: {'course_id': 'c1', 'scope': 'submissions', 'id': 'h1'});
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/assignments/h1/submissions'), hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the editor open on an assignment someone else saved: a notice, and the save still sends the revision it opened on', (
    tester,
  ) async {
    final patches = <Map<String, dynamic>>[];
    final api = await signedInApi({
      ...courseRoutes(),
      ...liveTicketRoutes(),
      'GET /courses/c1/assignments': (o) async => json({
        'results': [hwJson('h1')],
        'next_cursor': null,
      }),
      'PATCH /assignments/h1': (o) async {
        patches.add(bodyOf(o));
        return patches.length == 1 ? FakeResponse.error(409, 'common.errConflict') : json(hwJson('h1', rev: 6));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/assignments/h1/edit');
    await connectLive(tester, api);
    expect(key('hw-edited-elsewhere'), findsNothing);
    api.live.last.push(
      'assignment.changed',
      data: event('h1', 'update', item: hwJson('h1', title: '別人改的', rev: 5), rev: 5),
    );
    await tester.pumpAndSettle();
    expect(key('hw-edited-elsewhere'), findsOneWidget);
    await tester.ensureVisible(key('hw-save'));
    await tester.tap(key('hw-save'));
    await tester.pumpAndSettle();
    expect(patches.single['rev'], 2); // the server answers 409 instead of being overwritten without notice
    await tester.pumpWidget(const SizedBox());
  });
}
