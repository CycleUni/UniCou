import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/forms/form_card.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'peer_fixtures.dart';

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

Future<FakeApi> studentApi(Routes extra, {String mode = 'inter', bool allowRevise = false}) => signedInApi({
  ...activityRoutes(role: 'student'),
  'GET /activities/p1': (o) async => json(peerActivityJson(status: 'open', mode: mode, student: true, allowRevise: allowRevise)),
  ...extra,
}, me: meJson(id: 's1', role: 'student', name: '學生甲'));

Future<void> openLive(WidgetTester tester, FakeApi api, List<Object> activities) async {
  await bootApp(tester, api, location: '/courses/c1/live', settle: false);
  await connectLive(tester, api, activities: activities);
}

/// Drags slider [i] to [score] (of [max]) by calling its callback, like a finger would.
Future<void> slide(WidgetTester tester, int i, int score) async {
  await tester.ensureVisible(find.byKey(ValueKey('peer-slider-$i')));
  tester.widget<USlider>(find.byKey(ValueKey('peer-slider-$i'))).onChanged!(score.toDouble());
  await tester.pumpAndSettle();
}

Map<String, Object?> receipt({String? group, String? user, int rev = 1}) => {
  'activity_id': 'p1',
  'target_group_id': group,
  'target_user_id': user,
  'rev': rev,
  'accepted_at': 0,
  'ends_at': null,
  'revise_allowed': false,
};

