import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart' show SyncTransformer;
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/l10n/date_text.dart';
import 'package:unicou_app/core/l10n/locale.dart';
import 'package:unicou_app/core/routing/router.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/features/activities/question_import.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/uploads/file_source.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'questions_test.dart' show SetBackend, choice, l10nZh, meta, shareA, sharedSet, tapKey;

final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

final _pick = filePickerFnProvider.overrideWithValue(
  (source, {imagesOnly = false}) async => PickedFile(
    file: XFile.fromData(Uint8List.fromList(_png), name: 'fig.png'),
    name: 'fig.png',
    size: _png.length,
  ),
);

/// Upload tickets m1, m2, …; a PUT answers [put] for that file.
Routes _uploads(List<Map<String, dynamic>> tickets, {bool Function(String id)? fails, Completer<void>? hold}) {
  var n = 0;
  return {
    'POST /uploads': (o) async {
      tickets.add(bodyOf(o));
      final id = 'm${++n}';
      return json({'file_id': id, 'upload_url': '/api/v1/uploads/$id', 'upload_token': 'tok', 'expires_in': 900, 'max_bytes': 1}, 201);
    },
    for (var i = 1; i <= 6; i++)
      'PUT /uploads/m$i': (o) async {
        await hold?.future;
        return (fails?.call('m$i') ?? false) ? FakeResponse.error(503, 'common.errUnavailable') : json({'file_id': 'm$i'}, 201);
      },
  };
}

/// The bytes behind files the person may read.
Routes _files(List<String> ids) => {
  for (final id in ids) ...{
    'POST /uploads/$id/download-url': (o) async => json({'url': '/api/v1/files/$id', 'expires_in': 300}),
    'GET /files/$id': (o) async => FakeResponse(200, null, {}, _png),
  },
};

Map<String, Object?> _pictured(String id, String prompt, {String? chapter, String? media, String? optionMedia}) {
  final base = choice(id, prompt);
  final options = (base['options']! as List).cast<Map<String, Object?>>();
  return {
    ...base,
    'chapter': chapter,
    'media_file_id': media,
    'options': [
      {...options[0], 'media_file_id': optionMedia},
      options[1],
    ],
  };
}

/// Two parts, the first with a question added after the second began.
List<Map<String, Object?>> _twoParts() => [
  _pictured('a1', '甲一', chapter: '基礎'),
  _pictured('b1', '乙一', chapter: '應用'),
  _pictured('a2', '甲二', chapter: '基礎'),
  _pictured('n1', '沒有部分'),
];

/// Where [text] of a question row is on the screen.
double _top(WidgetTester tester, String id) => tester.getTopLeft(find.byKey(ValueKey('qset-item-$id'))).dy;

