// The exam room (docs/superpowers/specs/2026-12-24-exam-room-design.md): pages, the question list, marks and the time.
import 'dart:convert';
import 'dart:ui' show CheckedState, Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/activities/image_upload_field.dart';
import 'package:unicou_app/features/exam/draft_controller.dart';
import 'package:unicou_app/features/exam/exam_head.dart';
import 'package:unicou_app/features/exam/exam_room.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/countdown.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'exam_answer_test.dart' show draftOf, mine, receipt, studentApi, tapKey;
import 'exam_entry_test.dart' show entryJson;
import 'exam_fixtures.dart';

int get _now => DateTime.now().millisecondsSinceEpoch;

/// Five items in this student's own order, not the order of their ids.
final roomItems = [
  examItem('i4', type: 'text', prompt: '題 D', withKey: false),
  examItem('i1', prompt: '題 A', withKey: false),
  examItem('i5', type: 'numeric', prompt: '題 E', withKey: false),
  examItem('i2', type: 'multi', prompt: '題 B', withKey: false),
  examItem('i3', type: 'image', prompt: '題 C', withKey: false),
];

Map<String, dynamic> roomExam({
  Object? pageSize = 2,
  int? endsAt,
  bool noEnd = false,
  bool allowRevise = false,
  String status = 'open',
  int runNo = 1,
  bool monitor = false,
}) => {
  ...examJson(
    student: true,
    status: status,
    items: roomItems,
    runNo: runNo,
    allowRevise: allowRevise,
    endsAt: noEnd ? null : endsAt ?? _now + 600000,
    mySubmission: submissionJson(),
    exam: {'multi_scoring': 'all_or_nothing', 'page_size': pageSize, if (monitor) 'monitor': true},
  ),
};

Map<String, dynamic> roomLive({int? endsAt, bool noEnd = false, bool allowRevise = false, int runNo = 1}) => {
  ...liveActivity(kind: 'exam', endsAt: endsAt ?? _now + 600000, allowRevise: allowRevise, items: roomItems),
  // Said outright: left out, the fixture ends it a minute after this file began.
  if (noEnd) 'ends_at': null,
  'run_no': runNo,
};

Future<void> openRoom(
  WidgetTester tester,
  FakeApi api, {
  Size size = const Size(600, 1600),
  Map<String, dynamic>? live,
  bool settle = true,
  List<Override> extra = const [],
}) async {
  await bootApp(tester, api, location: '/courses/c1/exam/q1', settle: false, size: size, extra: extra);
  await connectLive(tester, api, activities: [live ?? roomLive()]);
  if (settle) await tester.pumpAndSettle();
}

Future<void> leaveRoom(WidgetTester tester) => tester.pumpWidget(const SizedBox());

Finder keyed(String k) => find.byKey(ValueKey(k));

/// Past the draft's pause.
Future<void> draftPause(WidgetTester tester) => tester.pump(const Duration(milliseconds: 500));

void teacherEnds(FakeApi api) =>
    api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'run_no': 1, 'closed_at': _now, 'reason': 'manual'});

