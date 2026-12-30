import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/pump.dart';

Map<String, Object?> question(
  String id, {
  String text = '問題',
  int votes = 0,
  bool mine = false,
  bool voted = false,
  bool answered = false,
  bool hidden = false,
  bool staff = false,
}) => {
  'id': id,
  'text': text,
  'created_at': 1,
  'votes': votes,
  'answered': answered,
  'pinned': false,
  if (staff) 'hidden': hidden else ...{'mine': mine, 'voted': voted},
};

Map<String, Object?> wall({bool open = true, List<Map<String, Object?>> questions = const []}) => {
  'open': open,
  'opened_at': open ? 0 : null,
  'questions': questions,
};

void main() {
  testWidgets('student: the bar appears with the wall; ask anonymously, upvote others, live counts and removals', (tester) async {
    final asked = <Object?>[];
    final votes = <String>[];
    final api = await signedInApi({
      ...activityRoutes(
        role: 'student',
        activity: activityJson(status: 'open', withKey: false),
      ),
      'POST /courses/c1/live-qa/questions': (o) async {
        asked.add(bodyOf(o)['text']);
        return json(question('mine1', text: bodyOf(o)['text'] as String, mine: true), 201);
      },
      'PUT /courses/c1/live-qa/questions/q2/vote': (o) async {
        votes.add('${bodyOf(o)['up']}');
        return json(question('q2', text: '別人的問題', votes: 1, voted: true));
      },
    }, me: meJson(id: 's1', role: 'student'));
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    expect(find.byKey(const ValueKey('qa-bar')), findsNothing);

    api.live.last.push('qa.state', seq: 2, data: {'open': true, 'opened_at': 0, 'cleared': false});
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('qa-bar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('qa-empty')), findsOneWidget);
    expect(find.text('匿名提問：教師與學生無法得知提問者身分'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('qa-input')), '  期中考範圍？ ');
    await tester.tap(find.byKey(const ValueKey('qa-send')));
    await tester.pumpAndSettle();
    expect(asked, ['期中考範圍？']);
    expect(find.text('期中考範圍？'), findsOneWidget);
    expect(find.text('我的提問'), findsOneWidget);
    // Own question: no upvote, a withdraw button instead.
    await tester.tap(find.byKey(const ValueKey('qa-vote-mine1')));
    await tester.pumpAndSettle();
    expect(votes, isEmpty);
    expect(find.byKey(const ValueKey('qa-withdraw-mine1')), findsOneWidget);

    api.live.last.push(
      'qa.question',
      seq: 3,
      data: question('q2', text: '別人的問題')
        ..remove('mine')
        ..remove('voted'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('qa-vote-q2')));
    await tester.pumpAndSettle();
    expect(votes, ['true']);
    expect(tester.widget<Text>(find.byKey(const ValueKey('qa-votes-q2'))).data, '1');

    api.live.last.push(
      'qa.votes',
      seq: 4,
      data: {
        'votes': [
          {'id': 'q2', 'votes': 7},
        ],
      },
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('qa-votes-q2'))).data, '7');
    // Order stays frozen as votes arrive; tapping the sort chip re-sorts most upvoted first.
    expect(tester.getTopLeft(find.text('期中考範圍？')).dy, lessThan(tester.getTopLeft(find.text('別人的問題')).dy));
    await tester.tap(find.byKey(const ValueKey('qa-sort-top')));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('別人的問題')).dy, lessThan(tester.getTopLeft(find.text('期中考範圍？')).dy));

    api.live.last.push('qa.removed', seq: 5, data: {'id': 'q2'});
    api.live.last.push('qa.state', seq: 6, data: {'open': false, 'opened_at': null, 'cleared': false});
    await tester.pumpAndSettle();
    expect(find.text('別人的問題'), findsNothing);
    expect(find.byKey(const ValueKey('qa-closed')), findsOneWidget);
    expect(find.byKey(const ValueKey('qa-input')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('staff: switch on in the console, moderate on the wall, clear after confirming', (tester) async {
    final calls = <String>[];
    final api = await signedInApi({
      ...activityRoutes(
        list: [activityRow()],
        activity: activityJson(status: 'open'),
      ),
      'PUT /courses/c1/live-qa': (o) async {
        calls.add('open=${bodyOf(o)['open']}');
        return json(wall(open: bodyOf(o)['open'] == true));
      },
      'PATCH /courses/c1/live-qa/questions/q1': (o) async {
        calls.add('patch ${bodyOf(o)}');
        return json(question('q1', answered: bodyOf(o)['answered'] == true, staff: true));
      },
      'POST /courses/c1/live-qa/clear': (o) async {
        calls.add('clear');
        return json(wall(open: false));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/live', settle: false);
    await connectLive(tester, api);
    // Off: its row among the tools opens it, and the strip takes over.
    expect(find.byKey(const ValueKey('qa-strip')), findsNothing);
    expect(find.byKey(const ValueKey('qa-view')), findsNothing);

    await showTool(tester, 'tool-qa');
    await tester.tap(find.byKey(const ValueKey('tool-qa')));
    await tester.pumpAndSettle();
    // The page takes no presses for half a second after a tool was switched on.
    await tester.pump(const Duration(milliseconds: 500));
    expect(calls, ['open=true']);
    expect(find.byKey(const ValueKey('qa-strip')), findsOneWidget);
    expect(find.byKey(const ValueKey('tool-qa')), findsNothing);
    // Projecting it stays one press away.
    expect(find.byKey(const ValueKey('qa-projector')).hitTestable(), findsOneWidget);
    api.live.last.push('qa.question', seq: 2, data: question('q1', text: '老師請問', staff: true));
    await tester.pumpAndSettle();
    expect(find.text('1 則提問'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('qa-view')));
    await tester.pumpAndSettle();
    expect(find.text('老師請問'), findsOneWidget);
    expect(find.byKey(const ValueKey('qa-input')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('qa-mod-q1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('標記已回答').last);
    await tester.pumpAndSettle();
    expect(calls.last, 'patch {answered: true}');
    expect(find.text('已回答'), findsOneWidget);

    // Closing it is in plain sight, and so is opening it again.
    await tester.tap(find.text('關閉提問牆'));
    await tester.pumpAndSettle();
    expect(calls.last, 'open=false');
    expect(find.text('開啟提問牆'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('qa-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空提問牆').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(calls.last, 'clear');
    expect(find.byKey(const ValueKey('qa-empty')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('projector: top questions in large type, hidden ones left out, never who asked', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(
        list: [activityRow()],
        activity: activityJson(status: 'open'),
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/live/qa-projector', size: const Size(1280, 800), settle: false);
    await connectLive(tester, api);
    api.live.last.push('qa.state', seq: 2, data: {'open': true, 'opened_at': 0, 'cleared': false});
    api.live.last.push('qa.question', seq: 3, data: question('a', text: '少讚', votes: 1, staff: true));
    api.live.last.push('qa.question', seq: 4, data: question('b', text: '多讚', votes: 9, staff: true));
    api.live.last.push('qa.question', seq: 5, data: question('h', text: '不當內容', hidden: true, staff: true));
    await tester.pumpAndSettle();
    expect(api.live.last.sent.where((m) => m['type'] == 'view').last['data'], {'mode': 'projector'});
    expect(find.text('不當內容'), findsNothing);
    expect(find.text('2 則提問'), findsOneWidget);
    expect(tester.getTopLeft(find.text('多讚')).dy, lessThan(tester.getTopLeft(find.text('少讚')).dy));
    await tester.pumpWidget(const SizedBox());
  });
}