void main() {
  testWidgets('inter: wait → the presenting group opens → sliders with descriptions + comment → rated (S-PEER-01)', (tester) async {
    final bodies = <Map<String, dynamic>>[];
    final api = await studentApi({
      'POST /activities/p1/peer-reviews': (o) async {
        bodies.add(bodyOf(o));
        return json(receipt(group: 'g2'));
      },
    });
    await openLive(tester, api, [livePeerJson(student: true)]);
    expect(find.byKey(const ValueKey('peer-wait-targets')), findsOneWidget);
    expect(find.text('你的組別：第一組'), findsOneWidget);

    api.live.last.push(
      'peer.targets',
      seq: 2,
      data: {
        'activity_id': 'p1',
        'run_no': 1,
        'mode': 'inter',
        'group_ids': ['g2'],
        'targets': [peerTarget('g2', '第二組')],
      },
    );
    await tester.pumpAndSettle();
    expect(find.text('評分：第二組'), findsOneWidget);
    expect(find.text('請拖曳評分'), findsNWidgets(2));
    expect(tester.widget<SubmitButton>(find.byKey(const ValueKey('peer-submit'))).onPressed, isNull);
    // Comment-only criteria have no slider; score-only ones no comment.
    expect(find.byKey(const ValueKey('peer-slider-2')), findsNothing);
    expect(find.byKey(const ValueKey('peer-comment-0')), findsNothing);

    await slide(tester, 0, 4);
    expect(find.text('4 / 5 分'), findsOneWidget);
    expect(find.text('良好'), findsOneWidget); // the teacher's description of 4
    await slide(tester, 1, 9);
    await tester.enterText(find.byKey(const ValueKey('peer-comment-2')), '  投影片很清楚 ');
    await tester.pumpAndSettle();
    await tapKey(tester, 'peer-submit');

    expect(bodies.single, {
      'target_group_id': 'g2',
      'scores': [
        {'criterion_id': 'c1', 'score': 4, 'comment': null},
        {'criterion_id': 'c2', 'score': 9, 'comment': null},
        {'criterion_id': 'c3', 'score': null, 'comment': '投影片很清楚'},
      ],
    });
    expect(api.calls('POST', '/activities/p1/peer-reviews').single.headers['Idempotency-Key'], isA<String>());
    expect(find.byKey(const ValueKey('peer-submitted')), findsOneWidget);
    expect(find.byKey(const ValueKey('peer-submit')), findsNothing);
    expect(find.byKey(const ValueKey('peer-revise')), findsNothing); // revising is off
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('inter: my own group presenting cannot be rated; rated on another device shows rated', (tester) async {
    final api = await studentApi(const {});
    await openLive(tester, api, [
      livePeerJson(student: true, targets: [peerTarget('g1', '第一組')]),
    ]);
    expect(find.text('第一組（本組）'), findsOneWidget);
    expect(find.text('正在報告的是你的組別，不能為自己的組評分'), findsOneWidget);

    api.live.last.push(
      'peer.targets',
      seq: 2,
      data: {
        'activity_id': 'p1',
        'run_no': 1,
        'mode': 'inter',
        'group_ids': ['g1', 'g3'],
        'targets': [peerTarget('g1', '第一組'), peerTarget('g3', '第三組')],
      },
    );
    await tester.pumpAndSettle();
    expect(find.text('評分：第三組'), findsOneWidget);
    api.live.last.push(
      'peer.reviewed',
      seq: 3,
      data: {'activity_id': 'p1', 'target_key': 'g:g3', 'target_group_id': 'g3', 'target_user_id': null, 'rev': 1},
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('peer-submitted')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('intra: teammates (never me) by name; revise when allowed sends again (S-PEER-02)', (tester) async {
    final bodies = <Map<String, dynamic>>[];
    final api = await studentApi(
      {
        'POST /activities/p1/peer-reviews': (o) async {
          bodies.add(bodyOf(o));
          return json(receipt(user: bodyOf(o)['target_user_id'] as String?, rev: bodies.length));
        },
      },
      mode: 'intra',
      allowRevise: true,
    );
    await openLive(tester, api, [
      livePeerJson(student: true, mode: 'intra', allowRevise: true, targets: [peerTarget('g1', '第一組')], reviewed: ['u:s3']),
    ]);
    expect(find.text('為組員評分'), findsOneWidget);
    expect(find.byKey(const ValueKey('peer-target-u:s2')), findsOneWidget);
    expect(find.byKey(const ValueKey('peer-target-u:s3')), findsOneWidget);
    expect(find.byKey(const ValueKey('peer-target-u:s1')), findsNothing);
    expect(find.text('評分：學生乙'), findsOneWidget); // the one not rated yet

    await slide(tester, 0, 3);
    await slide(tester, 1, 7);
    await tapKey(tester, 'peer-submit');
    expect(bodies.last['target_user_id'], 's2');
    expect(bodies.last.containsKey('target_group_id'), isFalse);

    await tapKey(tester, 'peer-revise');
    await slide(tester, 1, 8);
    await tapKey(tester, 'peer-submit');
    expect(bodies, hasLength(2));
    expect((bodies.last['scores'] as List<dynamic>)[1], {'criterion_id': 'c2', 'score': 8, 'comment': null});
    final keys = api.calls('POST', '/activities/p1/peer-reviews').map((r) => r.headers['Idempotency-Key']).toSet();
    expect(keys, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pressed: the button says it is being sent, never "send again", until the server answers', (tester) async {
    final answer = Completer<FakeResponse>();
    final api = await studentApi({'POST /activities/p1/peer-reviews': (o) => answer.future});
    await openLive(tester, api, [
      livePeerJson(student: true, targets: [peerTarget('g2', '第二組')]),
    ]);
    await slide(tester, 0, 5);
    await slide(tester, 1, 10);
    await tester.ensureVisible(find.byKey(const ValueKey('peer-submit')));
    await tester.tap(find.byKey(const ValueKey('peer-submit')));
    await pumpFrames(tester);
    Finder label(String text) => find.descendant(of: find.byKey(const ValueKey('peer-submit')), matching: find.text(text));
    expect(label('送出中…'), findsOneWidget);
    expect(label('立即重送'), findsNothing);
    answer.complete(json(receipt(group: 'g2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('peer-submitted')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('errors: own group refused; ended → teacher-only results, no form', (tester) async {
    final api = await studentApi({'POST /activities/p1/peer-reviews': (o) async => FakeResponse.error(403, 'peer.errNotTarget')});
    await openLive(tester, api, [
      livePeerJson(student: true, targets: [peerTarget('g2', '第二組')]),
    ]);
    await slide(tester, 0, 5);
    await slide(tester, 1, 10);
    await tapKey(tester, 'peer-submit');
    expect(find.text('目前不能為這個對象評分'), findsOneWidget);

    api.live.last.push('activity.closed', seq: 2, data: {'activity_id': 'p1', 'run_no': 1});
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('peer-ended')), findsOneWidget);
    expect(find.byKey(const ValueKey('peer-results-hidden')), findsOneWidget);
    expect(find.byKey(const ValueKey('peer-submit')), findsNothing);
    expect(api.calls('GET', '/activities/p1/peer/results'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
