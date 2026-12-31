import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/uploads/file_source.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/page_name.dart';

const future = 4102444800000; // 2100-01-01
const past = 946684800000; // 2000-01-01

Map<String, Object?> hwJson(
  String id, {
  String title = '作業一',
  String status = 'published',
  String? stored,
  int? due = future,
  int rev = 2,
  bool staff = true,
  Map<String, Object?>? mine,
  num? maxScore,
  bool released = false,
  List<Map<String, Object?>> attachments = const [],
  int? filesExpireAt,
  bool filesExpired = false,
}) => {
  'id': id,
  'course_id': 'c1',
  'title': title,
  'body': '寫一篇心得',
  'due_at': due,
  'status': status,
  'attachments': attachments,
  'created_at': 1,
  'max_score': maxScore,
  'scores_released': released,
  'files_expire_at': ?filesExpireAt,
  if (filesExpireAt != null) 'files_expired': filesExpired,
  if (staff) ...{'rev': rev, 'stored_status': stored ?? status, 'updated_at': 1} else 'my_submission': mine,
};

Map<String, Object?> subJson(String uid, int seat, {String? fileId, num? score, String feedback = '', int? gradedAt}) => {
  'user_id': uid,
  'display_name': '學生$uid',
  'student_no': 'B$uid',
  'seat_no': seat,
  'submitted': fileId != null,
  if (fileId != null) ...{
    'file_id': fileId,
    'file_name': '報告.pdf',
    'size_bytes': 2048,
    'submitted_at': past,
    'version': 2,
    'score': score,
    'feedback': feedback,
    'graded_at': gradedAt,
  },
};

/// The two upload steps answering for file [fid].
Routes uploadRoutes(String fid, {List<Map<String, dynamic>>? tickets}) => {
  'POST /uploads': (o) async {
    tickets?.add(bodyOf(o));
    return json({'file_id': fid, 'upload_url': '/api/v1/uploads/$fid', 'upload_token': 'tok', 'expires_in': 900, 'max_bytes': 1}, 201);
  },
  'PUT /uploads/$fid': (o) async => json({'file_id': fid, 'size': 1}, 201),
};

Future<FakeApi> staffApi(Routes routes, {List<Map<String, Object?>>? list}) => signedInApi({
  ...courseRoutes(),
  'GET /courses/c1/assignments': (o) async => json({
    'results': list ?? [hwJson('h1')],
    'next_cursor': null,
  }),
  ...routes,
});

Future<FakeApi> studentApi(Routes routes, {required List<Map<String, Object?>> list}) => signedInApi({
  ...courseRoutes(detail: courseDetail(role: 'student')),
  'GET /courses/c1/assignments': (o) async => json({'results': list, 'next_cursor': null}),
  ...routes,
}, me: meJson(id: 's1', role: 'student', name: '小明'));

final pickOverride = filePickerFnProvider.overrideWithValue(
  (source, {imagesOnly = false}) async => PickedFile(
    file: XFile.fromData(Uint8List.fromList(List.filled(1500, 7)), name: '心得.pdf'),
    name: '心得.pdf',
    size: 1500,
  ),
);

final filesOverride = filesPickerFnProvider.overrideWithValue(
  () async => [
    PickedFile(
      file: XFile.fromData(Uint8List.fromList(List.filled(1500, 7)), name: '心得.pdf'),
      name: '心得.pdf',
      size: 1500,
    ),
  ],
);

