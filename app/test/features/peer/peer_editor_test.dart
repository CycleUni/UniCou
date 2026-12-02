import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';
import 'peer_fixtures.dart';

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

Future<void> typeIn(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.enterText(find.byKey(ValueKey(key)), text);
}

void main() {
  testWidgets('new peer review: mode, criteria with scale, descriptions and switches → POST kind peer (T-PEER-01/02)', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...peerStaffRoutes(),
      'POST /courses/c1/activities': (o) async {
        sent = bodyOf(o);
        return json(peerActivityJson(mode: 'intra'), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 1600));
    await tester.tap(find.text('同儕互評'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('peer-mode')), findsOneWidget);
    expect(find.byKey(const ValueKey('act-prompt')), findsNothing);

    await tester.tap(find.text('組內互評'));
    await tester.pumpAndSettle();
    expect(find.textContaining('組員互相評分'), findsOneWidget);

    await typeIn(tester, 'peer-criterion-name-0', '內容');
    await tapKey(tester, 'peer-max-0');
    await tester.tap(find.text('5').last);
    await tester.pumpAndSettle();
    await typeIn(tester, 'peer-descriptions-0', '很差\n待加強\n普通\n良好\n優秀\n');
    await tapKey(tester, 'peer-comment-0'); // scores only

    await tapKey(tester, 'peer-criterion-add');
    await typeIn(tester, 'peer-criterion-name-1', '建議');
    await tapKey(tester, 'peer-rating-1'); // comment only
    expect(find.byKey(const ValueKey('peer-max-1')), findsNothing);

    await tapKey(tester, 'act-allow-revise');
    await typeIn(tester, 'act-title', '期末報告互評');
    await tapKey(tester, 'act-save');

    expect(sent!['kind'], 'peer');
    expect(sent!['title'], '期末報告互評');
    expect(sent!['allow_revise'], true);
    expect(sent!.containsKey('items'), isFalse);
    expect(sent!.containsKey('answer_mode'), isFalse);
    expect(sent!['peer'], {
      'mode': 'intra',
      'criteria': [
        {
          'name': '內容',
          'max_score': 5,
          'descriptions': ['很差', '待加強', '普通', '良好', '優秀'],
          'rating_enabled': true,
          'comment_enabled': false,
        },
        {'name': '建議', 'max_score': 10, 'descriptions': null, 'rating_enabled': false, 'comment_enabled': true},
      ],
    });
    // Saved: the editor shows the stored criteria.
    expect(find.text('表達'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('field errors land on the criterion; the last criterion cannot be removed', (tester) async {
    final api = await signedInApi({
      ...peerStaffRoutes(),
      'POST /courses/c1/activities': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {
            'peer.criteria.0.name': 'peer.validation.criterionNameRequired',
            'peer.criteria.1.rating_enabled': 'peer.validation.criterionEmpty',
          },
        },
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 1600));
    await tester.tap(find.text('同儕互評'));
    await tester.pumpAndSettle();
    final del = tester.widget<UIconButton>(find.byKey(const ValueKey('peer-criterion-del-0')));
    expect(del.onPressed, isNull);
    await tapKey(tester, 'peer-criterion-add');
    await tapKey(tester, 'act-save');
    expect(find.text('請輸入項目名稱'), findsOneWidget);
    expect(find.byKey(const ValueKey('peer-criterion-error-1')), findsOneWidget);
    expect(find.text('評分與評語至少要開啟一項'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('played peer review: criteria locked, PUT sends title / folder only', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...peerStaffRoutes(activity: peerActivityJson(status: 'closed', rev: 3)),
      'PUT /activities/p1': (o) async {
        sent = bodyOf(o);
        return json({...peerActivityJson(status: 'closed', rev: 4), 'title': '改名'});
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/p1', size: const Size(500, 1600));
    expect(find.byKey(const ValueKey('act-locked')), findsOneWidget);
    expect(find.text('內容'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.descendant(of: find.byKey(const ValueKey('peer-criterion-name-0')), matching: find.byType(TextField)))
          .enabled,
      isFalse,
    );
    expect(tester.widget<UButton>(find.byKey(const ValueKey('peer-criterion-add'))).onPressed, isNull);
    await typeIn(tester, 'act-title', '改名');
    await tapKey(tester, 'act-save');
    expect(sent, {'rev': 3, 'title': '改名', 'folder_id': null});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reset (ready, run 2): settings save but mode and criteria stay (never replaced once played)', (tester) async {
    Map<String, dynamic>? sent;
    final api = await signedInApi({
      ...peerStaffRoutes(activity: peerActivityJson(runNo: 2, rev: 5)),
      'PUT /activities/p1': (o) async {
        sent = bodyOf(o);
        return json(peerActivityJson(runNo: 2, rev: 6, anonymous: true));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/p1', size: const Size(500, 1600));
    expect(find.byKey(const ValueKey('act-locked')), findsOneWidget);
    await tapKey(tester, 'act-anonymous');
    await tapKey(tester, 'act-save');
    expect(sent!['anonymous'], true);
    expect(sent!.containsKey('peer'), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('bank: a peer review is labelled; playing without groups explains why (peer.validation.noGroups)', (tester) async {
    final api = await signedInApi({
      ...peerStaffRoutes(activity: peerActivityJson()),
      'POST /activities/p1/open': (o) async => FakeResponse.error(
        400,
        'common.errValidation',
        extra: {
          'fields': {'peer': 'peer.validation.noGroups'},
        },
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/activities', size: const Size(1280, 900));
    expect(find.descendant(of: find.byKey(const ValueKey('activity-p1')), matching: find.textContaining('同儕互評')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('activity-p1')));
    await tester.pumpAndSettle();
    await tapKey(tester, 'act-play');
    expect(find.byKey(const ValueKey('play-peer-error')), findsOneWidget);
    expect(find.text('課程還沒有分組，無法開始互評'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
