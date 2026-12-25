import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/uploads/file_source.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

final _png = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, ...List.filled(200, 1)]);

final pickPng = filePickerFnProvider.overrideWithValue(
  (source, {imagesOnly = false}) async => PickedFile(
    file: XFile.fromData(_png, name: 'fig.png'),
    name: 'fig.png',
    size: _png.length,
  ),
);

Future<FakeApi> staffApi(Routes extra) => signedInApi({...activityRoutes(), ...extra});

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
  testWidgets('question set: several items of different types, answered per group → POST kind set (T-QST-09/11)', (tester) async {
    Map<String, dynamic>? sent;
    final api = await staffApi({
      'POST /courses/c1/activities': (o) async {
        sent = bodyOf(o);
        return json({...activityJson(), 'kind': 'set', 'answer_mode': 'group'}, 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 1600));
    await tester.tap(find.text('題組'));
    await tester.pumpAndSettle();
    await typeIn(tester, 'act-prompt', '第一題');
    await typeIn(tester, 'opt-0', '對');
    await typeIn(tester, 'opt-1', '錯');
    await tapKey(tester, 'opt-correct-0');
    await tapKey(tester, 'item-add');
    await tapKey(tester, 'item-add');
    // Item 2: an image answer; item 3: an open answer that requires an image.
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('item1-act-type')), matching: find.text('圖片題')));
    await tester.pumpAndSettle();
    await typeIn(tester, 'item1-act-prompt', '畫出電路');
    await tester.ensureVisible(find.byKey(const ValueKey('item2-act-type')));
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('item2-act-type')), matching: find.text('問答題')));
    await tester.pumpAndSettle();
    await typeIn(tester, 'item2-act-prompt', '心得');
    await tapKey(tester, 'item2-act-require-image');
    await tapKey(tester, 'act-group');
    await tapKey(tester, 'act-save');
    expect(sent!['kind'], 'set');
    expect(sent!['answer_mode'], 'group');
    expect(sent!['items'], [
      {
        'type': 'single',
        'prompt': '第一題',
        'options': [
          {'label': '對', 'is_correct': true},
          {'label': '錯', 'is_correct': false},
        ],
        'section': null,
      },
      {'type': 'image', 'prompt': '畫出電路', 'options': <Object>[], 'section': null},
      {'type': 'text', 'prompt': '心得', 'options': <Object>[], 'require_image': true, 'section': null},
    ]);
  });

  testWidgets('a set item can be removed; the last one cannot', (tester) async {
    final api = await staffApi(const {});
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 1600));
    await tester.tap(find.text('題組'));
    await tester.pumpAndSettle();
    expect(tester.widget<UIconButton>(find.byKey(const ValueKey('item-del-0'))).onPressed, isNull);
    await tapKey(tester, 'item-add');
    expect(find.byKey(const ValueKey('set-item-1')), findsOneWidget);
    await tapKey(tester, 'item-del-1');
    expect(find.byKey(const ValueKey('set-item-1')), findsNothing);
  });

  testWidgets('pictures for the prompt and an option are uploaded and saved by id (T-QST-10)', (tester) async {
    Map<String, dynamic>? sent;
    final tickets = <Map<String, dynamic>>[];
    var n = 0;
    final api = await staffApi({
      'POST /uploads': (o) async {
        tickets.add(bodyOf(o));
        final fid = 'm${++n}';
        return json({'file_id': fid, 'upload_url': '/api/v1/uploads/$fid', 'upload_token': 'tok', 'expires_in': 900, 'max_bytes': 1}, 201);
      },
      'PUT /uploads/m1': (o) async => json({'file_id': 'm1', 'size': 1}, 201),
      'PUT /uploads/m2': (o) async => json({'file_id': 'm2', 'size': 1}, 201),
      'POST /courses/c1/activities': (o) async {
        sent = bodyOf(o);
        return json(activityJson(), 201);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new', size: const Size(900, 1600), extra: [pickPng]);
    await typeIn(tester, 'act-prompt', '哪一張是貓？');
    await typeIn(tester, 'opt-0', '甲');
    await typeIn(tester, 'opt-1', '乙');
    await tapKey(tester, 'item-media-pick');
    await tapKey(tester, 'pick-gallery');
    await tapKey(tester, 'opt-media-1-pick');
    await tapKey(tester, 'pick-gallery');
    expect([for (final t in tickets) t['purpose']], ['item_media', 'option_media']);
    expect(find.byKey(const ValueKey('item-media-remove')), findsOneWidget);
    await tapKey(tester, 'act-save');
    final item = (sent!['items'] as List).single as Map;
    expect(item['media_file_id'], 'm1');
    expect((item['options'] as List)[1], {'label': '乙', 'is_correct': false, 'media_file_id': 'm2'});
    expect((item['options'] as List)[0], {'label': '甲', 'is_correct': false});
  });

  testWidgets('switching a group question back to individual sends answer_mode', (tester) async {
    Map<String, dynamic>? sent;
    final api = await staffApi({
      'GET /activities/q1': (o) async => json({...activityJson(rev: 3), 'answer_mode': 'group'}),
      'PUT /activities/q1': (o) async {
        sent = bodyOf(o);
        return json(activityJson(rev: 4));
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1');
    expect(tester.widget<USwitchRow>(find.byKey(const ValueKey('act-group'))).value, isTrue);
    await tapKey(tester, 'act-group');
    await tapKey(tester, 'act-save');
    expect(sent!['answer_mode'], 'individual');
  });

  testWidgets('no groups in the course: the field error shows on the group switch', (tester) async {
    final api = await staffApi({
      'POST /courses/c1/activities': (o) async => FakeResponse.error(
        422,
        'common.errValidation',
        extra: {
          'fields': {'answer_mode': 'activities.validation.noGroups'},
        },
      ),
    });
    await bootApp(tester, api, location: '/courses/c1/activities/new');
    await tapKey(tester, 'act-group');
    await tapKey(tester, 'act-save');
    expect(find.text('課程尚未分組，無法分組作答'), findsOneWidget);
  });

  testWidgets('bank rows: a set shows its item count, quick and group are marked', (tester) async {
    final api = await staffApi({
      'GET /courses/c1/activities': (o) async => json({
        'results': [
          {...activityRow(id: 'q1', title: '期中複習'), 'kind': 'set', 'item_count': 5},
          {...activityRow(id: 'q2', title: '快問'), 'kind': 'quick', 'answer_mode': 'group'},
        ],
        'next_cursor': null,
      }),
    });
    await bootApp(tester, api, location: '/courses/c1/activities');
    expect(find.text('題組 · 5 題 · 可開放作答'), findsOneWidget);
    expect(find.text('單選題 · 快問快答 · 分組 · 可開放作答'), findsOneWidget);
  });
}
