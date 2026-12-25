// Parts of exams and question sets (docs/02-SDD.md 22.96): the editor's round trip, and the headings wherever the questions stand.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/activities/item_sections.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../live/review_test.dart' show reviewJson;
import 'exam_answer_test.dart' show mine, studentApi;
import 'exam_builder_test.dart' show staffApi, tapKey, typeIn;
import 'exam_entry_test.dart' show entryJson;
import 'exam_fixtures.dart';
import 'exam_room_test.dart' show draftPause, keyed, leaveRoom, openRoom, roomLive;

const _one = '第一部分 基礎網路';
const _two = '第二部分 網路服務';

/// Two paragraphs with a blank line, as the teacher typed them.
const _paragraphs = '第一段\n第二行\n\n第二段';

int get _now => DateTime.now().millisecondsSinceEpoch;

Map<String, dynamic> _q(String id, String? section, {String? prompt}) => {
  ...examItem(id, type: 'text', prompt: prompt ?? '題 $id'),
  'section': ?section,
};

final _parts = [_q('a', _one, prompt: _paragraphs), _q('b', _one), _q('c', _one), _q('d', _two), _q('e', _two)];

Map<String, dynamic> _paper(List<Map<String, dynamic>> items, {int? pageSize, String status = 'open', String sub = 'in_progress'}) =>
    examJson(
      student: true,
      status: status,
      items: items,
      endsAt: _now + 600000,
      mySubmission: submissionJson(status: sub, submittedAt: sub == 'submitted' ? _now : null),
      exam: {'multi_scoring': 'all_or_nothing', 'page_size': pageSize},
    );

Future<FakeApi> _student(Map<String, dynamic> paper, {List<Map<String, Object?>> answers = const []}) => studentApi({
  'GET /activities/q1/exam-entry': (o) async => json(entryJson(state: 'started')),
  'GET /activities/q1/my-response': (o) async => json(mine(answers)),
}, exam: paper);

/// The headings on screen, from top to bottom.
List<String> _headings(WidgetTester tester) => [
  for (final e in find.descendant(of: find.byType(PartHeading), matching: find.byType(Text)).evaluate()) (e.widget as Text).data!,
];

