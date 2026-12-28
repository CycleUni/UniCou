// Feedback first (P1-26, SDD §22.61): the student reads the feedback before the score; the teacher switches it on per
// assignment and follows who opened and who answered.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/fake_api.dart';
import 'assignments_test.dart' show hwJson, pickOverride, staffApi, studentApi, uploadRoutes;

const _until = 4102444800000; // 2100-01-01
const _feedback = '結論太短，沒有回到問題\n引用格式不一致';

Map<String, Object?> _gated({bool allowRevision = false, bool opened = false, bool responded = false, Map<String, Object?>? grade}) => {
  ...hwJson(
    'h1',
    staff: false,
    status: 'closed',
    maxScore: 10,
    mine: {
      'file_id': 'f0',
      'file_name': '心得.pdf',
      'submitted_at': 1,
      'version': 1,
      'grade': grade,
      'feedback_first': {'graded': true, 'opened': opened, 'responded': responded},
    },
  ),
  'feedback_first': {'until': _until, 'allow_revision': allowRevision},
};

Map<String, Object?> _view({bool revealed = false, bool allowRevision = false, Map<String, Object?>? response}) => {
  'until': _until,
  'allow_revision': allowRevision,
  'feedback': _feedback,
  'points': ['結論太短，沒有回到問題', '引用格式不一致'],
  'graded_at': 5,
  'max_score': 10,
  'revealed': revealed,
  if (revealed) 'score': 8,
  'response': response,
};

const _note = '我會把結論改寫成回答開頭的問題，並補上兩個例子。';

Map<String, Object?> _overview({bool enabled = true, int ungraded = 0, List<Map<String, Object?>> results = const []}) => {
  'enabled': enabled,
  'until': enabled ? _until : null,
  'allow_revision': false,
  'reminded_at': null,
  'scores_released': false,
  'ungraded': ungraded,
  'counts': {
    'students': results.length,
    'not_opened': results.where((r) => r['state'] == 'not_opened').length,
    'opened': results.where((r) => r['state'] == 'opened').length,
    'responded': results.where((r) => r['state'] == 'responded').length,
    'to_review': results.where((r) => r['state'] == 'responded' && r['result'] == null).length,
  },
  'results': results,
};

Map<String, Object?> _row(String uid, String state, {String? result, String? revision}) => {
  'user_id': uid,
  'display_name': '學生$uid',
  'student_no': 'B$uid',
  'seat_no': 1,
  'state': state,
  'opened_at': state == 'not_opened' ? null : 3,
  'responded_at': state == 'responded' ? 4 : null,
  'point': state == 'responded' ? '引用格式不一致' : null,
  'note': state == 'responded' ? _note : '',
  'revision_file_id': revision,
  'revision_file_name': revision == null ? null : '修訂版.pdf',
  'result': result,
};

