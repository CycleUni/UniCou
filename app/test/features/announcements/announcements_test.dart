import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/features/announcements/announcement_detail.dart';
import 'package:unicou_app/features/announcements/announcement_models.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/uploads/file_source.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/page_name.dart';
import '../../helpers/pump.dart';

const t0 = 1767225600000; // 2026-01-01

Map<String, Object?> annJson(
  String id, {
  String title = '期中考延期',
  bool read = false,
  int rev = 1,
  bool staff = true,
  List<Map<String, Object?>> attachments = const [],
}) => {
  'id': id,
  'course_id': 'c1',
  'title': title,
  'body': '期中考改到下週二',
  'author': {'id': 'u1', 'display_name': '王老師'},
  'published_at': t0,
  'updated_at': t0,
  'edited': false,
  'is_read': read,
  'attachments': attachments,
  if (staff) 'rev': rev,
};

const pdfAttachment = {'file_id': 'f9', 'name': '考試範圍.pdf', 'content_type': 'application/pdf', 'size_bytes': 2048};

Future<FakeApi> studentApi(Routes routes, {required List<Map<String, Object?>> list, int unread = 1}) => signedInApi({
  ...courseRoutes(detail: courseDetail(role: 'student')),
  'GET /courses/c1/announcements': (o) async => json({'results': list, 'next_cursor': null, 'unread_count': unread}),
  ...routes,
}, me: meJson(id: 's1', role: 'student', name: '小明'));

Future<FakeApi> staffApi(Routes routes, {List<Map<String, Object?>>? list}) => signedInApi({
  ...courseRoutes(),
  'GET /courses/c1/announcements': (o) async => json({
    'results': list ?? [annJson('n1', read: true)],
    'next_cursor': null,
    'unread_count': 0,
  }),
  ...routes,
});

final _pdf = Uint8List.fromList([...utf8.encode('%PDF-1.4\n'), ...List.filled(1491, 32)]);

final pickOverride = filePickerFnProvider.overrideWithValue(
  (source, {imagesOnly = false}) async => PickedFile(
    file: XFile.fromData(_pdf, name: '範圍.pdf'),
    name: '範圍.pdf',
    size: _pdf.length,
  ),
);

/// The two upload steps answering for file [fid].
Routes uploadRoutes(String fid, {List<Map<String, dynamic>>? tickets}) => {
  'POST /uploads': (o) async {
    tickets?.add(bodyOf(o));
    return json({'file_id': fid, 'upload_url': '/api/v1/uploads/$fid', 'upload_token': 'tok', 'expires_in': 900, 'max_bytes': 1}, 201);
  },
  'PUT /uploads/$fid': (o) async => json({'file_id': fid, 'size': 1}, 201),
};

