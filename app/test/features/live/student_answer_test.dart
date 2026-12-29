import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/layout/theme.dart';
import 'package:unicou_app/features/activities/media_image.dart';
import 'package:unicou_app/shared/paper/paper.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/ui_finders.dart';

Map<String, Object?> receipt({int rev = 1, bool revise = false}) => {
  'response_id': 'r1',
  'rev': rev,
  'accepted_at': DateTime.utc(2026, 11, 22, 2, 0, 5).millisecondsSinceEpoch,
  'ends_at': null,
  'revise_allowed': revise,
};

Map<String, Object?> mine(List<Map<String, Object?>> results) => {'source': 'live', 'phase': 'open', 'run_no': 1, 'results': results};

Future<FakeApi> studentApi([Routes extra = const {}]) => signedInApi({
  ...activityRoutes(
    role: 'student',
    activity: activityJson(status: 'open', withKey: false),
  ),
  'GET /activities/q1/my-response': (o) async => json(mine(const [])),
  ...extra,
}, me: meJson(id: 's1', role: 'student'));

Future<void> open(WidgetTester tester, FakeApi api, [List<Object> activities = const []]) async {
  await bootApp(tester, api, location: '/courses/c1/live', settle: false);
  await connectLive(tester, api, activities: activities);
}

ClassButton submitButton(WidgetTester tester) => tester.widget<ClassButton>(find.byKey(const ValueKey('submit-answer')));

Finder submitLabel(String text) => find.descendant(of: find.byKey(const ValueKey('submit-answer')), matching: find.text(text));