ActivityItem _i(int n) => ActivityItem.fromJson(examItem('x$n'));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('examPages', () {
    List<List<String?>> cut(int n, int? size) => [
      for (final p in examPages([for (var i = 0; i < n; i++) _i(i)], size)) [for (final i in p) i.id],
    ];

    test(
      'null: everything on one page',
      () => expect(cut(3, null), [
        ['x0', 'x1', 'x2'],
      ]),
    );
    test(
      'one each',
      () => expect(cut(3, 1), [
        ['x0'],
        ['x1'],
        ['x2'],
      ]),
    );
    test('as many as there are, and more', () {
      expect(cut(3, 3), hasLength(1));
      expect(cut(3, 50), hasLength(1));
    });
    test(
      'uneven: the rest on the last page',
      () => expect(cut(5, 2), [
        ['x0', 'x1'],
        ['x2', 'x3'],
        ['x4'],
      ]),
    );
    test('no items: one empty page', () {
      expect(cut(0, 2), [<String>[]]);
      expect(cut(0, null), [<String>[]]);
    });
  });

  testWidgets('the paper scrolls from anywhere across its width, not only over its middle', (tester) async {
    final api = await studentApi({'GET /activities/q1': (o) async => json(roomExam(pageSize: null))});
    await openRoom(tester, api, size: const Size(1600, 500));
    final first = find.text('題 D');
    final before = tester.getTopLeft(first).dy;
    final paper = tester.getRect(find.byKey(const ValueKey('exam-room-paper')));
    await tester.dragFrom(Offset(paper.left + 20, paper.center.dy), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(first).dy, lessThan(before - 50));
    await leaveRoom(tester);
  });

  test('page_size reads as 1-50 or null, and is always sent', () {
    ExamSettings of(Object? v) => ExamSettings.fromJson({'page_size': v});
    expect(of(1).pageSize, 1);
    expect(of(50).pageSize, 50);
    for (final bad in [null, 0, 51, -1, 2.5, '2', true]) {
      expect(of(bad).pageSize, isNull, reason: '$bad');
    }
    expect(const ExamSettings().toJson(), containsPair('page_size', null));
    expect(of(5).copyWith(shuffleItems: true).toJson(), containsPair('page_size', 5));
    expect(of(5).copyWith(pageSize: () => null).pageSize, isNull);
  });

  testWidgets('pages: numbers run on, the top bar stays, the last page has the hand-in button', (tester) async {
    final api = await studentApi({'GET /activities/q1/exam-entry': (o) async => json(entryJson(state: 'started'))}, exam: roomExam());
    await openRoom(tester, api);
    expect(find.text('題 D'), findsOneWidget);
    expect(find.text('題 A'), findsOneWidget);
    expect(find.text('題 E'), findsNothing);
    expect(find.textContaining('第 2 題'), findsOneWidget);
    expect(find.text('第 1 頁，共 3 頁'), findsOneWidget);
    expect(find.text('期中考'), findsOneWidget);
    expect(find.text('林同學 S001'), findsOneWidget);
    expect(keyed('exam-submit'), findsNothing);

    await tapKey(tester, 'exam-page-next');
    expect(find.text('題 D'), findsNothing);
    expect(find.text('題 E'), findsOneWidget);
    expect(find.textContaining('第 3 題'), findsOneWidget);
    expect(find.textContaining('第 1 題'), findsNothing);
    expect(find.byType(Countdown), findsOneWidget);
    expect(keyed('exam-submit'), findsNothing);
    await tapKey(tester, 'exam-page-next');
    expect(find.textContaining('第 5 題'), findsOneWidget);
    expect(keyed('exam-submit'), findsOneWidget);
    expect(keyed('exam-page-next'), findsNothing);
    await tapKey(tester, 'exam-page-prev');
    expect(find.text('題 E'), findsOneWidget);
    await leaveRoom(tester);
  });

  testWidgets('without the entry page the name is the account\'s, and no number is made up', (tester) async {
    final api = await studentApi(const {}, exam: roomExam());
    await openRoom(tester, api);
    expect(tester.widget<Text>(keyed('exam-who')).data, meJson(id: 's1', role: 'student')['display_name']);
    await leaveRoom(tester);
  });

  for (final size in [null, 5, 40, 0, 'x']) {
    testWidgets('page_size $size: everything on one page, list and hand-in button, no previous or next', (tester) async {
      final api = await studentApi(const {}, exam: roomExam(pageSize: size));
      await openRoom(tester, api);
      for (final q in ['題 A', '題 B', '題 C', '題 D', '題 E']) {
        expect(find.text(q), findsOneWidget);
      }
      expect(keyed('exam-page-prev'), findsNothing);
      expect(keyed('exam-page-next'), findsNothing);
      expect(keyed('exam-page-label'), findsNothing);
      expect(keyed('exam-list-open'), findsOneWidget);
      expect(keyed('exam-submit'), findsOneWidget);
      await leaveRoom(tester);
    });
  }

  testWidgets('answers of every page, marks and the page survive a reload and are handed in from the last page, without marks', (
    tester,
  ) async {
    final drafts = <Map<String, dynamic>>[];
    Map<String, dynamic>? sent;
    final api = await studentApi({
      'PUT /activities/q1/draft': (o) async {
        drafts.add(bodyOf(o));
        return json({'saved': 1});
      },
      'POST /activities/q1/submission': (o) async {
        sent = bodyOf(o);
        return json(receipt());
      },
    }, exam: roomExam());
    await openRoom(tester, api);
    await tester.enterText(keyed('exam-text'), '第一頁的答案');
    await tapKey(tester, 'item1-exam-mark');
    await tapKey(tester, 'exam-page-next');
    await tester.enterText(keyed('item2-exam-number'), '7');
    await draftPause(tester);
    final d = (await draftOf('q1'))!;
    expect(d['answers'], {
      'i4': {'text': '第一頁的答案'},
      'i5': {'number': 7},
    });
    expect(d['marks'], ['i1']);
    expect(d['page'], 1);
    // The answers an older App looks for are where they were.
    expect(d['items'], ['i4', 'i1', 'i5', 'i2', 'i3']);

    await leaveRoom(tester);
    await openRoom(tester, api);
    expect(find.text('第 2 頁，共 3 頁'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
    await tapKey(tester, 'exam-page-prev');
    expect(find.text('第一頁的答案'), findsOneWidget);
    expect(find.descendant(of: keyed('item1-exam-mark'), matching: find.text('已標記')), findsOneWidget);
    await tapKey(tester, 'exam-page-next');
    await tapKey(tester, 'exam-page-next');
    await tapKey(tester, 'exam-submit');
    expect(find.textContaining('已作答 2 / 5 題'), findsOneWidget);
    await tapKey(tester, 'exam-hand-in');
    expect(sent!['answers'], [
      {
        'item_id': 'i4',
        'answer': {'text': '第一頁的答案'},
      },
      {
        'item_id': 'i5',
        'answer': {'number': 7.0},
      },
    ]);
    for (final body in [...drafts, sent!]) {
      expect(jsonEncode(body), isNot(contains('mark')));
      expect(jsonEncode(body), isNot(contains('page')));
    }
    // Handed in: everything on one page, no page bar.
    expect(keyed('submitted-receipt'), findsOneWidget);
    expect(find.text('題 D'), findsOneWidget);
    expect(find.text('題 C'), findsOneWidget);
    expect(keyed('exam-list-open'), findsNothing);
    expect(await draftOf('q1'), isNull);
    await leaveRoom(tester);
  });

  testWidgets('a mark and a page are not answers: kept here, nothing sent, not "restored", nothing handed in when the teacher ends it', (
    tester,
  ) async {
    final api = await studentApi({
      'POST /activities/q1/submission': (o) async => json(receipt()),
      'PUT /activities/q1/draft': (o) async => json({'saved': 1}),
      // The server already has an answer of mine, written elsewhere.
      'GET /activities/q1/my-response': (o) async => json(
        mine([
          {
            'item_id': 'i4',
            'answer': {'text': '別的裝置寫的'},
            'rev': 1,
            'submitted_at': 1,
          },
        ]),
      ),
    }, exam: roomExam());
    await openRoom(tester, api);
    await tapKey(tester, 'exam-mark');
    await tapKey(tester, 'exam-page-next');
    await draftPause(tester);
    final d = (await draftOf('q1'))!;
    expect(d['marks'], ['i4']);
    expect(d['page'], 1);
    // An answer nobody wrote here is not written down as this device's: later it would replace a newer one.
    expect(d['answers'], isEmpty);
    expect(keyed('exam-draft-saved'), findsNothing);
    await tester.pump(const Duration(seconds: 60));
    expect(api.calls('PUT', '/activities/q1/draft'), isEmpty);

    await leaveRoom(tester);
    await openRoom(tester, api);
    expect(find.text('第 2 頁，共 3 頁'), findsOneWidget);
    expect(keyed('exam-draft-restored'), findsNothing);
    await tapKey(tester, 'exam-page-prev');
    expect(find.text('已標記'), findsOneWidget);
    expect(find.text('別的裝置寫的'), findsOneWidget);
    teacherEnds(api);
    await tester.pump(const Duration(seconds: 2));
    expect(api.calls('POST', '/activities/q1/submission'), isEmpty);
    await leaveRoom(tester);
  });

  testWidgets('a restored page beyond the paper: its last page', (tester) async {
    SharedPreferences.setMockInitialValues({
      'uc_exam_draft_s1_q1': jsonEncode({
        'user': 's1',
        'run': 1,
        'page': 30,
        'marks': ['i4', 'gone'],
        'answers': <String, Object?>{},
      }),
    });
    final api = await studentApi(const {}, exam: roomExam());
    await openRoom(tester, api);
    expect(find.text('第 3 頁，共 3 頁'), findsOneWidget);
    await leaveRoom(tester);
  });

  testWidgets('marks and page of another run are not restored', (tester) async {
    SharedPreferences.setMockInitialValues({
      'uc_exam_draft_s1_q1': jsonEncode({
        'user': 's1',
        'run': 7,
        'page': 1,
        'marks': ['i4'],
        'answers': <String, Object?>{},
      }),
    });
    final api = await studentApi(const {}, exam: roomExam());
    await openRoom(tester, api);
    expect(find.text('第 1 頁，共 3 頁'), findsOneWidget);
    expect(find.text('已標記'), findsNothing);
    await leaveRoom(tester);
  });

  testWidgets('a new run starts on page 1 without marks', (tester) async {
    var run = 1;
    final api = await studentApi({'GET /activities/q1': (o) async => json(roomExam(runNo: run))});
    await openRoom(tester, api);
    await tapKey(tester, 'exam-mark');
    await tapKey(tester, 'exam-page-next');
    await tapKey(tester, 'exam-list-open');
    run = 2;
    api.live.last.push(
      'snapshot',
      seq: 5,
      ts: _now,
      data: {
        'server_now': 0,
        'attendance': <Object>[],
        'activities': [roomLive(runNo: 2)],
      },
    );
    await tester.pumpAndSettle();
    expect(keyed('exam-list'), findsNothing);
    expect(find.text('第 1 頁，共 3 頁'), findsOneWidget);
    expect(find.text('已標記'), findsNothing);
    await draftPause(tester);
    expect((await draftOf('q1'))?['marks'] ?? const <Object>[], isEmpty);
    await leaveRoom(tester);
  });

  testWidgets('the list: numbers of my shuffled paper, their state in words and icons, and a tap goes there', (tester) async {
    final semantics = tester.ensureSemantics();
    final api = await studentApi(const {}, exam: roomExam());
    await openRoom(tester, api, size: const Size(390, 844));
    await tester.enterText(keyed('exam-text'), '答');
    await tapKey(tester, 'item1-exam-mark');
    expect(find.text('題目一覽 1/5'), findsOneWidget);
    await tapKey(tester, 'exam-list-open');
    expect(keyed('exam-list'), findsOneWidget);
    String label(int i) => tester.getSemantics(keyed('exam-list-item-$i')).label;
    expect(label(0), '第 1 題, 已作答, 在本頁');
    expect(label(1), '第 2 題, 未作答, 已標記, 在本頁');
    expect(label(3), '第 4 題, 未作答');
    Finder icon(int i, IconData d) => find.descendant(of: keyed('exam-list-item-$i'), matching: find.byIcon(d));
    expect(icon(0, AppIcons.check), findsOneWidget);
    expect(icon(1, AppIcons.check), findsNothing);
    expect(icon(1, AppIcons.flag), findsOneWidget);
    expect(icon(0, AppIcons.flag), findsNothing);

    await tapKey(tester, 'exam-list-item-3');
    expect(keyed('exam-list'), findsNothing);
    expect(find.text('題 B'), findsOneWidget); // number 4 of my paper
    expect(find.textContaining('第 4 題'), findsOneWidget);
    final head = tester.getSemantics(find.textContaining('第 4 題'));
    expect(head.flagsCollection.isFocused, Tristate.isTrue);
    await leaveRoom(tester);
    semantics.dispose();
  });

  testWidgets('a jump brings a question far down the page into view; a page change starts at the top', (tester) async {
    final many = [for (var i = 0; i < 40; i++) examItem('m$i', type: 'text', prompt: '題號$i', withKey: false)];
    final api = await studentApi(const {}, exam: {...roomExam(pageSize: 20), 'items': many});
    await openRoom(tester, api, size: const Size(390, 844));
    await tapKey(tester, 'exam-list-open');
    await tapKey(tester, 'exam-list-item-35');
    final y = tester.getTopLeft(find.text('題號35')).dy;
    expect(y, inInclusiveRange(56, 500));
    await tapKey(tester, 'exam-page-prev');
    expect(tester.getTopLeft(keyed('exam-page-label')).dy, inInclusiveRange(56, 400));
    await leaveRoom(tester);
  });

  testWidgets('a wide window has the list beside the paper', (tester) async {
    final api = await studentApi(const {}, exam: roomExam());
    await openRoom(tester, api, size: const Size(1200, 900));
    expect(keyed('exam-list'), findsOneWidget);
    expect(keyed('exam-list-open'), findsNothing);
    await tapKey(tester, 'exam-list-item-4');
    expect(find.text('題 C'), findsOneWidget);
    await leaveRoom(tester);
  });

  testWidgets('a picture field stays while another page shows (an upload goes on)', (tester) async {
    final api = await studentApi(const {}, exam: roomExam());
    await openRoom(tester, api);
    await tapKey(tester, 'exam-page-next');
    await tapKey(tester, 'exam-page-next');
    final before = tester.state(find.byType(ImageUploadField));
    await tapKey(tester, 'exam-page-prev');
    expect(find.byType(ImageUploadField), findsNothing);
    expect(tester.state(find.byType(ImageUploadField, skipOffstage: false)), same(before));
    await tapKey(tester, 'exam-page-next');
    expect(tester.state(find.byType(ImageUploadField)), same(before));
    await leaveRoom(tester);
  });

  testWidgets('time up with the list open: handed in once, and the list goes', (tester) async {
    final endsAt = _now + 1500;
    final api = await studentApi({'POST /activities/q1/submission': (o) async => json(receipt())}, exam: roomExam(endsAt: endsAt));
    await openRoom(tester, api, live: roomLive(endsAt: endsAt), settle: false);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(keyed('exam-list-open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(keyed('exam-list'), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1600)));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(api.calls('POST', '/activities/q1/submission'), hasLength(1));
    expect(keyed('exam-list'), findsNothing);
    expect(keyed('exam-submitted'), findsOneWidget);
    await leaveRoom(tester);
  });

  testWidgets('the time can be hidden, keeps counting, and an untimed exam has nothing to hide', (tester) async {
    final api = await studentApi(const {}, exam: roomExam());
    await openRoom(tester, api);
    await tapKey(tester, 'exam-time-hide');
    expect(find.byType(Countdown), findsNothing);
    expect(find.byType(Countdown, skipOffstage: false), findsOneWidget);
    await tapKey(tester, 'exam-page-next');
    expect(find.byType(Countdown), findsNothing);
    await tapKey(tester, 'exam-time-show');
    expect(find.byType(Countdown), findsOneWidget);
    await leaveRoom(tester);

    final untimed = await studentApi(const {}, exam: roomExam(noEnd: true));
    await openRoom(tester, untimed, live: roomLive(noEnd: true));
    expect(keyed('exam-time-hide'), findsNothing);
    expect(keyed('exam-time-show'), findsNothing);
    await leaveRoom(tester);
  });

  group('ExamTime', () {
    var done = 0;
    late int endsAt;
    Widget time(int offsetMs) => MaterialApp(
      theme: AppTheme.light(),
      locale: const Locale('zh'),
      localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: ExamTime(endsAt: endsAt, offsetMs: offsetMs, onDone: () => done++),
      ),
    );
    setUp(() {
      done = 0;
      endsAt = _now + 3600000;
    });

    testWidgets('hidden: back for the last five minutes, with no way to hide it, and the notice is still spoken', (tester) async {
      final spoken = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, (m) async {
        if (m is Map && m['type'] == 'announce') spoken.add((m['data'] as Map)['message']);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, null));
      await tester.pumpWidget(time(0));
      await tapKey(tester, 'exam-time-hide');
      expect(find.byType(Countdown), findsNothing);
      await tester.pumpWidget(time(3600000 - 299000));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.byType(Countdown), findsOneWidget);
      expect(keyed('exam-time-hide'), findsNothing);
      expect(keyed('exam-time-show'), findsNothing);
      expect(spoken, ['剩餘 5 分鐘']);
      expect(done, 0);
      await leaveRoom(tester);
    });

    testWidgets('hidden and over (the device slept): done once', (tester) async {
      await tester.pumpWidget(time(0));
      await tapKey(tester, 'exam-time-hide');
      await tester.pumpWidget(time(3700000));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 3));
      expect(done, 1);
      await leaveRoom(tester);
    });
  });

  testWidgets('an option says whether it is chosen, and that one excludes the others', (tester) async {
    final semantics = tester.ensureSemantics();
    final api = await studentApi(const {}, exam: roomExam(pageSize: null));
    await openRoom(tester, api);
    await tapKey(tester, 'item1-exam-option-1');
    SemanticsData node(String k) => tester.getSemantics(keyed(k)).getSemanticsData();
    expect(node('item1-exam-option-1').flagsCollection.isChecked, CheckedState.isTrue);
    expect(node('item1-exam-option-0').flagsCollection.isChecked, CheckedState.isFalse);
    expect(node('item1-exam-option-0').flagsCollection.isInMutuallyExclusiveGroup, isTrue);
    expect(node('item3-exam-option-0').flagsCollection.isChecked, CheckedState.isFalse);
    expect(node('item3-exam-option-0').flagsCollection.isInMutuallyExclusiveGroup, isFalse);
    await leaveRoom(tester);
    semantics.dispose();
  });

  testWidgets('wide: the list folds away and comes back, and the paper keeps its answers and place', (tester) async {
    final api = await studentApi({'GET /activities/q1/exam-entry': (o) async => json(entryJson(state: 'started'))}, exam: roomExam());
    await openRoom(tester, api, size: const Size(1280, 800));
    await tester.enterText(keyed('exam-text'), '答案');
    final paper = tester.getSize(keyed('exam-room-paper')).width;
    expect(keyed('exam-list-open'), findsNothing);
    await tapKey(tester, 'exam-list-fold');
    expect(keyed('exam-list'), findsNothing);
    expect(tester.getSize(keyed('exam-room-paper')).width, greaterThan(paper + 200));
    expect(find.text('題目一覽 1/5'), findsOneWidget);
    // Turning the page does not bring it back.
    await tapKey(tester, 'exam-page-next');
    await tapKey(tester, 'exam-page-prev');
    expect(keyed('exam-list'), findsNothing);
    expect(find.text('答案'), findsOneWidget);
    await tapKey(tester, 'exam-list-open');
    expect(keyed('exam-list'), findsOneWidget);
    expect(keyed('exam-list-open'), findsNothing);
    expect(tester.getSize(keyed('exam-room-paper')).width, paper);
    await leaveRoom(tester);
  });

  testWidgets('light and dark from the bar: the answers stay, and the choice is the App\'s own', (tester) async {
    final api = await studentApi({'GET /activities/q1/exam-entry': (o) async => json(entryJson(state: 'started'))}, exam: roomExam());
    await openRoom(tester, api, size: const Size(390, 844));
    Brightness now() => Theme.of(tester.element(keyed('exam-answer-bar'))).brightness;
    expect(now(), Brightness.light);
    await tester.enterText(keyed('exam-text'), '答案');
    await tapKey(tester, 'exam-appearance');
    expect(now(), Brightness.dark);
    expect(find.text('答案'), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getString('uc_appearance'), 'dark');
    await tapKey(tester, 'exam-appearance');
    expect(now(), Brightness.light);
    await leaveRoom(tester);
  });

  testWidgets('a phone: the head and the bar stay low, the protection a button beside the title', (tester) async {
    SharedPreferences.setMockInitialValues({'uc.v1.g.exam_monitor_ack.q1': 's1:1'});
    final api = await studentApi({
      'GET /activities/q1/exam-entry': (o) async => json(entryJson(state: 'started')),
      'POST /activities/q1/monitor-events': (o) async => json({'stored': 1, 'suspicious_after_ms': 5000}),
    }, exam: roomExam(monitor: true));
    await openRoom(tester, api, size: const Size(390, 844));
    expect(find.descendant(of: keyed('exam-answer-bar'), matching: keyed('exam-protection-help')), findsOneWidget);
    expect(find.text('考試防護：標準'), findsNothing);
    expect(tester.getRect(keyed('exam-protection-help')).left - tester.getRect(keyed('exam-who')).right, lessThan(8));
    expect(tester.getBottomLeft(keyed('exam-answer-bar')).dy, lessThanOrEqualTo(80));
    expect(find.text('林同學 S001'), findsOneWidget);
    await leaveRoom(tester);
  });

  for (final (name, size, scale, keyboard) in [
    ('small phone, large text', const Size(320, 568), 2.0, 0.0),
    ('small phone, large text, keyboard', const Size(320, 568), 2.0, 260.0),
    ('small phone', const Size(320, 568), 1.0, 0.0),
    ('phone on its side', const Size(568, 320), 1.0, 0.0),
    ('phone on its side, large text', const Size(568, 320), 2.0, 0.0),
    ('phone on its side, large text, keyboard', const Size(568, 320), 2.0, 200.0),
    ('wide, large text', const Size(1024, 700), 2.0, 0.0),
    ('the narrowest with the protection in words', const Size(800, 600), 1.0, 0.0),
    ('narrow and very large text', const Size(280, 653), 2.0, 0.0),
  ]) {
    testWidgets('$name: no overflow on any page, in the list, hidden or urgent time', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.resetViewInsets);
      for (final left in [600000, 200000]) {
        SharedPreferences.setMockInitialValues({'uc.v1.g.exam_monitor_ack.q1': 's1:1'});
        final endsAt = _now + left;
        final api = await studentApi({
          'GET /activities/q1/exam-entry': (o) async => json(entryJson(state: 'started')),
          'POST /activities/q1/monitor-events': (o) async => json({'stored': 1, 'suspicious_after_ms': 5000}),
        }, exam: roomExam(endsAt: endsAt, monitor: true));
        await openRoom(
          tester,
          api,
          size: size,
          live: roomLive(endsAt: endsAt),
        );
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard * tester.view.devicePixelRatio);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(Countdown), findsOneWidget);
        await tester.enterText(keyed('exam-text'), '答案');
        await draftPause(tester);
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        if (left > 300000) await tapKey(tester, 'exam-time-hide');
        await tapKey(tester, 'exam-page-next');
        await tapKey(tester, 'exam-page-next');
        if (keyed('exam-list-open').evaluate().isNotEmpty) {
          await tapKey(tester, 'exam-list-open');
          await tapKey(tester, 'exam-list-item-0');
        }
        expect(tester.takeException(), isNull);
        await leaveRoom(tester);
        // The monitor's last report goes out.
        await tester.pump(const Duration(seconds: 1));
        SharedPreferences.setMockInitialValues({});
      }
    });
  }

  group('answer bar draft centring', () {
    Future<ValueNotifier<DraftStatus>> pumpBar(
      WidgetTester tester, {
      required Size size,
      required bool withLeading,
      String title = '期中考',
      DraftStatus? initialStatus,
      double scale = 1.0,
    }) async {
      tester.view.physicalSize = size * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      if (scale != 1.0) {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      final draft = ValueNotifier(initialStatus ?? DraftStatus(savedAt: _now));
      addTearDown(draft.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.light(),
            locale: const Locale('zh'),
            localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
            supportedLocales: AppLocalizations.supportedLocales,
            home: ExamHeadPage(
              name: title,
              leading: withLeading ? const UBackButton() : null,
              body: ExamRoom(
                active: true,
                title: title,
                who: '林同學 S001',
                time: ExamTime(endsAt: _now + 600000, offsetMs: 0, onDone: () {}),
                draft: draft,
                questions: const [(answered: false, marked: false, onPage: true), (answered: true, marked: false, onPage: true)],
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return draft;
    }

    for (final width in [1200.0, 700.0, 390.0, 320.0]) {
      for (final withLeading in [false, true]) {
        testWidgets('width ${width.toInt()} (leading: $withLeading) centres draft on exam-answer-bar', (tester) async {
          final draft = await pumpBar(tester, size: Size(width, 900), withLeading: withLeading);
          expect(tester.takeException(), isNull);
          expect(
            find.descendant(of: keyed('exam-answer-bar'), matching: find.byType(UBackButton)),
            withLeading ? findsOneWidget : findsNothing,
          );
          final barCenter = tester.getCenter(keyed('exam-answer-bar')).dx;
          final draftCenter = tester.getCenter(keyed('exam-draft-saved')).dx;
          expect((draftCenter - barCenter).abs(), lessThanOrEqualTo(1.0));
          expect(tester.widget<Text>(keyed('exam-draft-saved')).textAlign, TextAlign.center);

          draft.value = const DraftStatus(failed: true);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final failedText = tester.widget<Text>(find.descendant(of: keyed('exam-draft-failed'), matching: find.byType(Text)));
          expect(failedText.textAlign, TextAlign.center);
          await leaveRoom(tester);
        });

        testWidgets('width ${width.toInt()} (leading: $withLeading) has no overflow at text scale 2', (tester) async {
          final draft = await pumpBar(tester, size: Size(width, 900), withLeading: withLeading, scale: 2.0);
          expect(tester.takeException(), isNull);
          expect(keyed('exam-draft-saved'), findsOneWidget);
          draft.value = const DraftStatus(failed: true);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(keyed('exam-draft-failed'), findsOneWidget);
          await leaveRoom(tester);
        });
      }
    }

    testWidgets('wide layout shifts or ellipsizes draft when title collides, without overlapping', (tester) async {
      await pumpBar(tester, size: const Size(700, 900), withLeading: true, title: '這是一場非常非常非常長而且會一直延伸到中間的期末綜合測驗');
      expect(tester.takeException(), isNull);
      final whoRect = tester.getRect(keyed('exam-who'));
      final draftRect = tester.getRect(keyed('exam-draft-saved'));
      final timeRect = tester.getRect(keyed('exam-time'));
      expect(draftRect.left, greaterThanOrEqualTo(whoRect.right));
      expect(draftRect.right, lessThanOrEqualTo(timeRect.left));
      await leaveRoom(tester);
    });

    testWidgets('low narrow layout centres draft in its slot without overflow', (tester) async {
      await pumpBar(tester, size: const Size(480, 320), withLeading: false);
      expect(tester.takeException(), isNull);
      final draftRect = tester.getRect(keyed('exam-draft-saved'));
      final timeRect = tester.getRect(keyed('exam-time'));
      expect(draftRect.right, lessThanOrEqualTo(timeRect.left));
      await leaveRoom(tester);
    });
  });
}
