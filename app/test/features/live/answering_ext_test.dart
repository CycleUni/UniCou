import 'dart:typed_data';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_icons.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/uploads/file_source.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

/// PNG magic bytes plus padding (the app sniffs images like the backend).
final _png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, ...List.filled(200, 1)]);

final pickPng = filePickerFnProvider.overrideWithValue(
  (source, {imagesOnly = false}) async => PickedFile(
    file: XFile.fromData(_png, name: 'photo.png'),
    name: 'photo.png',
    size: _png.length,
  ),
);

Map<String, Object?> mineJson(List<Map<String, Object?>> results, {Map<String, Object?>? group, bool groupMode = false}) => {
  'source': 'live',
  'phase': 'open',
  'run_no': 1,
  'answer_mode': groupMode ? 'group' : 'individual',
  if (groupMode) 'group': group,
  'results': results,
};

Future<FakeApi> studentApi(Routes extra) => signedInApi({
  ...activityRoutes(
    role: 'student',
    activity: activityJson(status: 'open', withKey: false),
  ),
  'GET /activities/q1/my-response': (o) async => json(mineJson(const [])),
  ...extra,
}, me: meJson(id: 's1', role: 'student'));

Future<void> openLive(WidgetTester tester, FakeApi api, List<Object> activities, {List<Override> extra = const []}) async {
  await bootApp(tester, api, location: '/courses/c1/live', settle: false, extra: extra);
  await connectLive(tester, api, activities: activities);
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('group answering: my group shows; a group mate answers → the shared answer (S-LIVE-08)', (tester) async {
    var answered = false;
    final api = await studentApi({
      'GET /activities/q1/my-response': (o) async => json(
        mineJson(
          [
            if (answered)
              {
                'response_id': 'r1',
                'item_id': 'i1',
                'answer': {
                  'options': ['o2'],
                },
                'rev': 1,
                'submitted_at': DateTime.utc(2026, 11, 22, 2, 0, 5).millisecondsSinceEpoch,
                'submitted_by_me': false,
              },
          ],
          groupMode: true,
          group: {'group_id': 'g1', 'group_name': '第一組'},
        ),
      ),
    });
    await openLive(tester, api, [
      liveActivity(answerMode: 'group', group: {'group_id': 'g1', 'group_name': '第一組'}),
    ]);
    expect(find.text('你的組別：第一組'), findsOneWidget);
    expect(find.byKey(const ValueKey('group-hint')), findsOneWidget);

    answered = true;
    api.live.last.push('answer.accepted', seq: 2, data: {'activity_id': 'q1', 'item_id': 'i1', 'rev': 1, 'group_id': 'g1'});
    await tester.pumpAndSettle();
    expect(find.text('已有組員代表全組送出答案'), findsOneWidget);
    // the group's choice: the selected option shows the filled mark and the accent line
    expect(find.descendant(of: find.byKey(const ValueKey('option-1')), matching: find.byIcon(AppIcons.circleDot)), findsOneWidget);
    expect(find.byKey(const ValueKey('submit-answer')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('group answering: in no group → cannot answer', (tester) async {
    final api = await studentApi({'GET /activities/q1/my-response': (o) async => json(mineJson(const [], groupMode: true))});
    await openLive(tester, api, [liveActivity(answerMode: 'group')]);
    expect(find.byKey(const ValueKey('no-group')), findsOneWidget);
    expect(find.byKey(const ValueKey('submit-answer')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('image answer: upload a photo, add a note, submit {file_id, note} (S-LIVE-07)', (tester) async {
    final bodies = <Map<String, dynamic>>[];
    final api = await studentApi({
      'POST /uploads': (o) async =>
          json({'file_id': 'f1', 'upload_url': '/api/v1/uploads/f1', 'upload_token': 'tok', 'expires_in': 900, 'max_bytes': 1}, 201),
      'PUT /uploads/f1': (o) async => json({'file_id': 'f1', 'size': 1}, 201),
      'POST /activities/q1/responses': (o) async {
        bodies.add(bodyOf(o));
        return bodies.length == 1
            ? FakeResponse.error(
                422,
                'live.errInvalidAnswer',
                extra: {
                  'fields': {'answer.file_id': 'live.validation.imageNotUsable'},
                },
              )
            : json({'response_id': 'r1', 'rev': 1, 'accepted_at': 0, 'ends_at': null, 'revise_allowed': false});
      },
    });
    await openLive(
      tester,
      api,
      [
        liveActivity(
          items: [setItemJson('i1', type: 'image', prompt: '拍下你的作品')],
        ),
      ],
      extra: [pickPng],
    );
    expect(find.text('拍下你的作品'), findsOneWidget);
    final submit = find.descendant(of: find.byKey(const ValueKey('submit-answer')), matching: find.byType(UButton));
    expect(tester.widget<UButton>(submit).onPressed, isNull);

    await tapKey(tester, 'answer-image-pick');
    await tapKey(tester, 'pick-gallery');
    expect(api.calls('POST', '/uploads').single.data, containsPair('purpose', 'answer_image'));
    await tester.enterText(find.byKey(const ValueKey('answer-note')), '第三版');
    await tester.pump();
    await tapKey(tester, 'submit-answer');
    expect(bodies.first, {
      'item_id': 'i1',
      'answer': {'file_id': 'f1', 'note': '第三版'},
    });
    expect(find.text('圖片無法使用，請重新上傳'), findsOneWidget);

    await tapKey(tester, 'submit-answer');
    expect(bodies, hasLength(2));
    expect(find.byKey(const ValueKey('answered')), findsOneWidget);
    expect(find.byKey(const ValueKey('my-image')), findsOneWidget);
    expect(find.text('第三版'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('question set: answer every item, one submission with an Idempotency-Key (T-QST-11)', (tester) async {
    Map<String, dynamic>? sent;
    final api = await studentApi({
      'POST /activities/q1/submission': (o) async {
        sent = bodyOf(o);
        return json({
          'submission_id': 'sub1',
          'rev': 1,
          'accepted_at': DateTime.utc(2026, 11, 22, 2, 0, 5).millisecondsSinceEpoch,
          'ends_at': null,
          'revise_allowed': false,
          'answers': [
            {'item_id': 'a1', 'response_id': 'r1', 'rev': 1},
            {'item_id': 'a2', 'response_id': 'r2', 'rev': 1},
          ],
        });
      },
    });
    await openLive(tester, api, [
      liveActivity(
        kind: 'set',
        items: [
          setItemJson('a1', prompt: '第一題', withKey: false),
          setItemJson('a2', type: 'text', prompt: '第二題'),
        ],
      ),
    ]);
    expect(find.text('題組 · 2 題'), findsOneWidget);
    expect(find.text('第一題'), findsOneWidget);
    expect(find.text('第二題'), findsOneWidget);
    await tapKey(tester, 'option-1');
    await tester.enterText(find.byKey(const ValueKey('item1-answer-text')), '心得');
    await tester.pump();
    expect(find.text('送出全部答案'), findsOneWidget);
    await tapKey(tester, 'submit-answer');
    expect(sent, {
      'answers': [
        {
          'item_id': 'a1',
          'answer': {
            'options': ['a1b'],
          },
        },
        {
          'item_id': 'a2',
          'answer': {'text': '心得'},
        },
      ],
    });
    expect(api.calls('POST', '/activities/q1/submission').single.headers['Idempotency-Key'], isA<String>());
    expect(api.calls('POST', '/activities/q1/responses'), isEmpty);
    expect(find.text('已作答 10:00:05'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('question set answered by a group mate: submission.accepted refetches my-response', (tester) async {
    var calls = 0;
    final api = await studentApi({
      'GET /activities/q1/my-response': (o) async {
        calls++;
        return json(
          mineJson(
            [
              if (calls > 1)
                {
                  'response_id': 'r1',
                  'item_id': 'a1',
                  'answer': {
                    'options': ['a1a'],
                  },
                  'rev': 1,
                  'submitted_at': 1,
                  'submitted_by_me': false,
                },
            ],
            groupMode: true,
            group: {'group_id': 'g1', 'group_name': '第二組'},
          ),
        );
      },
    });
    await openLive(tester, api, [
      liveActivity(
        kind: 'set',
        answerMode: 'group',
        group: {'group_id': 'g1', 'group_name': '第二組'},
        items: [setItemJson('a1', withKey: false)],
      ),
    ]);
    api.live.last.push('submission.accepted', seq: 2, data: {'activity_id': 'q1', 'submission_id': 's', 'rev': 1, 'group_id': 'g1'});
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('已有組員代表全組送出答案'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('history: a revealed set shows the key and my result per item (S-LIVE-09)', (tester) async {
    final api = await studentApi({
      'GET /activities/q1': (o) async => json({
        ...activityJson(status: 'closed', revealed: true),
        'kind': 'set',
        'items': [setItemJson('a1'), setItemJson('a2')],
      }),
      'GET /activities/q1/stats': (o) async => json({'source': 'd1', 'phase': 'closed', 'stats': null}),
      'GET /activities/q1/my-response': (o) async => json(
        mineJson([
          {
            'response_id': 'r1',
            'item_id': 'a1',
            'answer': {
              'options': ['a1a'],
            },
            'rev': 1,
            'submitted_at': 1,
            'is_correct': true,
          },
          {
            'response_id': 'r2',
            'item_id': 'a2',
            'answer': {
              'options': ['a2b'],
            },
            'rev': 1,
            'submitted_at': 1,
            'is_correct': false,
          },
        ]),
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1', settle: false);
    await pumpFrames(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('answer-correct')), findsOneWidget);
    expect(find.byKey(const ValueKey('item1-answer-wrong')), findsOneWidget);
    // The key is marked on both items.
    expect(find.byIcon(AppIcons.circleCheck), findsNWidgets(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a draw names me: the cards flip and "it\'s you" shows (S-INT-01)', (tester) async {
    final api = await studentApi(const {});
    await openLive(tester, api, const []);
    api.live.last.push(
      'draw.result',
      seq: 2,
      data: {
        'draw_id': 'd1',
        'scope': 'all',
        'activity_id': null,
        'requested': 2,
        'pool_size': 30,
        'drawn_at': 0,
        'users': [
          {'user_id': 's1', 'display_name': '學生甲', 'seat_no': 3},
          {'user_id': 's2', 'display_name': '學生乙', 'seat_no': null},
        ],
        'groups': <Object>[],
        'you': true,
      },
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('draw-reveal')), findsOneWidget);
    expect(find.text('學生甲'), findsNothing); // still face down
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draw-you')), findsOneWidget);
    expect(find.text('學生甲'), findsOneWidget);
    expect(find.text('座號 3'), findsOneWidget);
    expect(find.text('從 30 個候選中抽出'), findsOneWidget);
    await tapKey(tester, 'draw-close');
    expect(find.byKey(const ValueKey('draw-reveal')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