void main() {
  group('student', () {
    testWidgets('graded but hidden: open the feedback, pick a line, write what to change, then see the score', (tester) async {
      Map<String, dynamic>? sent;
      final api = await studentApi(
        {
          'PUT /assignments/h1/my-feedback/open': (o) async => json(_view()),
          'PUT /assignments/h1/my-feedback/response': (o) async {
            sent = bodyOf(o);
            return json(_view(revealed: true, response: {'responded_at': 9, 'point': sent!['point'], 'note': sent!['note']}));
          },
        },
        list: [_gated()],
      );
      // Desktop size: on a phone the submit button sits under the bottom bar and taps miss it.
      await bootApp(tester, api, location: '/courses/c1/assignments/h1', size: const Size(1280, 900));
      expect(find.byKey(const ValueKey('hw-grade-pending')), findsNothing);
      expect(find.byKey(const ValueKey('hw-ff-card')), findsOneWidget);
      expect(find.byKey(const ValueKey('hw-my-score')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('hw-ff-open')));
      await tester.pumpAndSettle();
      expect(api.calls('PUT', '/assignments/h1/my-feedback/open'), hasLength(1));
      expect(find.text('引用格式不一致'), findsOneWidget);
      expect(find.textContaining('8 /'), findsNothing); // no score before the response

      // Nothing to send until a line is picked and the note is long enough.
      final submit = find.byKey(const ValueKey('hw-ff-submit'));
      expect(tester.widget<UButton>(submit).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('hw-ff-point-1')));
      await tester.enterText(find.byKey(const ValueKey('hw-ff-note')), '太短');
      await tester.pump();
      expect(tester.widget<UButton>(submit).onPressed, isNull);
      await tester.enterText(find.byKey(const ValueKey('hw-ff-note')), _note);
      await tester.pump();
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();

      expect(sent, {'point': '引用格式不一致', 'note': _note});
      expect(find.byKey(const ValueKey('hw-ff-score')), findsOneWidget);
      expect(find.text('8 / 10 分'), findsOneWidget);
    });

    testWidgets('with revision allowed, a revised file stands in for the note', (tester) async {
      Map<String, dynamic>? sent;
      final api = await studentApi(
        {
          ...uploadRoutes('f9'),
          'PUT /assignments/h1/my-feedback/open': (o) async => json(_view(allowRevision: true)),
          'PUT /assignments/h1/my-feedback/response': (o) async {
            sent = bodyOf(o);
            return json(_view(revealed: true, allowRevision: true, response: {'responded_at': 9, 'point': sent!['point'], 'note': ''}));
          },
        },
        list: [_gated(allowRevision: true)],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1', extra: [pickOverride]);
      await tester.tap(find.byKey(const ValueKey('hw-ff-open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hw-ff-point-0')));
      final revise = find.byKey(const ValueKey('hw-ff-revise'));
      await tester.ensureVisible(revise);
      await tester.tap(revise);
      await tester.pumpAndSettle();
      final submit = find.byKey(const ValueKey('hw-ff-submit'));
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(sent, {'point': '結論太短，沒有回到問題', 'note': '', 'file_id': 'f9'});
      expect(find.text('8 / 10 分'), findsOneWidget);
    });

    testWidgets('a refusal from the server is shown and the score stays hidden', (tester) async {
      final api = await studentApi(
        {
          'PUT /assignments/h1/my-feedback/open': (o) async => json(_view()),
          'PUT /assignments/h1/my-feedback/response': (o) async => FakeResponse.error(422, 'common.errValidation'),
        },
        list: [_gated(opened: true)],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1', size: const Size(1280, 900));
      await tester.tap(find.byKey(const ValueKey('hw-ff-open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hw-ff-point-0')));
      await tester.enterText(find.byKey(const ValueKey('hw-ff-note')), _note);
      await tester.pump();
      final submit = find.byKey(const ValueKey('hw-ff-submit'));
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hw-ff-score')), findsNothing);
      expect(find.byKey(const ValueKey('hw-ff-submit')), findsOneWidget); // still there to try again
      expect(api.calls('PUT', '/assignments/h1/my-feedback/response'), hasLength(1));
      expect(api.calls('PUT', '/assignments/h1/my-feedback/open'), hasLength(1));
    });

    for (final code in ['hw.errRevealClosed', 'hw.errRevealResponded']) {
      testWidgets('after $code the card catches up instead of getting stuck', (tester) async {
        var opens = 0;
        final api = await studentApi(
          {
            'PUT /assignments/h1/my-feedback/open': (o) async => json(_view(revealed: ++opens > 1)),
            'PUT /assignments/h1/my-feedback/response': (o) async => FakeResponse.error(409, code),
          },
          list: [_gated(opened: true)],
        );
        await bootApp(tester, api, location: '/courses/c1/assignments/h1', size: const Size(1280, 900));
        await tester.tap(find.byKey(const ValueKey('hw-ff-open')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('hw-ff-point-0')));
        await tester.enterText(find.byKey(const ValueKey('hw-ff-note')), _note);
        await tester.pump();
        final submit = find.byKey(const ValueKey('hw-ff-submit'));
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(api.calls('PUT', '/assignments/h1/my-feedback/open'), hasLength(2));
        expect(find.byKey(const ValueKey('hw-ff-submit')), findsNothing);
        expect(find.text('8 / 10 分'), findsOneWidget);
      });
    }

    testWidgets('once answered, the ordinary grade shows', (tester) async {
      final api = await studentApi(
        {},
        list: [
          _gated(opened: true, responded: true, grade: {'score': 8, 'feedback': _feedback, 'graded_at': 5}),
        ],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1');
      expect(find.byKey(const ValueKey('hw-ff-card')), findsNothing);
      expect(find.byKey(const ValueKey('hw-my-score')), findsOneWidget);
    });
  });

  group('staff', () {
    Map<String, Object?> closedScored({Map<String, Object?>? gate}) => {
      ...hwJson('h1', status: 'closed', maxScore: 10),
      'feedback_first': ?gate,
    };

    testWidgets('switch on from the assignment: a deadline and whether a revised file is allowed', (tester) async {
      Map<String, dynamic>? sent;
      final api = await staffApi(
        {
          'GET /assignments/h1/submissions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
          'GET /assignments/h1/feedback-first': (o) async => json(_overview(enabled: false)),
          'PUT /assignments/h1/feedback-first': (o) async {
            sent = bodyOf(o);
            return json(_overview(results: [_row('u2', 'not_opened')]));
          },
        },
        list: [closedScored()],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1');
      await tester.tap(find.byKey(const ValueKey('hw-feedback-first')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hw-ff-off-state')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('hw-ff-enable')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hw-ff-allow-revision')));
      await tester.pump();
      final before = DateTime.now().millisecondsSinceEpoch;
      await tester.tap(find.byKey(const ValueKey('hw-ff-enable-confirm')));
      await tester.pumpAndSettle();

      expect(sent!['allow_revision'], isTrue);
      // Seven days by default.
      expect(sent!['until'] as int, greaterThan(before + 6 * 86400000));
      expect(sent!['until'] as int, lessThan(before + 8 * 86400000));
      expect(find.byKey(const ValueKey('hw-ff-counts')), findsOneWidget);
      expect(find.text('學生u2'), findsOneWidget);
    });

    testWidgets('switching on before every submission is graded shows why it cannot', (tester) async {
      final api = await staffApi(
        {
          'GET /assignments/h1/feedback-first': (o) async => json(_overview(enabled: false, ungraded: 2)),
          'PUT /assignments/h1/feedback-first': (o) async => FakeResponse.error(409, 'hw.errRevealUngraded', extra: {'count': 2}),
        },
        list: [closedScored()],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1/feedback-first');
      expect(find.byKey(const ValueKey('hw-ff-ungraded')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hw-ff-enable')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hw-ff-enable-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('仍有已繳交的作業沒有分數或文字評語，全部批改完成後才能開啟回饋先行'), findsOneWidget);
    });

    testWidgets('follow the class: accept a response, remind, switch off', (tester) async {
      final resolved = <Map<String, dynamic>>[];
      var removed = false;
      var reminded = 0;
      final api = await staffApi(
        {
          'GET /assignments/h1/feedback-first': (o) async => json(
            removed
                ? _overview(enabled: false)
                : _overview(
                    results: [
                      _row('u2', 'responded', result: resolved.isEmpty ? null : 'accepted', revision: 'f7'),
                      _row('u3', 'opened'),
                    ],
                  ),
          ),
          'PUT /assignments/h1/feedback-first/replies/u2': (o) async {
            resolved.add(bodyOf(o));
            return json({'user_id': 'u2', 'result': 'accepted', 'resolved_at': 10});
          },
          'POST /assignments/h1/feedback-first/remind': (o) async {
            reminded++;
            return json({'students': 1, 'pushed': true});
          },
          'DELETE /assignments/h1/feedback-first': (o) async {
            removed = true;
            return FakeResponse(204, null);
          },
        },
        list: [
          closedScored(gate: {'until': _until, 'allow_revision': true}),
        ],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1/feedback-first');
      expect(find.text(_note), findsOneWidget);
      expect(find.text('修訂版.pdf'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('hw-ff-accept-u2')));
      await tester.pumpAndSettle();
      expect(resolved.single, {'result': 'accepted'});
      expect(find.byKey(const ValueKey('hw-ff-result-u2')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('hw-ff-remind')));
      await tester.pumpAndSettle();
      expect(reminded, 1);

      final off = find.byKey(const ValueKey('hw-ff-off'));
      await tester.ensureVisible(off);
      await tester.tap(off);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(removed, isTrue);
      expect(find.byKey(const ValueKey('hw-ff-off-state')), findsOneWidget);
    });
  });
}
