import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/activities/activity_models.dart';
import 'package:unicou_app/features/activities/question_import.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';
import 'editor_test.dart' show staffApi, tapKey;

/// The marking reference of an imported question (SDD §22.56.1).
void main() {
  const field = ValueKey('act-teacher-note');
  const note = '答案：(1) 巴黎 (2) 倫敦\n詳解：首都';

  Map<String, dynamic> question({String? teacherNote, String status = 'ready'}) {
    final a = activityJson(status: status);
    if (teacherNote != null) ((a['items'] as List).first as Map<String, dynamic>)['teacher_note'] = teacherNote;
    return a;
  }

  test('it survives the round trip, and none is sent when there is none', () {
    expect(ActivityItem.fromJson({'type': 'text', 'teacher_note': note}).toInput()['teacher_note'], note);
    expect(ActivityItem.fromJson({'type': 'text'}).toInput().containsKey('teacher_note'), isFalse);
  });

  testWidgets('editor: it is shown, and sent back with other edits', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final stored = question(teacherNote: note);
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(stored),
      'PUT /activities/q1': (o) async {
        sent.add(bodyOf(o));
        return json(stored);
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 2400));
    await tester.pumpAndSettle();
    expect(tester.widget<UTextField>(find.byKey(field)).controller!.text, note);
    Object? sentNote() => ((sent.last['items'] as List).first as Map)['teacher_note'];

    await tester.enterText(find.byKey(const ValueKey('act-prompt')), '改過的題目');
    await tapKey(tester, 'act-save');
    expect(sentNote(), note);
  });

  testWidgets('editor: a question without one has no field for it', (tester) async {
    final api = await staffApi({'GET /activities/q1': (o) async => json(question())});
    await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 2400));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('act-prompt')), findsOneWidget);
    expect(find.byKey(field), findsNothing);
  });

  testWidgets('editor: emptying it removes it', (tester) async {
    Map<String, dynamic>? sent;
    final api = await staffApi({
      'GET /activities/q1': (o) async => json(question(teacherNote: note)),
      'PUT /activities/q1': (o) async {
        sent = bodyOf(o);
        return json(question());
      },
    });
    await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 2400));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(field), '  ');
    await tapKey(tester, 'act-save');
    expect(((sent!['items'] as List).first as Map).containsKey('teacher_note'), isFalse);
  });

  testWidgets('editor: a played question shows it to be read, not changed', (tester) async {
    final api = await staffApi({'GET /activities/q1': (o) async => json(question(teacherNote: note, status: 'closed'))});
    await bootApp(tester, api, location: '/courses/c1/activities/q1', size: const Size(900, 2400));
    await tester.pumpAndSettle();
    final f = tester.widget<UTextField>(find.byKey(field));
    expect((f.readOnly, f.enabled), (true, true));
  });

  testWidgets('import preview: text the question cannot hold is copied whole with one press', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final long = '詳解：${'很長的一行\n' * 40}結尾';
    Map<String, dynamic> row(int n, {String? kept, required String code, required String detail}) => {
      'row': n,
      'type': 'text',
      'prompt': '第 $n 題',
      'options': <Object>[],
      'errors': <Object>[],
      'tags': <String>[],
      'teacher_note': ?kept,
      'warnings': [
        {'code': code, 'detail': detail},
      ],
    };
    final api = await staffApi({
      'POST /courses/c1/question-imports/preview': (o) async => json({
        'format': 'qti',
        'total': 2,
        'valid_count': 2,
        'error_count': 0,
        'new_folders': <String>[],
        'rows': [row(1, code: 'noteDropped', detail: long), row(2, kept: '詳解：截斷…', code: 'noteCut', detail: '$long！')],
      }),
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/activities/import',
      size: const Size(390, 1400),
      extra: [
        questionFilePickerProvider.overrideWithValue(() async => [PickedSheet('bank.zip', Uint8List(4))]),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('qimp-pick')));
    await tester.pumpAndSettle();
    expect(find.text('詳解：截斷…'), findsOneWidget);
    expect(find.text('批改參考最多 2000 字，超過的部分不會匯入'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('qimp-copy-1-0')));
    await tester.pump();
    expect(copied, long);
    await tester.tap(find.byKey(const ValueKey('qimp-copy-2-0')));
    await tester.pump();
    expect(copied, '$long！');
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 10));
  });
}