bool _isHeader(WidgetTester tester, Finder f) => tester.getSemantics(f).flagsCollection.isHeader;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a heading stands above the first question of a part, and again where a page begins inside one', () {
    final items = [
      for (final s in [null, 'A', 'A', 'B', null, 'A']) ActivityItem(type: 'text', section: s),
    ];
    String? at(int i, {bool pageStart = false}) {
      final h = sectionHeadAt(items, i, pageStart: pageStart);
      return h == null ? null : '${h.title}${h.continued ? '…' : ''}';
    }

    expect([for (var i = 0; i < items.length; i++) at(i)], [null, 'A', null, 'B', null, 'A']);
    expect([for (var i = 0; i < items.length; i++) at(i, pageStart: true)], [null, 'A', 'A…', 'B', null, 'A']);
  });

  group('editor', () {
    Future<(FakeApi, List<Map<String, dynamic>>)> open(
      WidgetTester tester,
      List<Map<String, dynamic>> items, {
      String kind = 'exam',
      Size size = const Size(900, 1800),
    }) async {
      final sent = <Map<String, dynamic>>[];
      Map<String, dynamic> saved(List<Object?> items) => {...examJson(status: 'ready', items: items.cast()), 'kind': kind};
      final api = await staffApi({
        'GET /activities/q1': (o) async => json(saved(items)),
        'PUT /activities/q1': (o) async {
          sent.add(bodyOf(o));
          return json(saved(sent.last['items'] as List));
        },
      });
      await bootApp(tester, api, location: '/courses/c1/activities/q1', size: size);
      return (api, sent);
    }

    List<Object?> sections(Map<String, dynamic> body) => [
      for (final i in (body['items'] as List).cast<Map<String, dynamic>>())
        if (i.containsKey('section')) i['section'] else 'left out',
    ];

    testWidgets('begin a part, rename, add and delete questions, remove the heading: each question is sent with its part', (tester) async {
      final (_, sent) = await open(tester, [_q('a', null, prompt: _paragraphs), _q('b', null), _q('c', null)]);
      await tapKey(tester, 'act-save');
      expect(sections(sent.last), [null, null, null]);
      // Line breaks and blank lines go back as they were.
      expect(((sent.last['items'] as List).first as Map)['prompt'], _paragraphs);

      await tapKey(tester, 'section-start-1');
      // Without a heading it is not saved, and the field says so.
      await tapKey(tester, 'act-save');
      expect(sent, hasLength(1));
      expect(find.text('請輸入部分標題，不需要時請移除'), findsOneWidget);
      await typeIn(tester, 'section-title-1', ' $_one ');
      await tapKey(tester, 'act-save');
      expect(sections(sent.last), [null, _one, _one]);

      // What is added goes on with the last part.
      await tapKey(tester, 'item-add');
      await tester.ensureVisible(keyed('item3-act-type'));
      await tester.tap(find.descendant(of: keyed('item3-act-type'), matching: find.text('問答題')));
      await tester.pumpAndSettle();
      await typeIn(tester, 'item3-act-prompt', '新的題目');
      await typeIn(tester, 'item3-exam-points', '5');
      await tapKey(tester, 'section-start-2');
      await typeIn(tester, 'section-title-2', _two);
      await tapKey(tester, 'act-save');
      expect(sections(sent.last), [null, _one, _two, _two]);

      // The first question of a part goes, the heading stays with the rest.
      await tapKey(tester, 'item-del-2');
      expect(keyed('section-title-2'), findsOneWidget);
      await tapKey(tester, 'act-save');
      expect(sections(sent.last), [null, _one, _two]);

      // A removed heading leaves its questions to the part before.
      await tapKey(tester, 'section-remove-2');
      await tapKey(tester, 'act-save');
      expect(sections(sent.last), [null, _one, _one]);
      await tapKey(tester, 'section-remove-1');
      await tapKey(tester, 'act-save');
      expect(sections(sent.last), [null, null, null]);
    });

    testWidgets('two parts in a row with the same heading are not saved, also when the one between is deleted', (tester) async {
      const same = '和前一個部分的標題相同，兩個部分會合在一起。請改用不同的標題';
      final (_, sent) = await open(tester, [_q('a', _one), _q('b', _two), _q('c', _one)]);
      expect(find.text(same), findsNothing);
      await tapKey(tester, 'item-del-1');
      expect(find.text(same), findsOneWidget);
      await tapKey(tester, 'act-save');
      expect(sent, isEmpty);
      await typeIn(tester, 'section-title-1', _two);
      await tester.pumpAndSettle();
      expect(find.text(same), findsNothing);
      await tapKey(tester, 'act-save');
      expect(sections(sent.last), [_one, _two]);
    });

    testWidgets('a set has parts too; a single question has none', (tester) async {
      final (_, sent) = await open(tester, [_q('a', _one), _q('b', null)], kind: 'set');
      await tapKey(tester, 'act-save');
      expect(sections(sent.last), [_one, null]);
      await leaveRoom(tester);

      final (_, one) = await open(tester, [_q('a', null)], kind: 'question');
      expect(keyed('section-start-0'), findsNothing);
      await tapKey(tester, 'act-save');
      expect(sections(one.last), ['left out']);
    });

    testWidgets('no overflow on a small phone with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, [_q('a', _one * 6), _q('b', _two), _q('c', _two)], size: const Size(320, 568));
      await tester.ensureVisible(keyed('section-title-1'));
      await tapKey(tester, 'section-start-2');
      expect(tester.takeException(), isNull);
    });
  });

  group('paper', () {
    testWidgets('on one page each part has its heading once, and the paragraphs of a question stay', (tester) async {
      final semantics = tester.ensureSemantics();
      await openRoom(tester, await _student(_paper(_parts)), size: const Size(600, 3000));
      expect(_headings(tester), [_one, _two]);
      expect(_isHeader(tester, find.descendant(of: keyed('section-heading-0'), matching: find.text(_one))), isTrue);
      expect(find.text(_paragraphs), findsOneWidget);
      final lines = tester.getSize(find.text(_paragraphs)).height / tester.getSize(find.text('題 b')).height;
      expect(lines, moreOrLessEquals(4, epsilon: 0.2));
      expect(tester.getTopLeft(find.text(_two)).dy, greaterThan(tester.getBottomLeft(find.text('題 c')).dy));
      expect(tester.getTopLeft(find.text(_two)).dy, lessThan(tester.getTopLeft(find.textContaining('第 4 題')).dy));
      await leaveRoom(tester);
      semantics.dispose();
    });

    testWidgets('a page that begins inside a part says it goes on; the numbers run on', (tester) async {
      await openRoom(tester, await _student(_paper(_parts, pageSize: 2)));
      expect(_headings(tester), [_one]);
      await tapKey(tester, 'exam-page-next');
      expect(_headings(tester), ['$_one（續）', _two]);
      expect(find.textContaining('第 3 題'), findsOneWidget);
      expect(find.textContaining('第 4 題'), findsOneWidget);
      await tapKey(tester, 'exam-page-next');
      expect(_headings(tester), ['$_two（續）']);
      await leaveRoom(tester);
    });

    testWidgets('the question list and the look before handing in stand under the headings', (tester) async {
      await openRoom(tester, await _student(_paper(_parts)), size: const Size(1200, 1600));
      Finder inList(String s) => find.descendant(of: keyed('exam-list'), matching: find.text(s));
      expect(inList(_one), findsOneWidget);
      double top(Finder f) => tester.getTopLeft(f).dy;
      expect(top(inList(_two)), greaterThan(top(keyed('exam-list-item-2'))));
      expect(top(inList(_two)), lessThan(top(keyed('exam-list-item-3'))));

      // The whole second part is answered: only the first is left to look at.
      await tester.ensureVisible(keyed('item3-exam-text'));
      await tester.enterText(keyed('item3-exam-text'), '答');
      await tester.enterText(keyed('item4-exam-text'), '答');
      await draftPause(tester);
      await tapKey(tester, 'exam-submit');
      Finder missing(String s) => find.descendant(of: keyed('exam-review-missing'), matching: find.text(s));
      expect(missing(_one), findsOneWidget);
      expect(missing(_two), findsNothing);
      expect(keyed('exam-review-missing-2'), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('without parts there is no heading and the list is one block', (tester) async {
      await openRoom(tester, await _student(_paper([_q('a', null), _q('b', null)])), size: const Size(1200, 1600));
      expect(find.byType(PartHeading), findsNothing);
      expect(find.ancestor(of: keyed('exam-list-item-1'), matching: find.byType(Wrap)), findsOneWidget);
      expect(
        find.ancestor(of: keyed('exam-list-item-0'), matching: find.byType(Wrap)).evaluate().single,
        find.ancestor(of: keyed('exam-list-item-1'), matching: find.byType(Wrap)).evaluate().single,
      );
      await leaveRoom(tester);
    });

    testWidgets('handed in, the paper to read has them too', (tester) async {
      final api = await _student(_paper(_parts, pageSize: 2, status: 'closed', sub: 'submitted'));
      await bootApp(tester, api, location: '/courses/c1/exam/q1', size: const Size(600, 3000));
      expect(_headings(tester), [_one, _two]);
      expect(find.text(_paragraphs), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('no overflow on a small phone with large text: paper, list and review', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final long = [
        for (final i in _parts) {...i, 'section': '${i['section']}${'很長的標題' * 12}'},
      ];
      await openRoom(tester, await _student(_paper(long, pageSize: 2)), size: const Size(320, 568), live: roomLive());
      await tapKey(tester, 'exam-list-open');
      expect(tester.takeException(), isNull);
      await tapKey(tester, 'exam-list-item-4');
      await tapKey(tester, 'exam-submit');
      expect(keyed('exam-review'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await leaveRoom(tester);
    });
  });

  group('sets', () {
    final items = [
      {...setItemJson('a1', type: 'text', prompt: _paragraphs), 'section': _one},
      {...setItemJson('a2', prompt: '第二題', withKey: false), 'section': _two},
    ];

    testWidgets('a student answering a set sees the headings', (tester) async {
      final api = await signedInApi(
        activityRoutes(role: 'student'),
        me: meJson(id: 's1', role: 'student'),
      );
      await bootApp(tester, api, location: '/courses/c1/live', settle: false, size: const Size(600, 1600));
      await connectLive(
        tester,
        api,
        activities: [liveActivity(kind: 'set', items: items)],
      );
      expect(_headings(tester), [_one, _two]);
      expect(find.text(_paragraphs), findsOneWidget);
      await leaveRoom(tester);
    });

    testWidgets('the teacher sees them beside the questions, with one question picked, and on the projector', (tester) async {
      final api = await signedInApi(
        activityRoutes(
          activity: {
            ...activityJson(status: 'open'),
            'kind': 'set',
            'items': items,
          },
        ),
      );
      await bootApp(tester, api, location: '/courses/c1/live', size: const Size(1280, 900), settle: false);
      await connectLive(
        tester,
        api,
        activities: [liveActivity(kind: 'set', items: items)],
      );
      expect(_headings(tester), [_one, _two]);
      expect(find.text(_paragraphs), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(_headings(tester), hasLength(1));
      await tapKey(tester, 'live-projector');
      expect(tester.widget<Text>(keyed('projector-section')).data, isIn([_one, _two]));
      expect(tester.takeException(), isNull);
      await leaveRoom(tester);
    });

    testWidgets('and so does the teacher on the review page', (tester) async {
      final body = reviewJson();
      final api = await signedInApi({
        ...activityRoutes(),
        'GET /activities/q1/review': (o) async => json({
          ...body,
          'activity': {...body['activity']! as Map<String, dynamic>, 'items': items},
        }),
      });
      await bootApp(tester, api, location: '/courses/c1/activities/q1/review', size: const Size(900, 2400));
      expect(_headings(tester), [_one, _two]);
      expect(find.text(_paragraphs), findsOneWidget);
    });
  });
}