void main() {
  group('student (S-FBK-01)', () {
    testWidgets('one announcement: its own title, no 「公告」 above it', (tester) async {
      final semantics = tester.ensureSemantics();
      final api = await studentApi({'GET /announcements/n1': (o) async => json(annJson('n1', staff: false, read: true))}, list: []);
      await bootApp(tester, api, location: '/courses/c1/announcements/n1');
      expect(find.byKey(const ValueKey('ann-view-title')), findsOneWidget);
      expectNamedNotShown(tester, '公告');
      semantics.dispose();
    });

    testWidgets('unread badge on the tab; opening an announcement marks it read', (tester) async {
      var unread = 1;
      final api = await studentApi({
        'GET /courses/c1/announcements': (o) async => json({
          'results': [annJson('n1', staff: false, read: unread == 0)],
          'next_cursor': null,
          'unread_count': unread,
        }),
        'GET /announcements/n1': (o) async => json(annJson('n1', staff: false, read: unread == 0, attachments: [pdfAttachment])),
        'PUT /announcements/n1/read': (o) async {
          unread = 0;
          return const FakeResponse(204, null);
        },
      }, list: []);
      await bootApp(tester, api, location: '/courses/c1/announcements');
      expect(find.byKey(const ValueKey('nav-badge-公告')), findsOneWidget);
      expect(find.byKey(const ValueKey('ann-unread-n1')), findsOneWidget);
      expect(find.byKey(const ValueKey('ann-new')), findsNothing); // staff only
      expect(find.text('全部標為已讀（1）'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('ann-n1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ann-view-n1')), findsOneWidget);
      expect(find.text('期中考改到下週二'), findsOneWidget);
      expect(find.byKey(const ValueKey('ann-attachment-f9')), findsOneWidget);
      expect(find.text('2 KB'), findsOneWidget);
      expect(find.byKey(const ValueKey('ann-edit')), findsNothing);
      expect(api.calls('PUT', '/announcements/n1/read'), hasLength(1));

      await tester.tap(find.byType(UBackButton).last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ann-unread-n1')), findsNothing);
      expect(find.byKey(const ValueKey('nav-badge-公告')), findsNothing);
    });

    testWidgets('mark all read', (tester) async {
      final api = await studentApi(
        {'PUT /courses/c1/announcements/read': (o) async => const FakeResponse(204, null)},
        list: [
          annJson('n1', staff: false),
          annJson('n2', title: '停課通知', staff: false),
        ],
        unread: 2,
      );
      await bootApp(tester, api, location: '/courses/c1/announcements');
      expect(find.byKey(const ValueKey('ann-unread-n2')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ann-read-all')));
      await tester.pumpAndSettle();
      expect(api.calls('PUT', '/courses/c1/announcements/read'), hasLength(1));
      expect(find.byKey(const ValueKey('ann-unread-n1')), findsNothing);
      expect(find.byKey(const ValueKey('ann-unread-n2')), findsNothing);
      expect(find.byKey(const ValueKey('ann-read-all')), findsNothing);
      expect(find.byKey(const ValueKey('nav-badge-公告')), findsNothing);
    });

    testWidgets('empty list', (tester) async {
      final api = await studentApi({}, list: [], unread: 0);
      await bootApp(tester, api, location: '/courses/c1/announcements');
      expect(find.text('尚無公告'), findsOneWidget);
    });

    testWidgets('cursor paging loads the next page', (tester) async {
      final cursors = <Object?>[];
      final api = await studentApi({
        'GET /courses/c1/announcements': (o) async {
          final cursor = o.queryParameters['cursor'];
          cursors.add(cursor);
          if (o.queryParameters['limit'] == 1) return json({'results': <Object>[], 'next_cursor': null, 'unread_count': 0});
          return cursor == null
              ? json({
                  'results': [annJson('n1', staff: false, read: true)],
                  'next_cursor': 'cur2',
                  'unread_count': 0,
                })
              : json({
                  'results': [annJson('n2', title: '第二頁的公告', staff: false, read: true)],
                  'next_cursor': null,
                  'unread_count': 0,
                });
        },
      }, list: []);
      await bootApp(tester, api, location: '/courses/c1/announcements');
      expect(find.text('第二頁的公告'), findsOneWidget);
      expect(cursors, contains('cur2'));
    });
  });

  group('staff (T-FBK-01)', () {
    testWidgets('post with a PDF attachment', (tester) async {
      Map<String, dynamic>? created;
      final tickets = <Map<String, dynamic>>[];
      final api = await staffApi({
        ...uploadRoutes('f1', tickets: tickets),
        'POST /courses/c1/announcements': (o) async {
          created = bodyOf(o);
          return json(annJson('n2', title: '停課通知', read: true), 201);
        },
      }, list: []);
      await bootApp(tester, api, location: '/courses/c1/announcements', extra: [pickOverride]);
      expect(find.byKey(const ValueKey('ann-empty')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ann-empty-new')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('ann-title')), '停課通知');
      await tester.enterText(find.byKey(const ValueKey('ann-body')), '下週停課一次');
      await tester.tap(find.byKey(const ValueKey('ann-add-attachment')));
      await tester.pumpAndSettle();
      expect(tickets.single, containsPair('purpose', 'announcement'));
      expect(tickets.single, containsPair('content_type', 'application/pdf'));
      await tester.tap(find.byKey(const ValueKey('ann-save')));
      await tester.pumpAndSettle();
      expect(created, {
        'title': '停課通知',
        'body': '下週停課一次',
        'attachment_ids': ['f1'],
      });
      expect(find.byKey(const ValueKey('ann-title')), findsNothing); // back on the list
      expect(find.text('已發布公告'), findsOneWidget);
    });

    testWidgets('a missing title shows the field error', (tester) async {
      final api = await staffApi({
        'POST /courses/c1/announcements': (o) async => FakeResponse.error(
          400,
          'common.errValidation',
          extra: {
            'fields': {'title': 'announce.validation.titleRequired'},
          },
        ),
      }, list: []);
      await bootApp(tester, api, location: '/courses/c1/announcements/new');
      await tester.tap(find.byKey(const ValueKey('ann-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ann-title')), findsOneWidget);
      // D51: validated on submit, before anything is sent.
      expect(find.text('此欄位為必填'), findsOneWidget);
      expect(api.calls('POST', '/courses/c1/announcements'), isEmpty);
    });

    testWidgets('edit: a stale rev offers overwrite, which resends with the server rev', (tester) async {
      final patches = <Map<String, dynamic>>[];
      var serverRev = 1;
      final api = await staffApi({
        'GET /announcements/n1': (o) async => json(annJson('n1', read: true, rev: serverRev, attachments: [pdfAttachment])),
        'PATCH /announcements/n1': (o) async {
          final b = bodyOf(o);
          patches.add(b);
          if (patches.length == 1) {
            serverRev = 4; // someone else saved meanwhile
            return FakeResponse.error(409, 'common.errConflict', extra: {'current_rev': 1});
          }
          return json(annJson('n1', title: b['title'] as String, read: true, rev: 5));
        },
      });
      final c = await bootApp(tester, api, location: '/courses/c1/announcements/n1/edit');
      expect(find.byKey(const ValueKey('ann-kept-f9')), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('ann-title')), '期中考延期（更新）');
      await tester.tap(find.byKey(const ValueKey('ann-save')));
      await tester.pumpAndSettle();
      expect(find.text('公告已被修改'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ann-conflict-overwrite')));
      await tester.pumpAndSettle();
      expect(patches.map((p) => p['rev']), [1, 4]);
      expect(patches.last, containsPair('title', '期中考延期（更新）'));
      expect(patches.last, containsPair('attachment_ids', ['f9']));
      expect(currentPath(c), isNot(endsWith('/edit')));
    });

    testWidgets('edit conflict: reload takes the server copy', (tester) async {
      var serverRev = 1;
      final api = await staffApi({
        'GET /announcements/n1': (o) async => json(annJson('n1', title: serverRev == 1 ? '舊標題' : '別人改的標題', read: true, rev: serverRev)),
        'PATCH /announcements/n1': (o) async {
          serverRev = 2;
          return FakeResponse.error(409, 'common.errConflict');
        },
      });
      await bootApp(tester, api, location: '/courses/c1/announcements/n1/edit');
      await tester.enterText(find.byKey(const ValueKey('ann-title')), '我的標題');
      await tester.tap(find.byKey(const ValueKey('ann-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ann-conflict-reload')));
      await tester.pumpAndSettle();
      expect(find.text('別人改的標題'), findsOneWidget);
      expect(api.calls('PATCH', '/announcements/n1'), hasLength(1));
    });

    testWidgets('wide window: detail next to the list; delete removes it', (tester) async {
      final api = await staffApi(
        {
          'DELETE /announcements/n1': (o) async => const FakeResponse(204, null),
          'POST /announcements/n1/restore': (o) async => json(annJson('n1')),
        },
        list: [
          annJson('n1', read: true),
          annJson('n2', title: '停課通知', read: true),
        ],
      );
      await bootApp(tester, api, location: '/courses/c1/announcements', size: const Size(1280, 900));
      expect(find.text('請選擇一則公告以查看內容'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ann-n1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ann-view-n1')), findsOneWidget);
      expect(api.calls('PUT', '/announcements/n1/read'), isEmpty); // already read
      await tester.tap(find.byKey(const ValueKey('ann-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ann-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(api.calls('DELETE', '/announcements/n1'), hasLength(1));
      expect(find.byKey(const ValueKey('ann-n1')), findsNothing);
      expect(find.byKey(const ValueKey('ann-n2')), findsOneWidget);
      expect(find.text('已刪除公告'), findsOneWidget);
      // The list is read again: the fake still holds the row.
      await tester.tap(find.text('復原'));
      await tester.pumpAndSettle();
      expect(api.calls('POST', '/announcements/n1/restore'), hasLength(1));
      expect(find.byKey(const ValueKey('ann-n1')), findsOneWidget);
    });

    testWidgets('delete: leaving while the confirm dialog is open neither throws nor deletes', (tester) async {
      final api = await staffApi({'DELETE /announcements/n1': (o) async => const FakeResponse(204, null)});
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      await pumpApp(
        tester,
        ValueListenableBuilder<bool>(
          valueListenable: shown,
          builder: (_, on, _) => Scaffold(
            body: on ? AnnouncementView(courseId: 'c1', announcement: Announcement.fromJson(annJson('n1', read: true))) : const SizedBox(),
          ),
        ),
        overrides: api.overrides(),
      );
      await tester.tap(find.byKey(const ValueKey('ann-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ann-delete')));
      await tester.pumpAndSettle();
      shown.value = false;
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(api.calls('DELETE', '/announcements/n1'), isEmpty);
    });
  });

  testWidgets('a saved draft may be left without a warning; discarding it empties the form', (tester) async {
    final api = await staffApi({}, list: []);
    final c = await bootApp(tester, api, location: '/courses/c1/announcements/new', size: const Size(800, 1200));
    await tester.enterText(find.byKey(const ValueKey('ann-title')), '草稿標題');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ann-save-draft')));
    await tester.pumpAndSettle();
    expect(tester.widget<PopScope<Object?>>(find.byWidgetPredicate((w) => w is PopScope).last).canPop, isTrue);

    c.read(routerProvider).go('/home');
    await tester.pumpAndSettle();
    c.read(routerProvider).go('/courses/c1/announcements/new');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ann-draft-restored')), findsOneWidget);
    expect(find.text('草稿標題'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ann-draft-discard')));
    await tester.pumpAndSettle();
    expect(find.text('草稿標題'), findsNothing);
  });
}