void main() {
  group('pictures', () {
    testWidgets('the editor uploads, replaces and removes; the ids are saved', (tester) async {
      final tickets = <Map<String, dynamic>>[];
      final b = SetBackend(items: [_pictured('q1', '第一題', media: 'old')]);
      final api = await signedInApi({
        ...courseRoutes(),
        ...b.routes(),
        ..._uploads(tickets),
        ..._files(['old', 'm1', 'm2', 'm3']),
      });
      await bootApp(tester, api, location: '/questions/s1/edit?item=q1', extra: [_pick], size: const Size(800, 1400));

      // Replace the question's picture: take it off, pick another.
      await tapKey(tester, 'qedit-media-remove');
      await tapKey(tester, 'qedit-media-pick');
      await tapKey(tester, 'pick-gallery');
      await tapKey(tester, 'qedit-option-media-0-pick');
      await tapKey(tester, 'pick-gallery');
      await tapKey(tester, 'qedit-option-media-1-pick');
      await tapKey(tester, 'pick-gallery');
      await tapKey(tester, 'qedit-option-media-1-remove');
      expect([for (final t in tickets) t['purpose']], ['set_media', 'set_media', 'set_media']);
      expect(tickets.every((t) => !t.containsKey('course_id')), isTrue);

      await tapKey(tester, 'qedit-save');
      final saved = b.items.single;
      expect(saved['media_file_id'], 'm1');
      expect([for (final o in saved['options']! as List) (o as Map)['media_file_id']], ['m2', null]);
    });

    testWidgets('saving waits for a running upload; a failed one is retried or removed first', (tester) async {
      var fail = true;
      final hold = Completer<void>();
      final b = SetBackend(items: [_pictured('q1', '第一題')]);
      final api = await signedInApi({
        ...courseRoutes(),
        ...b.routes(),
        ..._uploads([], fails: (_) => fail, hold: hold),
        ..._files(['m1']),
      });
      await bootApp(tester, api, location: '/questions/s1/edit?item=q1', extra: [_pick], size: const Size(800, 1400));
      UButton save() => tester.widget<UButton>(find.byKey(const ValueKey('qedit-save')));
      await tapKey(tester, 'qedit-media-pick');
      await tester.tap(find.byKey(const ValueKey('pick-gallery')));
      await pumpFrames(tester);
      expect(save().onPressed, isNull);
      expect(find.byKey(const ValueKey('qedit-pending')), findsOneWidget);

      hold.complete();
      await tester.pumpAndSettle();
      // Failed: still not saved without it.
      expect(save().onPressed, isNull);
      expect(api.calls('PATCH', '/me/question-sets/s1'), isEmpty);
      fail = false;
      await tester.tap(find.byKey(const ValueKey('upload-retry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('qedit-pending')), findsNothing);
      await tapKey(tester, 'qedit-save');
      expect(b.items.single['media_file_id'], 'm1');
    });

    testWidgets('an option removed with a failed upload no longer holds the save back', (tester) async {
      final b = SetBackend(items: [_pictured('q1', '第一題')]);
      final api = await signedInApi({...courseRoutes(), ...b.routes(), ..._uploads([], fails: (_) => true)});
      await bootApp(tester, api, location: '/questions/s1/edit?item=q1', extra: [_pick], size: const Size(800, 1400));
      await tapKey(tester, 'qedit-add-option');
      await tester.enterText(find.byKey(const ValueKey('qedit-option-2')), '丙');
      await tapKey(tester, 'qedit-option-media-2-pick');
      await tapKey(tester, 'pick-gallery');
      expect(find.byKey(const ValueKey('qedit-pending')), findsOneWidget);
      await tapKey(tester, 'qedit-remove-2');
      expect(find.byKey(const ValueKey('qedit-pending')), findsNothing);
      await tapKey(tester, 'qedit-save');
      expect(api.calls('PATCH', '/me/question-sets/s1'), hasLength(1));
    });

    testWidgets('practice shows them before and after answering, and a tap enlarges', (tester) async {
      final b = SetBackend(
        items: [_pictured('q1', '第一題', media: 'p1', optionMedia: 'p2')],
      );
      final api = await signedInApi({
        ...courseRoutes(),
        ...b.routes(),
        ..._files(['p1', 'p2']),
      });
      await bootApp(tester, api, location: '/questions/s1/practice');
      expect(find.byKey(const ValueKey('media-p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('media-p2')), findsOneWidget);
      // The picture has a width once it is decoded, which happens outside the test's clock.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      await tapKey(tester, 'media-p1');
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tapKey(tester, 'media-viewer-close');
      await tester.pumpAndSettle();
      // A tap on an option's picture enlarges it without ticking the option, before and after answering.
      Future<void> enlarge() async {
        await tapKey(tester, 'media-p2');
        expect(find.byType(InteractiveViewer), findsOneWidget);
        await tapKey(tester, 'media-viewer-close');
        await tester.pumpAndSettle();
      }

      await enlarge();
      expect(tester.widget<UCheckRow>(find.byKey(const ValueKey('qprac-option-q1-a'))).value, isFalse);
      await tapKey(tester, 'qprac-option-q1-b');
      await tapKey(tester, 'qprac-check');
      await enlarge();
      expect(find.byKey(const ValueKey('media-p1')), findsOneWidget);
      // Finished here, so the results are sent while the test still runs.
      await tapKey(tester, 'qprac-next');
    });

    testWidgets('a shared set asks with the token in the body, never in an address', (tester) async {
      final shared = sharedSet();
      final first = (shared['items']! as List).first as Map<String, Object?>;
      first['media_file_id'] = 'p1';
      ((first['options']! as List).first as Map<String, Object?>)['media_file_id'] = 'p2';
      final asked = <Map<String, dynamic>>[];
      final api = await signedInApi({
        ...courseRoutes(),
        'POST /shared-question-sets/open': (o) async => json(shared),
        'POST /shared-question-sets/picture': (o) async {
          asked.add(bodyOf(o));
          return json({'url': '/api/v1/files/${bodyOf(o)['file_id']}', 'expires_in': 300});
        },
        'POST /shared-question-sets/save': (o) async => FakeResponse(409, {
          'error': {'code': 'common.errLimitReached', 'what': 'set_media_files', 'max': 100},
        }),
        for (final id in ['p1', 'p2']) 'GET /files/$id': (o) async => FakeResponse(200, null, {}, _png),
      });
      await bootApp(tester, api, location: '/shared-questions?key=$shareA');
      expect(
        asked,
        unorderedEquals([
          {'token': shareA, 'file_id': 'p1'},
          {'token': shareA, 'file_id': 'p2'},
        ]),
      );
      expect(api.requests.where((r) => r.uri.toString().contains(shareA)), isEmpty);
      expect(api.requests.where((r) => r.path.contains('download-url')), isEmpty);
      expect(find.byKey(const ValueKey('media-p1')), findsOneWidget);
      await tapKey(tester, 'shared-set-save');
      expect(find.text(l10nZh.qsetPictureLimit(100)), findsOneWidget);
    });

    testWidgets('addresses that come with a set are used; one that has ended is asked for again', (tester) async {
      final b = SetBackend(
        items: [_pictured('q1', '第一題', media: 'p1', optionMedia: 'p2')],
      );
      final routes = {
        ...courseRoutes(),
        ...b.routes(),
        ..._files(['p1', 'p2']),
      };
      final read = routes['GET /me/question-sets/s1']!;
      final api = await signedInApi({
        ...routes,
        'GET /me/question-sets/s1': (o) async => json({
          ...(await read(o)).body! as Map<String, Object?>,
          'pictures': {
            'expires_in': 300,
            'urls': {'p1': '/api/v1/files/p1?t=set', 'p2': '/api/v1/files/p2?t=old'},
          },
        }),
        'GET /files/p1?t=set': (o) async => FakeResponse(200, null, {}, _png),
        'GET /files/p2?t=old': (o) async => FakeResponse.error(404, 'upload.errNotAvailable'),
      });
      await bootApp(tester, api, location: '/questions/s1/practice');
      expect(api.calls('POST', '/uploads/p1/download-url'), isEmpty);
      expect(api.calls('POST', '/uploads/p2/download-url'), hasLength(1));
      expect(api.calls('GET', '/files/p2'), hasLength(1));
      expect(find.byKey(const ValueKey('media-p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('media-p2')), findsOneWidget);
    });

    testWidgets('an address known to have ended is not tried', (tester) async {
      final b = SetBackend(items: [_pictured('q1', '第一題', media: 'p1')]);
      final routes = {
        ...courseRoutes(),
        ...b.routes(),
        ..._files(['p1']),
      };
      final read = routes['GET /me/question-sets/s1']!;
      final api = await signedInApi({
        ...routes,
        'GET /me/question-sets/s1': (o) async => json({
          ...(await read(o)).body! as Map<String, Object?>,
          'pictures': {
            'expires_in': 5,
            'urls': {'p1': '/api/v1/files/p1?t=set'},
          },
        }),
      });
      await bootApp(tester, api, location: '/questions/s1/practice');
      expect(api.calls('POST', '/uploads/p1/download-url'), hasLength(1));
      expect(api.calls('GET', '/files/p1'), hasLength(1));
    });

    testWidgets('an import preview says which questions have pictures', (tester) async {
      final api = await signedInApi({
        ...courseRoutes(),
        'POST /me/question-sets/preview': (o) async => json({
          'total': 2,
          'valid_count': 2,
          'error_count': 0,
          'new_folders': <Object>[],
          'rows': [
            {'row': 1, 'type': 'text', 'prompt': '有圖', 'options': <Object>[], 'errors': <Object>[], 'has_image': true},
            {'row': 2, 'type': 'text', 'prompt': '沒圖', 'options': <Object>[], 'errors': <Object>[]},
          ],
        }),
      });
      final file = questionFilePickerProvider.overrideWithValue(
        () async => [
          PickedSheet('q.zip', Uint8List.fromList([0x50, 0x4b])),
        ],
      );
      await bootApp(tester, api, location: '/questions/import', extra: [file]);
      await tapKey(tester, 'qimp-pick');
      Finder inRow(int row) =>
          find.descendant(of: find.byKey(ValueKey('qimp-row-$row')), matching: find.textContaining(l10nZh.qimpHasImage));
      expect(inRow(1), findsOneWidget);
      expect(inRow(2), findsNothing);
    });

    testWidgets('adding to a course says how many are copied, and why they were refused', (tester) async {
      final api = await signedInApi({
        ...courseRoutes(list: [courseSummary('c1', '微積分')]),
        ...SetBackend(
          items: [
            _pictured('q1', '一', media: 'p1', optionMedia: 'p1'),
            _pictured('q2', '二', media: 'p1'),
          ],
        ).routes(),
        ..._files(['p1']),
        'GET /courses/c1/folders': (o) async => json({'results': <Object>[]}),
        'POST /me/question-sets/s1/add-to-course': (o) async => FakeResponse(400, {
          'error': {
            'code': 'common.errValidation',
            'fields': {'item_ids': 'courses.validation.copyTooManyFiles'},
          },
        }),
      });
      await bootApp(tester, api, location: '/questions/s1?select=all');
      await tapKey(tester, 'qset-add-to-course');
      // The same file on a question and on an option is two copies.
      expect(find.text(l10nZh.qsetAddPictures(2)), findsOneWidget);
      await tapKey(tester, 'qadd-course');
      await tester.tap(find.textContaining('微積分').last);
      await tester.pumpAndSettle();
      await tapKey(tester, 'qadd-submit');
      expect(find.text(l10nZh.v_courses_validation_copyTooManyFiles), findsOneWidget);
    });
  });

  group('parts', () {
    testWidgets('questions stand under their part, numbered through the set', (tester) async {
      final api = await signedInApi({...courseRoutes(), ...SetBackend(items: _twoParts()).routes()});
      await bootApp(tester, api, location: '/questions/s1', size: const Size(800, 2000));
      expect(find.text(l10nZh.qsetPartHeading('基礎', 2)), findsOneWidget);
      expect(find.text(l10nZh.qsetPartHeading('應用', 1)), findsOneWidget);
      expect(find.text(l10nZh.qsetPartHeading(l10nZh.qsetPartNone, 1)), findsOneWidget);
      expect(_top(tester, 'a1') < _top(tester, 'a2') && _top(tester, 'a2') < _top(tester, 'b1'), isTrue);
      for (final title in ['1. 甲一', '2. 甲二', '3. 乙一', '4. 沒有部分']) {
        expect(find.textContaining(title, findRichText: true), findsOneWidget);
      }
    });

    testWidgets('a set without chapters has no headings, chips or jump', (tester) async {
      final api = await signedInApi({
        ...courseRoutes(),
        ...SetBackend(items: [_pictured('q1', '一'), _pictured('q2', '二')]).routes(),
      });
      await bootApp(tester, api, location: '/questions/s1');
      expect(find.byKey(const ValueKey('qset-part-head-0')), findsNothing);
      expect(find.byKey(const ValueKey('qset-jump')), findsNothing);
      expect(find.byKey(const ValueKey('qset-parts-all')), findsNothing);
    });

    testWidgets('500 questions are built as they are reached, and a part is one tap away', (tester) async {
      final items = [for (var i = 0; i < 500; i++) _pictured('q$i', '第 $i 題', chapter: '部分 ${i ~/ 100}')];
      final api = await signedInApi({...courseRoutes(), ...SetBackend(items: items).routes()});
      // A large body is otherwise decoded on another isolate, which a test's clock never hears from.
      api.client.dio.transformer = SyncTransformer();
      await bootApp(tester, api, location: '/questions/s1');
      expect(find.byType(UObjectRow).evaluate().length, lessThan(20));
      await tapKey(tester, 'qset-jump-4');
      final head = find.byKey(const ValueKey('qset-part-head-4'));
      expect(head, findsOneWidget);
      expect(tester.getTopLeft(head).dy, lessThan(300));
      expect(find.byKey(const ValueKey('qset-item-q400')), findsOneWidget);
      await tapKey(tester, 'qset-jump-1');
      expect(tester.getTopLeft(find.byKey(const ValueKey('qset-part-head-1'))).dy, lessThan(300));
    });

    testWidgets('practising chosen parts leaves the other results alone', (tester) async {
      final b = SetBackend(
        items: _twoParts(),
        progress: {
          'a1': {'last_correct': false, 'wrong_count': 1, 'at': 5},
        },
      );
      final api = await signedInApi({...courseRoutes(), ...b.routes()});
      final c = await bootApp(tester, api, location: '/questions/s1', size: const Size(390, 1200));
      await tapKey(tester, 'qset-parts-1');
      expect(find.text(l10nZh.qsetPracticeParts(1)), findsOneWidget);
      // Nothing missed in this part.
      expect(find.byKey(const ValueKey('qset-practice-wrong')), findsNothing);
      await tapKey(tester, 'qset-practice-all');
      expect(currentPath(c), '/questions/s1/practice?parts=1');
      expect(find.text(l10nZh.qsetProgress(1, 1)), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('qprac-part')), matching: find.text('應用')), findsOneWidget);
      await tapKey(tester, 'qprac-option-b1-a');
      await tapKey(tester, 'qprac-check');
      await tapKey(tester, 'qprac-next');
      expect(b.progress.keys, unorderedEquals(['a1', 'b1']));
    });

    testWidgets('a part is renamed for all its questions in one request', (tester) async {
      final b = SetBackend(
        items: [
          _pictured('a1', '甲一', chapter: '基礎', media: 'p1'),
          ..._twoParts().skip(1),
        ],
      );
      final api = await signedInApi({
        ...courseRoutes(),
        ...b.routes(),
        ..._files(['p1']),
      });
      await bootApp(tester, api, location: '/questions/s1', size: const Size(800, 2000));
      await tapKey(tester, 'qset-part-rename-0');
      await tester.enterText(find.byKey(const ValueKey('qset-name')), '入門');
      await tapKey(tester, 'qset-name-save');
      expect(api.calls('PATCH', '/me/question-sets/s1'), hasLength(1));
      expect([for (final i in b.items) i['chapter']], ['入門', '應用', '入門', null]);
      expect(b.items.first['media_file_id'], 'p1');
      expect(find.text(l10nZh.qsetPartHeading('入門', 2)), findsOneWidget);
    });

    testWidgets('a refused rename says why', (tester) async {
      final b = SetBackend(items: _twoParts());
      final api = await signedInApi({
        ...courseRoutes(),
        ...b.routes(),
        'PATCH /me/question-sets/s1': (o) async => FakeResponse(400, {
          'error': {
            'code': 'common.errValidation',
            'fields': {'items.0.media_file_id': 'activities.validation.mediaNotUsable'},
          },
        }),
      });
      await bootApp(tester, api, location: '/questions/s1', size: const Size(800, 2000));
      await tapKey(tester, 'qset-part-rename-0');
      await tester.enterText(find.byKey(const ValueKey('qset-name')), '入門');
      await tapKey(tester, 'qset-name-save');
      expect(find.text(l10nZh.v_activities_validation_mediaNotUsable), findsOneWidget);
    });

    testWidgets('the editor offers the parts there are, and the next question keeps the one just used', (tester) async {
      final b = SetBackend(items: _twoParts());
      final api = await signedInApi({...courseRoutes(), ...b.routes()});
      await bootApp(tester, api, location: '/questions/s1/edit', size: const Size(800, 1400));
      await tester.enterText(find.byKey(const ValueKey('qedit-prompt')), '新題\n\n第二段');
      await tester.enterText(find.byKey(const ValueKey('qedit-option-0')), '甲');
      await tester.enterText(find.byKey(const ValueKey('qedit-option-1')), '乙');
      await tapKey(tester, 'qedit-chapter-1');
      await tapKey(tester, 'qedit-save-next');
      expect(b.items.last['chapter'], '應用');
      expect(b.items.last['prompt'], '新題\n\n第二段');
      expect(tester.widget<UTextField>(find.byKey(const ValueKey('qedit-chapter'))).controller!.text, '應用');
    });
  });

  group('clearing', () {
    testWidgets('the list and the set say when; opening the set reads the list again', (tester) async {
      final at = DateTime.utc(2027, 3, 4).millisecondsSinceEpoch;
      var opened = false;
      final b = SetBackend();
      final api = await signedInApi({
        ...courseRoutes(),
        ...b.routes(),
        'GET /me/question-sets': (o) async => json({
          'sets': [
            {...meta('s1', '期中複習'), 'clear_at': opened ? null : at},
          ],
        }),
        'GET /me/question-sets/s1': (o) async {
          opened = true;
          return json({...meta('s1', '期中複習'), 'clear_at': at, 'items': b.items, 'progress': <String, Object>{}});
        },
      });
      final c = await bootApp(tester, api, location: '/questions?tab=sets');
      final notice = l10nZh.qsetClearNotice(dateText(l10nZh, taipeiTime(at)));
      expect(find.text(notice), findsOneWidget);
      await tapKey(tester, 'qset-s1');
      expect(find.text(notice), findsOneWidget);
      c.read(routerProvider).go('/questions?tab=sets');
      await tester.pumpAndSettle();
      expect(find.text(notice), findsNothing);
      expect(api.calls('GET', '/me/question-sets'), hasLength(2));
    });
  });

  group('small screens', () {
    testWidgets('failed uploads fit 320 px at text x2', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final b = SetBackend(items: [_pictured('q1', '第一題')]);
      final api = await signedInApi({...courseRoutes(), ...b.routes(), ..._uploads([], fails: (_) => true)});
      await bootApp(tester, api, location: '/questions/s1/edit?item=q1', extra: [_pick], size: const Size(320, 640));
      for (final pick in ['qedit-media-pick', 'qedit-option-media-0-pick']) {
        await tapKey(tester, pick);
        await tapKey(tester, 'pick-gallery');
        expect(tester.takeException(), isNull, reason: pick);
      }
      expect(find.byKey(const ValueKey('upload-retry')), findsNWidgets(2));
    });

    for (final lang in [LanguagePref.zhTw, LanguagePref.en]) {
      testWidgets('parts, pictures and the notice fit 320 px at text x2 (${lang.name})', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        const long = '一個名字非常非常長的部分，長到在小螢幕上一定放不下的那一種';
        final b = SetBackend(
          items: [
            _pictured('q1', '第一題\n\n第二段', chapter: long, media: 'p1', optionMedia: 'p2'),
            _pictured('q2', '第二題', chapter: '應用'),
          ],
        );
        final api = await signedInApi({
          ...courseRoutes(list: [courseSummary('c1', '微積分')]),
          ...b.routes(),
          ..._files(['p1', 'p2']),
          'GET /me/question-sets': (o) async => json({
            'sets': [
              {...meta('s1', '期中複習'), 'clear_at': 1800000000000},
            ],
          }),
          'GET /me/question-sets/s1': (o) async =>
              json({...meta('s1', '期中複習'), 'clear_at': 1800000000000, 'items': b.items, 'progress': <String, Object>{}}),
        });
        api.language = lang;
        final c = await bootApp(tester, api, size: const Size(320, 640));
        for (final path in [
          '/questions?tab=sets',
          '/questions/s1',
          '/questions/s1?select=all',
          '/questions/s1/edit?item=q1',
          '/questions/s1/practice',
        ]) {
          c.read(routerProvider).go('/home');
          await tester.pumpAndSettle();
          c.read(routerProvider).go(path);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: path);
        }
      });
    }
  });
}