void main() {
  group('staff', () {
    testWidgets('delete offers undo, which brings the row back', (tester) async {
      var list = [hwJson('h1')];
      final api = await staffApi({
        'DELETE /assignments/h1': (o) async {
          list = [];
          return const FakeResponse(204);
        },
        'POST /assignments/h1/restore': (o) async {
          list = [hwJson('h1')];
          return json(list.single);
        },
        'GET /assignments/h1/submissions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
      });
      api.routes['GET /courses/c1/assignments'] = (o) async => json({'results': list, 'next_cursor': null});
      await bootApp(tester, api, location: '/courses/c1/assignments', size: const Size(1280, 900));
      await tester.tap(find.text('作業一'));
      await tester.pumpAndSettle();
      final more = find.byKey(const ValueKey('hw-more'));
      if (more.evaluate().isNotEmpty) {
        await tester.tap(more);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('hw-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(find.text('作業一'), findsNothing);
      await tester.tap(find.text('復原'));
      await tester.pumpAndSettle();
      expect(api.calls('POST', '/assignments/h1/restore'), hasLength(1));
      expect(find.text('作業一'), findsOneWidget);
    });

    testWidgets('create: title, deadline, an uploaded attachment, publish', (tester) async {
      Map<String, dynamic>? created;
      final tickets = <Map<String, dynamic>>[];
      final api = await staffApi({
        ...uploadRoutes('f1', tickets: tickets),
        'POST /courses/c1/assignments': (o) async {
          created = bodyOf(o);
          return json(hwJson('h2', title: '作業二'), 201);
        },
      }, list: []);
      await bootApp(tester, api, location: '/courses/c1/assignments', size: const Size(1280, 900), extra: [pickOverride, filesOverride]);
      expect(find.byKey(const ValueKey('hw-empty')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hw-empty-new')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hw-due-field')).first, findsOneWidget); // a deadline by default
      await tester.enterText(find.byKey(const ValueKey('hw-title')), '作業二');
      await tester.tap(find.byKey(const ValueKey('hw-add-attachment')));
      await tester.pumpAndSettle();
      expect(find.text('1 KB · 上傳完成'), findsOneWidget);
      expect(tickets.single, containsPair('purpose', 'assignment_brief'));
      expect(api.calls('PUT', '/uploads/f1').single.headers['Authorization'], 'Upload tok');
      await tester.tap(find.byKey(const ValueKey('hw-save-publish')));
      await tester.pumpAndSettle();
      expect(created, containsPair('title', '作業二'));
      expect(created, containsPair('status', 'published'));
      expect(created, containsPair('attachment_ids', ['f1']));
      expect(created!['due_at'], isA<int>());
      expect(find.byKey(const ValueKey('hw-title')), findsNothing); // back on the list
    });

    testWidgets('create without a deadline as a draft; a missing title shows the field error', (tester) async {
      final bodies = <Map<String, dynamic>>[];
      final api = await staffApi({
        'POST /courses/c1/assignments': (o) async {
          bodies.add(bodyOf(o));
          return json(hwJson('h2', status: 'draft'), 201);
        },
      });
      await bootApp(tester, api, location: '/courses/c1/assignments/new');
      await tester.tap(find.byKey(const ValueKey('hw-has-due')));
      await tester.pumpAndSettle();
      expect(find.text('無期限'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hw-save-draft')));
      await tester.pumpAndSettle();
      // D51: validated on submit, before anything is sent.
      expect(find.text('此欄位為必填'), findsOneWidget);
      expect(bodies, isEmpty);
      await tester.enterText(find.byKey(const ValueKey('hw-title')), '草稿');
      await tester.tap(find.byKey(const ValueKey('hw-save-draft')));
      await tester.pumpAndSettle();
      expect(bodies.last, {'title': '草稿', 'body': '', 'due_at': null, 'status': 'draft', 'attachment_ids': <Object>[], 'max_score': null});
    });

    testWidgets('list → submissions: who submitted, when; download a file', (tester) async {
      final api = await staffApi({
        'GET /assignments/h1/submissions': (o) async => json({
          'results': [subJson('u1', 1, fileId: 'f9'), subJson('u2', 2)],
          'next_cursor': null,
        }),
        'POST /uploads/f9/download-url': (o) async => json({'url': '/api/v1/files/f9?t=dl', 'expires_in': 300}),
        'GET /files/f9?t=dl': (o) async => const FakeResponse(200, null, {}, [1, 2, 3]),
      });
      await bootApp(tester, api, location: '/courses/c1/assignments', size: const Size(1280, 900));
      expect(find.text('作業一'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hw-h1')));
      await tester.pumpAndSettle();
      expect(find.text('已繳 1 / 2 人 · 已批改 0 / 1 份'), findsOneWidget);
      expect(find.text('1 Bu1 學生u1'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('sub-u1')), matching: find.textContaining('報告.pdf · 2 KB')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('sub-u1')), matching: find.textContaining('（第 2 版）')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('sub-u2')), matching: find.text('未繳交')), findsOneWidget);
      expect(find.byKey(const ValueKey('sub-download-u2')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('sub-download-u1')));
      await tester.pumpAndSettle();
      expect(api.saved.single.name, '報告.pdf');
      expect(api.saved.single.bytes, [1, 2, 3]);
      expect(find.text('已下載 報告.pdf'), findsOneWidget);
    });

    testWidgets('wide: the list stays beside the opened assignment; compact still opens a page', (tester) async {
      final api = await staffApi({
        'GET /assignments/h1/submissions': (o) async => json({
          'results': [subJson('u1', 1)],
          'next_cursor': null,
        }),
      });
      await bootApp(tester, api, location: '/courses/c1/assignments', size: const Size(1280, 900));
      expect(find.text('請選擇一份作業以查看內容'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hw-h1')));
      await tester.pumpAndSettle();
      expect(find.text('請選擇一份作業以查看內容'), findsNothing);
      expect(find.byKey(const ValueKey('sub-u1')), findsOneWidget);
      expect(find.byKey(const ValueKey('hw-h1')), findsOneWidget);
      expect(find.byKey(const ValueKey('hw-new')), findsOneWidget);
      expect(find.byKey(const ValueKey('back-to-courses')), findsOneWidget); // only the course's own back button
    });

    testWidgets('publish a draft; close an open one after confirming', (tester) async {
      final patches = <Map<String, dynamic>>[];
      final api = await staffApi(
        {
          'GET /assignments/h1/submissions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
          'GET /assignments/h2/submissions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
          'PATCH /assignments/h1': (o) async {
            patches.add(bodyOf(o));
            return json(hwJson('h1'));
          },
          'PATCH /assignments/h2': (o) async {
            patches.add(bodyOf(o));
            return json(hwJson('h2', status: 'closed'));
          },
        },
        list: [
          hwJson('h1', status: 'draft', rev: 4),
          hwJson('h2', rev: 7),
        ],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1');
      expect(find.byKey(const ValueKey('hw-close')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('hw-publish')));
      await tester.pumpAndSettle();
      expect(patches.last, {'rev': 4, 'status': 'published'});

      await bootApp(tester, api, location: '/courses/c1/assignments/h2');
      expect(find.byKey(const ValueKey('hw-publish')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('hw-close')));
      await tester.pumpAndSettle();
      expect(find.text('關閉後，學生將無法繳交。確定要關閉嗎？'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(patches.last, {'rev': 7, 'status': 'closed'});
    });

    testWidgets('submitted files: the removal date shows; staff can keep them another year; removed ones say so', (tester) async {
      var kept = 0;
      final api = await staffApi(
        {
          'GET /assignments/h1/submissions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
          'GET /assignments/h2/submissions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
          'POST /assignments/h1/keep-files': (o) async {
            kept++;
            return json({'files_expire_at': 1893456000000, 'files_expired': false});
          },
        },
        list: [hwJson('h1', filesExpireAt: 1814000000000), hwJson('h2', filesExpireAt: 1814000000000, filesExpired: true)],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1');
      expect(find.byKey(const ValueKey('hw-files-expiry')), findsOneWidget);
      expect(find.textContaining('繳交的檔案保存至 2027-06-'), findsOneWidget);
      expect(find.byKey(const ValueKey('hw-keep-files')), findsNothing); // inside the more-options menu
      await tester.tap(find.byKey(const ValueKey('hw-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hw-keep-files')));
      await tester.pumpAndSettle();
      expect(kept, 1);

      await bootApp(tester, api, location: '/courses/c1/assignments/h2');
      expect(find.text('繳交的檔案已超過保存期限而刪除（成績與評語保留）'), findsOneWidget);
      expect(find.byKey(const ValueKey('hw-more')), findsNothing);
    });

    testWidgets('edit: keep an attachment, drop the deadline; a stale rev shows the conflict', (tester) async {
      final patches = <Map<String, dynamic>>[];
      final api = await staffApi(
        {
          'PATCH /assignments/h1': (o) async {
            patches.add(bodyOf(o));
            return patches.length == 1 ? FakeResponse.error(409, 'common.errConflict') : json(hwJson('h1'));
          },
        },
        list: [
          hwJson(
            'h1',
            rev: 3,
            attachments: [
              {'file_id': 'a1', 'name': '題目.pdf', 'content_type': 'application/pdf'},
              {'file_id': 'a2', 'name': '範例.zip', 'content_type': 'application/zip'},
            ],
          ),
        ],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1/edit');
      expect(find.text('題目.pdf'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('hw-title')), '作業一（修訂）');
      await tester.tap(find.byKey(const ValueKey('hw-kept-remove-a2')));
      await tester.tap(find.byKey(const ValueKey('hw-has-due')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hw-save-publish')), findsNothing); // already published
      await tester.tap(find.byKey(const ValueKey('hw-save')));
      await tester.pumpAndSettle();
      expect(find.text('資料已被其他人修改，請重新載入'), findsOneWidget);
      expect(patches.single, {
        'rev': 3,
        'title': '作業一（修訂）',
        'body': '寫一篇心得',
        'due_at': null,
        'attachment_ids': ['a1'],
        'max_score': null,
      });
      await tester.tap(find.byKey(const ValueKey('hw-save')));
      await tester.pumpAndSettle();
      expect(patches, hasLength(2));
      expect(find.byKey(const ValueKey('hw-title')), findsNothing);
    });

    testWidgets('a closed assignment saved with a later deadline is reopened', (tester) async {
      Map<String, dynamic>? patch;
      final api = await staffApi(
        {
          'PATCH /assignments/h1': (o) async {
            patch = bodyOf(o);
            return json(hwJson('h1'));
          },
        },
        list: [hwJson('h1', status: 'closed', stored: 'published', due: past)],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1/edit');
      expect(find.byKey(const ValueKey('hw-due-past')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hw-has-due'))); // no deadline any more
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hw-save')));
      await tester.pumpAndSettle();
      expect(patch, containsPair('status', 'published'));
      expect(patch, containsPair('due_at', null));
    });
  });

  group('grading (T-HW-03)', () {
    testWidgets('the editor sets full marks; zero is refused before saving', (tester) async {
      Map<String, dynamic>? created;
      final api = await staffApi({
        'POST /courses/c1/assignments': (o) async {
          created = bodyOf(o);
          return json(hwJson('h2', maxScore: 20), 201);
        },
      });
      await bootApp(tester, api, location: '/courses/c1/assignments/new');
      await tester.enterText(find.byKey(const ValueKey('hw-title')), '報告');
      expect(find.byKey(const ValueKey('hw-max-score')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('hw-scored')));
      await tester.pumpAndSettle();
      // Entered with a tap, the 100 is selected: typing replaces it. A second tap places the cursor.
      final score = find.descendant(of: find.byKey(const ValueKey('hw-max-score')), matching: find.byType(EditableText));
      TextSelection selection() => tester.widget<EditableText>(score).controller.selection;
      await tester.tap(find.byKey(const ValueKey('hw-max-score')));
      await tester.pumpAndSettle();
      expect(selection(), const TextSelection(baseOffset: 0, extentOffset: 3));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('hw-max-score')));
      await tester.pumpAndSettle();
      expect(selection().isCollapsed, isTrue);
      await tester.enterText(find.byKey(const ValueKey('hw-max-score')), '0');
      await tester.pumpAndSettle();
      // D51: the error shows on the submit attempt, and nothing is sent.
      await tester.tap(find.byKey(const ValueKey('hw-save-publish')));
      await tester.pumpAndSettle();
      expect(find.text('滿分需大於 0、最多 1000，最多兩位小數'), findsOneWidget);
      expect(created, isNull);
      await tester.enterText(find.byKey(const ValueKey('hw-max-score')), '20');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hw-save-publish')));
      await tester.pumpAndSettle();
      expect(created, containsPair('max_score', 20.0));
    });

    for (final size in [const Size(400, 800), const Size(1280, 900)]) {
      testWidgets('grade a submission with feedback, then release the grades (${size.width.toInt()} wide)', (tester) async {
        final grades = <Map<String, dynamic>>[];
        final patches = <Map<String, dynamic>>[];
        final api = await staffApi(
          {
            'GET /assignments/h1/submissions': (o) async => json({
              'results': [subJson('u1', 1, fileId: 'f9'), subJson('u2', 2)],
              'next_cursor': null,
            }),
            'PUT /assignments/h1/submissions/u1/grade': (o) async {
              grades.add(bodyOf(o));
              return json({'user_id': 'u1', 'score': 8.5, 'feedback': '結構清楚', 'graded_at': future});
            },
            'PATCH /assignments/h1': (o) async {
              patches.add(bodyOf(o));
              return json(hwJson('h1', maxScore: 10, released: true));
            },
          },
          list: [hwJson('h1', maxScore: 10, rev: 5)],
        );
        await bootApp(tester, api, location: '/courses/c1/assignments/h1', size: size);
        expect(find.textContaining('滿分 10 分'), findsOneWidget);
        expect(find.text('成績尚未公布，學生無法查看'), findsOneWidget);
        expect(find.descendant(of: find.byKey(const ValueKey('sub-u1')), matching: find.textContaining('未批改')), findsOneWidget);
        expect(find.byKey(const ValueKey('sub-grade-u2')), findsNothing); // nothing handed in

        await tester.tap(find.byKey(const ValueKey('sub-grade-u1')));
        await tester.pumpAndSettle();
        expect(find.text('批改：1 Bu1 學生u1'), findsOneWidget);
        await tester.enterText(find.byKey(const ValueKey('hw-grade-score')), '11');
        await tester.pumpAndSettle();
        expect(find.text('分數需介於 0 與滿分之間'), findsOneWidget);
        await tester.enterText(find.byKey(const ValueKey('hw-grade-score')), '8.5');
        await tester.enterText(find.byKey(const ValueKey('hw-grade-feedback')), '結構清楚');
        await tester.pumpAndSettle();
        // Esc or a tap outside asks before dropping what was typed.
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        await tester.tap(find.text('取消').last);
        await tester.pumpAndSettle();
        expect(find.text('結構清楚'), findsOneWidget);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('hw-grade-save')));
        await tester.pumpAndSettle();
        expect(grades.single, {'score': 8.5, 'feedback': '結構清楚', 'version': 2});
        expect(find.descendant(of: find.byKey(const ValueKey('sub-u1')), matching: find.textContaining('8.5 / 10 分')), findsOneWidget);
        expect(find.textContaining('已批改 1 / 1 份'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('hw-release')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();
        expect(patches.single, {'rev': 5, 'scores_released': true});
      });
    }

    testWidgets('an emptied grade is not graded again; releasing warns about ungraded submissions', (tester) async {
      final api = await staffApi(
        {
          'GET /assignments/h1/submissions': (o) async => json({
            'results': [subJson('u1', 1, fileId: 'f9', score: 4, gradedAt: past)],
            'next_cursor': null,
          }),
          'PUT /assignments/h1/submissions/u1/grade': (o) async =>
              json({'user_id': 'u1', 'score': null, 'feedback': '', 'graded_at': null}),
        },
        list: [hwJson('h1', maxScore: 10)],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1');
      expect(find.textContaining('已批改 1 / 1 份'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sub-grade-u1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('hw-grade-score')), '');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hw-grade-save')));
      await tester.pumpAndSettle();
      expect(find.textContaining('已批改 0 / 1 份'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('sub-u1')), matching: find.textContaining('未批改')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('hw-release')));
      await tester.pumpAndSettle();
      expect(find.textContaining('仍有 1 份已繳交但未批改'), findsOneWidget);
      // How the course grade is shown could not be read: nothing is said about it.
      expect(find.textContaining('學生目前無法查看平時成績'), findsNothing);
    });

    for (final visible in [false, true]) {
      testWidgets('releasing says that the course grade is hidden: ${!visible}', (tester) async {
        final api = await staffApi(
          {
            'GET /assignments/h1/submissions': (o) async => json({'results': <Object>[], 'next_cursor': null}),
            'GET /courses/c1/grade-scheme': (o) async => json({'visible_to_students': visible, 'rev': 1}),
          },
          list: [hwJson('h1', maxScore: 10)],
        );
        await bootApp(tester, api, location: '/courses/c1/assignments/h1');
        await tester.tap(find.byKey(const ValueKey('hw-release')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('confirm-ok')), findsOneWidget);
        expect(find.textContaining('學生目前無法查看平時成績'), visible ? findsNothing : findsOneWidget);
      });
    }

    testWidgets('a server-side rejection shows on the score field', (tester) async {
      final api = await staffApi(
        {
          'GET /assignments/h1/submissions': (o) async => json({
            'results': [subJson('u1', 1, fileId: 'f9', score: 4, gradedAt: past)],
            'next_cursor': null,
          }),
          'PUT /assignments/h1/submissions/u1/grade': (o) async => FakeResponse.error(409, 'hw.errNotSubmitted'),
        },
        list: [hwJson('h1', maxScore: 10)],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1');
      expect(find.descendant(of: find.byKey(const ValueKey('sub-u1')), matching: find.textContaining('4 / 10 分')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sub-grade-u1')));
      await tester.pumpAndSettle();
      expect(find.text('4'), findsOneWidget); // the current score is prefilled
      await tester.tap(find.byKey(const ValueKey('hw-grade-save')));
      await tester.pumpAndSettle();
      expect(find.text('學生尚未繳交，無法批改'), findsOneWidget);
    });

    testWidgets('turning grading off asks first when scores exist (they come back when it is turned on again)', (tester) async {
      final patches = <Map<String, dynamic>>[];
      var scored = true;
      final api = await staffApi(
        {
          'GET /assignments/h1/submissions': (o) async => json({
            'results': [subJson('u1', 1, fileId: 'f9', score: scored ? 7 : null, gradedAt: scored ? past : null)],
            'next_cursor': null,
          }),
          'PATCH /assignments/h1': (o) async {
            patches.add(bodyOf(o));
            return json(hwJson('h1'));
          },
        },
        list: [hwJson('h1', maxScore: 10, rev: 3)],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1/edit');
      await tester.tap(find.byKey(const ValueKey('hw-scored')));
      await tester.pumpAndSettle();
      expect(find.text('關閉批改？'), findsOneWidget);
      expect(find.textContaining('重新開啟批改，原本的分數會恢復'), findsOneWidget);
      // Cancel: grading stays on.
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hw-max-score')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hw-scored')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hw-max-score')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('hw-save')));
      await tester.pumpAndSettle();
      expect(patches.single, containsPair('max_score', null));

      // No scores given yet: no question.
      scored = false;
      await bootApp(tester, api, location: '/courses/c1/assignments/h1/edit');
      await tester.tap(find.byKey(const ValueKey('hw-scored')));
      await tester.pumpAndSettle();
      expect(find.text('關閉批改？'), findsNothing);
      expect(find.byKey(const ValueKey('hw-max-score')), findsNothing);
    });

    testWidgets('a resubmission after grading needs regrading', (tester) async {
      final staff = await staffApi(
        {
          'GET /assignments/h1/submissions': (o) async => json({
            // Handed in (past) after being graded (earlier still).
            'results': [subJson('u1', 1, fileId: 'f9', score: 7, gradedAt: past - 1000)],
            'next_cursor': null,
          }),
        },
        list: [hwJson('h1', maxScore: 10)],
      );
      await bootApp(tester, staff, location: '/courses/c1/assignments/h1');
      expect(find.descendant(of: find.byKey(const ValueKey('sub-u1')), matching: find.textContaining('學生於批改後重新繳交，待重新批改')), findsOneWidget);
      expect(find.byKey(const ValueKey('sub-regrade-icon-u1')), findsOneWidget);
      expect(find.byKey(const ValueKey('sub-regrade-note')), findsOneWidget);
    });

    testWidgets('a grade given before the latest submission says it is for the earlier one', (tester) async {
      final student = await studentApi(
        {},
        list: [
          hwJson(
            'h1',
            staff: false,
            maxScore: 10,
            released: true,
            mine: {
              'file_id': 'f5',
              'submitted_at': past,
              'version': 2,
              'grade': {'score': 7, 'feedback': '', 'graded_at': past - 1000},
            },
          ),
          hwJson(
            'h2',
            staff: false,
            maxScore: 10,
            released: true,
            mine: {
              'file_id': 'f6',
              'submitted_at': past,
              'version': 1,
              'grade': {'score': 8, 'feedback': '', 'graded_at': past + 1000},
            },
          ),
        ],
      );
      await bootApp(tester, student, location: '/courses/c1/assignments/h1');
      expect(find.text('7 / 10 分'), findsOneWidget);
      expect(find.byKey(const ValueKey('hw-grade-previous')), findsOneWidget);
      await bootApp(tester, student, location: '/courses/c1/assignments/h2');
      expect(find.byKey(const ValueKey('hw-grade-previous')), findsNothing);
    });

    testWidgets('student: one assignment shows its own title, no 「作業」 above it; a missing one keeps the name', (tester) async {
      final semantics = tester.ensureSemantics();
      final api = await studentApi({}, list: [hwJson('h1', staff: false)]);
      await bootApp(tester, api, location: '/courses/c1/assignments/h1');
      expect(find.text('作業一'), findsOneWidget);
      expectNamedNotShown(tester, '作業');
      await bootApp(tester, api, location: '/courses/c1/assignments/gone');
      expect(find.byKey(const ValueKey('hw-missing')), findsOneWidget);
      expectNamedNotShown(tester, '作業');
      semantics.dispose();
    });

    testWidgets('student: score and feedback once released; a note before that', (tester) async {
      final api = await studentApi(
        {},
        list: [
          hwJson(
            'h1',
            staff: false,
            maxScore: 10,
            released: true,
            mine: {
              'file_id': 'f5',
              'submitted_at': past,
              'version': 1,
              'grade': {'score': 9, 'feedback': '很好', 'graded_at': past},
            },
          ),
          hwJson('h2', staff: false, maxScore: 10, mine: {'file_id': 'f6', 'submitted_at': past, 'version': 1, 'grade': null}),
          hwJson(
            'h3',
            staff: false,
            maxScore: 10,
            released: true,
            mine: {'file_id': 'f7', 'submitted_at': past, 'version': 1, 'grade': null},
          ),
        ],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1');
      expect(find.byKey(const ValueKey('hw-my-grade')), findsOneWidget);
      expect(find.text('9 / 10 分'), findsOneWidget);
      expect(find.text('很好'), findsOneWidget);

      await bootApp(tester, api, location: '/courses/c1/assignments/h2');
      expect(find.byKey(const ValueKey('hw-my-grade')), findsNothing);
      expect(find.text('教師公布成績後，此處將顯示分數與評語。'), findsOneWidget);

      // Released, but this submission is not graded yet: no "once released" note.
      await bootApp(tester, api, location: '/courses/c1/assignments/h3');
      expect(find.byKey(const ValueKey('hw-grade-not-yet')), findsOneWidget);
      expect(find.text('教師公布成績後，此處將顯示分數與評語。'), findsNothing);
    });
  });

  group('student', () {
    testWidgets('upload, then re-upload: the new file replaces the old one', (tester) async {
      final submits = <Map<String, dynamic>>[];
      final tickets = <Map<String, dynamic>>[];
      var fid = 0;
      final api = await studentApi(
        {
          'POST /uploads': (o) async {
            tickets.add(bodyOf(o));
            fid++;
            return json({'file_id': 'f$fid', 'upload_url': '/api/v1/uploads/f$fid', 'upload_token': 'tok$fid', 'expires_in': 900}, 201);
          },
          'PUT /uploads/f1': (o) async => json({'file_id': 'f1'}, 201),
          'PUT /uploads/f2': (o) async => json({'file_id': 'f2'}, 201),
          'PUT /assignments/h1/my-submission': (o) async {
            submits.add(bodyOf(o));
            return json({'file_id': (bodyOf(o)['file_ids'] as List).first, 'version': submits.length, 'replaced': submits.length > 1});
          },
        },
        list: [hwJson('h1', staff: false)],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments', extra: [pickOverride, filesOverride]);
      expect(find.byKey(const ValueKey('hw-new')), findsNothing);
      expect(find.textContaining('未繳交'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hw-h1')));
      await tester.pumpAndSettle();
      expect(find.text('繳交作業'), findsOneWidget);
      expect(find.textContaining('單檔上限 95 MB'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hw-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('檔案'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hw-staged-f1')), findsOneWidget);
      expect(submits, isEmpty); // nothing is handed in until submit
      await tester.tap(find.byKey(const ValueKey('hw-submit')));
      await tester.pumpAndSettle();
      expect(tickets.single, {
        'purpose': 'assignment_submission',
        'course_id': 'c1',
        'content_type': 'application/pdf',
        'size': 1500,
        'name': '心得.pdf',
      });
      expect(submits.single, {
        'file_ids': ['f1'],
      });
      expect(find.byKey(const ValueKey('hw-my-submission')), findsOneWidget);
      expect(find.textContaining('（第 1 版）'), findsOneWidget);
      expect(find.text('重新繳交'), findsOneWidget);
      expect(find.textContaining('取代前一次繳交的內容'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('hw-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('檔案'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hw-submit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(submits.last, {
        'file_ids': ['f2'],
      });
      expect(find.textContaining('（第 2 版）'), findsOneWidget);
    });

    testWidgets('past the deadline: missed, no upload (D-15)', (tester) async {
      final api = await studentApi(
        {},
        list: [hwJson('h1', staff: false, status: 'closed', due: past)],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments');
      expect(find.textContaining('逾期未繳'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hw-h1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hw-past-due')), findsOneWidget);
      expect(find.text('已超過繳交期限，無法再上傳'), findsOneWidget);
      expect(find.byKey(const ValueKey('hw-add')), findsNothing);
    });

    testWidgets('a submission kept from before stays downloadable after the deadline', (tester) async {
      final api = await studentApi(
        {
          'POST /uploads/f5/download-url': (o) async => json({'url': '/api/v1/files/f5?t=x', 'expires_in': 300}),
          'GET /files/f5?t=x': (o) async => const FakeResponse(200, null, {}, [9]),
        },
        list: [
          hwJson('h1', staff: false, status: 'closed', due: past, mine: {'file_id': 'f5', 'submitted_at': past, 'version': 3}),
        ],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1');
      expect(find.byKey(const ValueKey('hw-my-submission')), findsOneWidget);
      expect(find.byKey(const ValueKey('hw-add')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('hw-my-download')));
      await tester.pumpAndSettle();
      expect(api.saved.single.bytes, [9]);
    });

    testWidgets('the deadline passing while the page is open: 403 hw.errPastDue locks the page', (tester) async {
      final api = await studentApi(
        {...uploadRoutes('f1'), 'PUT /assignments/h1/my-submission': (o) async => FakeResponse.error(403, 'hw.errPastDue')},
        list: [hwJson('h1', staff: false)],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1', extra: [pickOverride, filesOverride]);
      await tester.tap(find.byKey(const ValueKey('hw-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('檔案'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hw-submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('error-banner')), findsOneWidget);
      expect(find.text('已超過繳交期限'), findsOneWidget);
      expect(find.byKey(const ValueKey('hw-past-due')), findsOneWidget);
      expect(find.byKey(const ValueKey('hw-add')), findsNothing);
    });

    testWidgets('several files are staged, one can be removed, and one submit hands in the rest', (tester) async {
      final bodies = <Map<String, dynamic>>[];
      var n = 0;
      final api = await studentApi(
        {
          'POST /uploads': (o) async {
            n++;
            return json({'file_id': 'f$n', 'upload_url': '/api/v1/uploads/f$n', 'upload_token': 'tok$n', 'expires_in': 900}, 201);
          },
          'PUT /uploads/f1': (o) async => json({'file_id': 'f1'}, 201),
          'PUT /uploads/f2': (o) async => json({'file_id': 'f2'}, 201),
          'PUT /assignments/h1/my-submission': (o) async {
            bodies.add(bodyOf(o));
            return json({'file_id': 'f2', 'version': 1});
          },
        },
        list: [hwJson('h1', staff: false)],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1', extra: [pickOverride, filesOverride]);
      await tester.tap(find.byKey(const ValueKey('hw-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('檔案'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hw-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('檔案'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hw-staged-f1')), findsOneWidget);
      expect(find.byKey(const ValueKey('hw-staged-f2')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hw-staged-remove-f1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hw-staged-f1')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('hw-submit')));
      await tester.pumpAndSettle();
      expect(bodies.single, {
        'file_ids': ['f2'],
      });
      expect(find.byKey(const ValueKey('hw-staged-f2')), findsNothing);
    });

    testWidgets('files picked together are all staged', (tester) async {
      var n = 0;
      final api = await studentApi(
        {
          'POST /uploads': (o) async {
            n++;
            return json({'file_id': 'f$n', 'upload_url': '/api/v1/uploads/f$n', 'upload_token': 'tok$n', 'expires_in': 900}, 201);
          },
          'PUT /uploads/f1': (o) async => json({'file_id': 'f1'}, 201),
          'PUT /uploads/f2': (o) async => json({'file_id': 'f2'}, 201),
        },
        list: [hwJson('h1', staff: false)],
      );
      final two = filesPickerFnProvider.overrideWithValue(
        () async => [
          for (final name in ['a.pdf', 'b.pdf'])
            PickedFile(
              file: XFile.fromData(Uint8List.fromList(List.filled(1500, 7)), name: name),
              name: name,
              size: 1500,
            ),
        ],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1', extra: [pickOverride, two]);
      await tester.tap(find.byKey(const ValueKey('hw-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('檔案'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hw-staged-f1')), findsOneWidget);
      expect(find.byKey(const ValueKey('hw-staged-f2')), findsOneWidget);
    });

    testWidgets('a failed attach is retried without uploading again', (tester) async {
      var attempts = 0;
      final api = await studentApi(
        {
          ...uploadRoutes('f1'),
          'PUT /assignments/h1/my-submission': (o) async =>
              ++attempts == 1 ? FakeResponse.error(503, 'common.errUnavailable') : json({'file_id': 'f1', 'version': 1}),
        },
        list: [hwJson('h1', staff: false)],
      );
      await bootApp(tester, api, location: '/courses/c1/assignments/h1', extra: [pickOverride, filesOverride]);
      await tester.tap(find.byKey(const ValueKey('hw-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('檔案'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hw-submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('error-banner')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hw-submit')));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(api.calls('PUT', '/uploads/f1'), hasLength(1));
      expect(find.byKey(const ValueKey('hw-my-submission')), findsOneWidget);
    });
  });
}
