// The head of the exam pages: 「考試」 says nothing above the exam's own name, so it is not shown, but the page keeps it as
// its name (browser tab, screen reader) in every state.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/features/seb/seb_gate.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';
import '../../helpers/page_name.dart';
import 'exam_answer_test.dart' show liveExam, studentApi, tapKey;
import 'exam_entry_test.dart' show entryJson;

const _path = 'GET /activities/q1/exam-entry';
const _back = ValueKey('exam-back');
final _shown = find.text('考試');

Map<String, Object?> _sebStatus({required bool satisfied, bool openBook = false}) => {
  'mode': 'required',
  'required': true,
  'exempt': false,
  'satisfied': satisfied,
  'methods': {'seb': true, 'take_a_test': false},
  'open_book': openBook,
};

Future<void> _open(WidgetTester tester, FakeApi api, {String location = '/courses/c1/exam/q1'}) async {
  await bootApp(tester, api, location: location, settle: false, size: const Size(600, 1800));
  await connectLive(tester, api, activities: [liveExam()]);
  await tester.pumpAndSettle();
}

Future<void> _done(WidgetTester tester) => tester.pumpWidget(const SizedBox());

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('entry page and paper: the exam names itself once, in the head joining the bar of the paper', (tester) async {
    final semantics = tester.ensureSemantics();
    final api = await studentApi({_path: (o) async => json(entryJson())});
    await _open(tester, api);
    expect(_shown, findsNothing);
    expect(find.text('期中考'), findsOneWidget);
    expectNamedNotShown(tester, '考試');
    final back = tester.getRect(find.byKey(_back));
    expect(back.width, greaterThanOrEqualTo(44));
    expect(headHeight(tester), UTopBar.height);

    await tapKey(tester, 'exam-entry-start');
    expect(_shown, findsNothing);
    expect(find.text('期中考'), findsOneWidget);
    expectNamedNotShown(tester, '考試');
    // One bar: the way back stands in it, left of the exam's name, and nothing is above it.
    final bar = find.byKey(const ValueKey('exam-answer-bar'));
    expect(find.descendant(of: bar, matching: find.byKey(_back)), findsOneWidget);
    expect(find.byKey(_back), findsOneWidget);
    expect(tester.getTopLeft(bar).dy, lessThan(4));
    expect(tester.getRect(find.byKey(_back)).left, back.left);
    expect(tester.getRect(find.byKey(_back)).right, lessThanOrEqualTo(tester.getRect(find.text('期中考')).left));
    await tester.tap(find.byKey(_back));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('exam-page')), findsNothing);
    await _done(tester);
    semantics.dispose();
  });

  testWidgets('back leaves the exam', (tester) async {
    final api = await studentApi({_path: (o) async => json(entryJson())});
    final c = await bootApp(tester, api, location: '/courses/c1/exam/q1', settle: false, size: const Size(600, 1800));
    await connectLive(tester, api, activities: [liveExam()]);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_back));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses/c1/live');
    await _done(tester);
  });

  testWidgets('loading, an error and "open in SEB" keep the same head and name', (tester) async {
    final semantics = tester.ensureSemantics();
    final answer = Completer<FakeResponse>();
    final loading = await studentApi({_path: (o) => answer.future});
    await bootApp(tester, loading, location: '/courses/c1/exam/q1', settle: false, size: const Size(600, 1800));
    expect(find.byType(USpinner), findsWidgets);
    expect(_shown, findsNothing);
    expectNamedNotShown(tester, '考試');
    final back = tester.getRect(find.byKey(_back));

    answer.complete(FakeResponse.error(503, 'common.errUnavailable'));
    await pumpFrames(tester);
    expect(find.byKey(const ValueKey('exam-entry-error')), findsOneWidget);
    // Without a title in the head, the error itself says what could not be read.
    expect(tester.widget<Text>(_shown).key, const ValueKey('error-subject'));
    expectNamedNotShown(tester, '考試');
    expect(tester.getRect(find.byKey(_back)), back);
    await _done(tester);

    await tester.runAsync(preloadSebGateParts);
    final locked = await studentApi({'GET /activities/q1/seb/status': (o) async => json(_sebStatus(satisfied: false))});
    await bootApp(tester, locked, location: '/courses/c1/exam/q1', settle: false, size: const Size(600, 1800));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('seb-required')), findsOneWidget);
    expect(_shown, findsNothing);
    expectNamedNotShown(tester, '考試');
    expect(tester.getRect(find.byKey(_back)), back);
    await _done(tester);
    semantics.dispose();
  });

  for (final (name, path) in [('the course', 'GET /courses/c1'), ('the paper', 'GET /activities/q1')]) {
    testWidgets('$name cannot be read: the error says it is the exam', (tester) async {
      final api = await studentApi({
        _path: (o) async => json(entryJson(state: 'started')),
        path: (o) async => FakeResponse.error(503, 'common.errUnavailable'),
      });
      await bootApp(tester, api, location: '/courses/c1/exam/q1', settle: false, size: const Size(600, 1800));
      if (name == 'the paper') await connectLive(tester, api, activities: [liveExam()]);
      await pumpFrames(tester, 40);
      expect(tester.widget<Text>(_shown).key, const ValueKey('error-subject'));
      await _done(tester);
    });
  }

  testWidgets('a single activity: no 「題目」 above its own title', (tester) async {
    final semantics = tester.ensureSemantics();
    final api = await studentApi({_path: (o) async => json(entryJson())});
    await _open(tester, api, location: '/courses/c1/activities/q1');
    expect(find.text('期中考'), findsOneWidget);
    expectNamedNotShown(tester, '題目');
    await _done(tester);
    semantics.dispose();
  });

  for (final openBook in [false, true]) {
    testWidgets('exam-only session, ${openBook ? 'open' : 'closed'} book: a head only for its button', (tester) async {
      final semantics = tester.ensureSemantics();
      final api = await studentApi({
        _path: (o) async => json(entryJson()),
        'GET /activities/q1/seb/status': (o) async => json(_sebStatus(satisfied: true, openBook: openBook)),
        'GET /me': (o) async => json({
          ...meJson(id: 's1', role: 'student'),
          'exam_session': {'activity_id': 'q1', 'course_id': 'c1', 'ends_at': DateTime.now().millisecondsSinceEpoch + 3600000},
        }),
      });
      await _open(tester, api, location: '/exam-session');
      expect(_shown, findsNothing);
      expect(find.text('期中考'), findsOneWidget);
      expectNamedNotShown(tester, '考試');
      expect(find.byKey(const ValueKey('seb-materials')), openBook ? findsOneWidget : findsNothing);
      expect(headHeight(tester), openBook ? UTopBar.height : lessThan(4));
      await _done(tester);
      semantics.dispose();
    });
  }
}