void main() {
  testWidgets('a SEB-locked push carries no questions: they are read over REST', (tester) async {
    final api = await studentApi({
      'GET /activities/q1/seb/status': (o) async => json({'mode': 'required', 'required': true, 'exempt': false, 'satisfied': true}),
    });
    await open(tester, api, [
      {...liveActivity(), 'items': <Object>[], 'seb_locked': true},
    ]);
    await tester.pumpAndSettle();
    expect(api.calls('GET', '/activities/q1'), isNotEmpty);
    expect(find.byKey(const ValueKey('answer-prompt')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('SEB-locked and not inside SEB: the "open in SEB" screen, no question', (tester) async {
    final api = await studentApi({
      'GET /activities/q1': (o) async => FakeResponse.error(403, 'common.errForbidden', extra: {'reason': 'seb.required'}),
      'GET /activities/q1/seb/status': (o) async => json({'mode': 'required', 'required': true, 'exempt': false, 'satisfied': false}),
    });
    await open(tester, api, [
      {...liveActivity(), 'items': <Object>[], 'seb_locked': true},
    ]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('seb-required')), findsOneWidget);
    expect(find.byKey(const ValueKey('answer-prompt')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the class is there while answering: how many are in, my own dot, and never what they chose', (tester) async {
    final api = await studentApi({'POST /activities/q1/responses': (o) async => json(receipt())});
    await open(tester, api, [liveActivity()]);
    ClassDots dots() => tester.widget<ClassDots>(find.byKey(const ValueKey('class-dots')));
    expect(find.byKey(const ValueKey('class-dots')), findsNothing, reason: 'the server has not said how many there are');
    void count(int seq, int n) =>
        api.live.last.push('stats.count', seq: seq, data: {'activity_id': 'q1', 'run_no': 1, 'answered_count': n, 'roster_count': 30});
    count(0, 7);
    await tester.pumpAndSettle();
    // One line above the button: how many, and no name for the dot that is still to come.
    expect((dots().filled, dots().total, dots().me), (7, 30, null));

    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();
    expect(dots().me, MyDot.counted);
    count(0, 8);
    await tester.pumpAndSettle();
    expect(dots().filled, 8);
    expect(tester.widget<Text>(find.byKey(const ValueKey('class-answered'))).data, contains('8'));
    expect(find.byType(VoteDots), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a question asked in class turns the page to ink, bars and all; an exam stays on paper', (tester) async {
    for (final (kind, ink) in [('question', true), ('exam', false)]) {
      final api = await studentApi();
      await open(tester, api);
      Color paper() => Theme.of(tester.element(find.byKey(ValueKey(ink ? 'submit-answer' : 'course-title')))).scaffoldBackgroundColor;
      api.live.last.push(
        'activity.opened',
        seq: 2,
        data: {
          ...liveActivity(kind: kind),
          'activity_id': 'q1',
        },
      );
      await tester.pumpAndSettle();
      expect(paper(), (ink ? AppTheme.classTime() : AppTheme.light()).scaffoldBackgroundColor, reason: kind);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a question named after the start of its own prompt is not written twice; a title of its own shows', (tester) async {
    for (final (title, shown) in [('1+1=?', false), ('Warm-up', true)]) {
      final api = await studentApi();
      await open(tester, api, [
        {...liveActivity(), 'title': title},
      ]);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('answer-prompt')), findsOneWidget);
      expect(find.text('1+1=?'), findsOneWidget, reason: title);
      expect(find.text('Warm-up'), shown ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a picture takes the column, and every option is on the screen with it', (tester) async {
    final api = await studentApi();
    await open(tester, api, [
      liveActivity(
        items: [
          {...itemJson(withKey: false), 'media_file_id': 'm1'},
        ],
      ),
    ]);
    final submit = tester.getRect(find.byKey(const ValueKey('submit-answer')));
    final picture = tester.getRect(find.byType(MediaImage));
    final last = tester.getRect(find.byKey(const ValueKey('option-1')));
    expect(picture.width, last.width);
    expect(picture.height, lessThanOrEqualTo(220));
    expect(last.bottom, lessThan(submit.top));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('nothing live: says so; a pushed question appears (S-LIVE-01)', (tester) async {
    final api = await studentApi();
    await open(tester, api);
    expect(find.byKey(const ValueKey('no-open-activity')), findsOneWidget);
    api.live.last.push('activity.opened', seq: 2, data: liveActivity());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('answer-prompt')), findsOneWidget);
    expect(find.byKey(const ValueKey('countdown')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('single choice: pick one, submit with an Idempotency-Key, then "answered" and locked', (tester) async {
    Map<String, dynamic>? sent;
    final api = await studentApi({
      'POST /activities/q1/responses': (o) async {
        sent = bodyOf(o);
        return json(receipt());
      },
    });
    await open(tester, api, [liveActivity()]);
    expect(submitButton(tester).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.tap(find.byKey(const ValueKey('option-1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();
    expect(sent, {
      'item_id': 'i1',
      'answer': {
        'options': ['o2'],
      },
    });
    expect(api.calls('POST', '/activities/q1/responses').single.headers['Idempotency-Key'], isA<String>());
    expect(find.byKey(const ValueKey('answered')), findsOneWidget);
    expect(find.byKey(const ValueKey('submit-answer')), findsNothing);
    expect(find.byKey(const ValueKey('revise-answer')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('multi choice sends every option; open answer sends the text', (tester) async {
    final bodies = <Map<String, dynamic>>[];
    final api = await studentApi({
      'POST /activities/q1/responses': (o) async {
        bodies.add(bodyOf(o));
        return json(receipt());
      },
      'POST /activities/q2/responses': (o) async {
        bodies.add(bodyOf(o));
        return json(receipt());
      },
    });
    await open(tester, api, [liveActivity(type: 'multi')]);
    await tester.tap(find.byKey(const ValueKey('option-1')));
    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();
    expect(bodies.last['answer'], {
      'options': ['o1', 'o2'],
    });

    api.live.last.push('activity.settled', seq: 2, data: {'activity_id': 'q1', 'run_no': 1, 'response_count': 1});
    api.live.last.push(
      'activity.opened',
      seq: 3,
      data: liveActivity(id: 'q2', type: 'text'),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('answer-text')), '  很有收穫  ');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();
    expect(bodies.last, {
      'item_id': 'i1',
      'answer': {'text': '很有收穫'},
    });
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pressed: the button says it is being sent, never "send again", until the server answers', (tester) async {
    final answer = Completer<FakeResponse>();
    final api = await studentApi({'POST /activities/q1/responses': (o) => answer.future});
    await open(tester, api, [liveActivity()]);
    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await pumpFrames(tester);
    expect(submitLabel('送出中…'), findsOneWidget);
    expect(submitLabel('立即重送'), findsNothing);
    answer.complete(json(receipt()));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('answered')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a 503 is retried with the same Idempotency-Key', (tester) async {
    var n = 0;
    final api = await studentApi({
      'POST /activities/q1/responses': (o) async => n++ == 0 ? FakeResponse.error(503, 'common.errUnavailable') : json(receipt()),
    });
    await open(tester, api, [liveActivity()]);
    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    final keys = [for (final r in api.calls('POST', '/activities/q1/responses')) r.headers['Idempotency-Key']];
    expect(keys, hasLength(2));
    expect(keys.toSet(), hasLength(1));
    expect(find.byKey(const ValueKey('answered')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('revise allowed: change the answer, a new request key (S-LIVE-05)', (tester) async {
    var rev = 0;
    final api = await studentApi({'POST /activities/q1/responses': (o) async => json(receipt(rev: ++rev, revise: true))});
    await open(tester, api, [liveActivity(allowRevise: true)]);
    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('revise-answer')));
    await tester.pumpAndSettle();
    expect(find.text('送出修改'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('option-1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();
    final calls = api.calls('POST', '/activities/q1/responses');
    expect(calls, hasLength(2));
    expect(calls[0].headers['Idempotency-Key'], isNot(calls[1].headers['Idempotency-Key']));
    expect(bodyOf(calls[1])['answer'], {
      'options': ['o2'],
    });
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('already answered (snapshot): my answer is loaded; anonymous notice shows (S-LIVE-06)', (tester) async {
    final api = await studentApi({
      'GET /activities/q1/my-response': (o) async => json(
        mine([
          {
            'response_id': 'r1',
            'item_id': 'i1',
            'answer': {
              'options': ['o1'],
            },
            'rev': 1,
            'submitted_at': DateTime.utc(2026, 11, 22, 2, 0, 5).millisecondsSinceEpoch,
          },
        ]),
      ),
    });
    await open(tester, api, [
      liveActivity(
        anonymous: true,
        mine: [
          {'item_id': 'i1', 'rev': 1},
        ],
      ),
    ]);
    expect(find.byKey(const ValueKey('answered')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('show-question')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('anonymous-notice')), findsOneWidget);
    expect(find.text('已作答 10:00:05'), findsOneWidget);
    // my choice is highlighted: the viewer's dot is on the selected option
    expect(isChosen(tester, 'option-0'), isTrue);
    expect(find.byKey(const ValueKey('submit-answer')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closed: no more answers; the reveal push brings the key, the distribution and my result', (tester) async {
    final api = await studentApi({
      'POST /activities/q1/responses': (o) async => json(receipt()),
      'GET /activities/q1/stats': (o) async => json({'source': 'live', 'phase': 'closing', 'stats': statsJson(o1: 20, o2: 5)}),
    });
    await open(tester, api, [liveActivity()]);
    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();

    api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'closed_at': 0, 'reason': 'timer'});
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('activity-closed')), findsOneWidget);

    final reads = api.calls('GET', '/activities/q1/my-response').length;
    api.live.last.push(
      'activity.updated',
      seq: 3,
      data: {
        'activity_id': 'q1',
        'run_no': 1,
        'phase': 'closing',
        'ends_at': null,
        'allow_revise': false,
        'revealed': true,
        'show_names': false,
        'items': [itemJson()],
        'my_correct': {'i1': true},
      },
    );
    final counts = {'activity_id': 'q1', 'run_no': 1, 'audience': 'students', ...statsJson(o1: 20, o2: 5)};
    api.live.last.push('stats.update', seq: 4, data: counts);
    await tester.pumpAndSettle(const Duration(seconds: 4));
    expect(find.byKey(const ValueKey('vote-bars')), findsOneWidget);
    expect(find.byKey(const ValueKey('correct-0')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('bar-count-0'))).data, '20');
    expect(tester.widget<ClassResult>(find.byKey(const ValueKey('bar-0'))).mine, isTrue);
    expect(find.byKey(const ValueKey('answer-correct')), findsOneWidget);
    // Every student hears the reveal at once: nothing is read again.
    expect(api.calls('GET', '/activities/q1/my-response'), hasLength(reads));
    expect(api.calls('GET', '/activities/q1/stats'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('settled after the reveal: the page keeps the pushed result and reads nothing again', (tester) async {
    final api = await studentApi({'POST /activities/q1/responses': (o) async => json(receipt())});
    await open(tester, api, [liveActivity()]);
    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();

    final reads = api.calls('GET', '/activities/q1/my-response').length;
    api.live.last.push(
      'activity.settled',
      seq: 2,
      data: {
        'activity_id': 'q1',
        'run_no': 1,
        'response_count': 25,
        'revealed': true,
        'items': [itemJson()],
        'stats': {'activity_id': 'q1', 'run_no': 1, 'audience': 'students', ...statsJson(o1: 20, o2: 5)},
        'my_correct': {'i1': true},
      },
    );
    await tester.pumpAndSettle(const Duration(seconds: 4));
    expect(find.byKey(const ValueKey('submit-answer')), findsNothing);
    expect(tester.widget<Text>(find.byKey(const ValueKey('bar-count-0'))).data, '20');
    expect(find.byKey(const ValueKey('answer-correct')), findsOneWidget);
    expect(api.calls('GET', '/activities/q1'), isEmpty);
    expect(api.calls('GET', '/activities/q1/my-response'), hasLength(reads));
    expect(api.calls('GET', '/activities/q1/stats'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('server says already answered: the message and my stored answer', (tester) async {
    final api = await studentApi({'POST /activities/q1/responses': (o) async => FakeResponse.error(409, 'live.errAlreadyAnswered')});
    await open(tester, api, [liveActivity()]);
    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();
    expect(find.text('已作答，此題不開放修改答案'), findsOneWidget);
    expect(api.calls('GET', '/activities/q1/my-response'), isNotEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closed while the answer was being changed: the page shows the one that counts', (tester) async {
    final api = await studentApi({'POST /activities/q1/responses': (o) async => json(receipt(revise: true))});
    await open(tester, api, [liveActivity(allowRevise: true)]);
    bool picked(int i) => (tester.widget(find.byKey(ValueKey('option-$i'))) as dynamic).selected as bool; // a private widget
    await tester.tap(find.byKey(const ValueKey('option-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('submit-answer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('revise-answer')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('option-1')));
    await tester.pumpAndSettle();
    expect(picked(1), isTrue);
    api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'q1', 'run_no': 1, 'closed_at': 2000, 'reason': 'manual'});
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('activity-closed')), matching: find.textContaining('A')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('show-question')));
    await tester.pumpAndSettle();
    expect(picked(0), isTrue);
    expect(picked(1), isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
