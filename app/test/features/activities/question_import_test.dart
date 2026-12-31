// T-QST-14: question import — template download, preview with row errors (nothing importable), another
// file, import as draft, back to a reloaded bank.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/activities/question_import.dart';
import 'package:unicou_app/shared/ui/ui.dart';

import '../../helpers/activity_fixtures.dart';
import '../../helpers/fake_api.dart';

Map<String, dynamic> row(int n, {String? type = 'single', String prompt = 'Q', List<Map<String, Object>> errors = const []}) => {
  'row': n,
  'type': type,
  'prompt': prompt,
  'options': type == 'text'
      ? <Object>[]
      : [
          {'label': '玉山', 'is_correct': true},
          {'label': '雪山', 'is_correct': false},
        ],
  'allow_other': false,
  'folder': '第一章',
  'tags': ['地理'],
  'errors': errors,
};

void main() {
  testWidgets('template, a file with errors, a clean file imported as draft, back to the bank', (tester) async {
    var listLoads = 0;
    final files = <PickedSheet>[
      PickedSheet('bad.xlsx', Uint8List.fromList([0x50, 0x4b, 3, 4])),
      PickedSheet('good.csv', Uint8List.fromList('題型,題目\ntext,Q'.codeUnits)),
    ];
    final previews = [
      {
        'total': 2,
        'valid_count': 1,
        'error_count': 1,
        'new_folders': <String>[],
        'rows': [
          row(2, prompt: '台灣最高的山？'),
          row(
            3,
            type: null,
            prompt: 'bad',
            errors: [
              {'field': 'type', 'message': 'qimport.validation.typeInvalid'},
            ],
          ),
        ],
      },
      {
        'total': 1,
        'valid_count': 1,
        'error_count': 0,
        'new_folders': ['第一章'],
        'rows': [row(2, prompt: '台灣最高的山？')],
      },
    ];
    final contentTypes = <String?>[];
    String? committedStatus;
    final commitKeys = <String?>[];
    final api = await signedInApi({
      ...activityRoutes(list: [activityRow()]),
      'GET /courses/c1/activities': (o) async {
        listLoads++;
        return json({
          'results': [activityRow()],
          'next_cursor': null,
        });
      },
      'GET /courses/c1/question-imports/template': (o) async => FakeResponse(200, null, const {}, 'xlsx-bytes'.codeUnits),
      'POST /courses/c1/question-imports/preview': (o) async {
        contentTypes.add(o.contentType);
        // Raw bytes, not a one-shot stream: a request replayed after a token refresh can send them again.
        expect(o.data, isA<Uint8List>());
        return json(previews[contentTypes.length - 1]);
      },
      'POST /courses/c1/question-imports': (o) async {
        committedStatus = o.queryParameters['status'] as String?;
        commitKeys.add(o.headers['Idempotency-Key'] as String?);
        // The first response is lost (the import may well have happened): the retry must carry the same key.
        if (commitKeys.length == 1) return FakeResponse.error(500, 'common.errInternal');
        return json({'created': 1, 'folders_created': 1, 'status': committedStatus}, 201);
      },
    });
    var picks = 0;
    final c = await bootApp(
      tester,
      api,
      location: '/courses/c1/activities',
      size: const Size(1280, 900),
      extra: [
        questionFilePickerProvider.overrideWithValue(() async => [files[picks++]]),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('bank-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('import-questions')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('qimp-intro')), findsOneWidget);
    expect(find.textContaining('欄位已設為文字格式'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('qimp-template-xlsx')));
    await tester.pumpAndSettle();
    expect(api.saved.single.name, 'question-import-template.xlsx');
    expect(api.calls('GET', '/courses/c1/question-imports/template').single.queryParameters, {'format': 'xlsx', 'lang': 'zh'});

    await tester.tap(find.byKey(const ValueKey('qimp-pick')));
    await tester.pumpAndSettle();
    expect(contentTypes.single, startsWith('application/vnd.openxmlformats'));
    expect(find.text('1 列有錯誤'), findsOneWidget);
    expect(find.byKey(const ValueKey('qimp-fix-errors')), findsOneWidget);
    expect(find.text('題型：題型需為 single、multi 或 text（單選、多選、問答）'), findsOneWidget);
    expect(find.text('第 3 列'), findsOneWidget);
    // The key shows the option text next to its letter (a numeric key meant as option texts is visible here).
    expect(find.textContaining('正確答案：A（玉山）'), findsWidgets);
    final commit = tester.widget<UButton>(find.descendant(of: find.byKey(const ValueKey('qimp-commit')), matching: find.byType(UButton)));
    expect(commit.onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('qimp-choose-another')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('qimp-pick')));
    await tester.pumpAndSettle();
    expect(contentTypes.last, startsWith('text/csv'));
    expect(find.text('將新增章節：第一章'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('qimp-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('草稿').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('匯入 1 題'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('匯入 1 題'));
    await tester.pumpAndSettle();
    expect(committedStatus, 'draft');
    expect(commitKeys, hasLength(2));
    expect(commitKeys.first, matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(commitKeys.last, commitKeys.first);
    expect(find.text('已匯入 1 題'), findsOneWidget);

    final before = listLoads;
    await tester.tap(find.byKey(const ValueKey('qimp-back')));
    await tester.pumpAndSettle();
    expect(currentPath(c), '/courses/c1/activities');
    expect(listLoads, greaterThan(before));
  });

  testWidgets('a file-level error stays on the first step', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(),
      'POST /courses/c1/question-imports/preview': (o) async => FakeResponse.error(400, 'qimport.errNoHeader'),
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/activities/import',
      extra: [
        questionFilePickerProvider.overrideWithValue(() async => [PickedSheet('x.csv', Uint8List.fromList('a,b'.codeUnits))]),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('qimp-pick')));
    await tester.pumpAndSettle();
    expect(find.text('第一列需要「題型」與「題目」欄位，請參考範本'), findsOneWidget);
    expect(find.byKey(const ValueKey('qimp-pick')), findsOneWidget);
  });

  testWidgets('an attendance download is refused and points to the roster import; the Wisdom Master format is named', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(list: [activityRow()]),
      'POST /courses/c1/question-imports/preview': (o) async => json({
        'total': 2,
        'valid_count': 0,
        'error_count': 2,
        'new_folders': <String>[],
        'rows': [
          for (final (i, kind) in ['attendance', 'evaluation'].indexed)
            row(
              i + 1,
              type: null,
              prompt: '',
              errors: [
                {'field': 'type', 'message': 'qimport.validation.notQuestionFile', 'detail': kind},
              ],
            ),
        ],
      }),
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/activities/import',
      size: const Size(1280, 900),
      extra: [
        questionFilePickerProvider.overrideWithValue(
          () async => [
            PickedSheet('a.xlsx', Uint8List.fromList([0x50, 0x4b, 3, 4])),
          ],
        ),
      ],
    );
    expect(find.textContaining('單獨的 CSV 無法匯入'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('qimp-pick')));
    await tester.pumpAndSettle();
    expect(find.text('這是出缺席紀錄，不是題目檔。如要匯入學生名單，請改用課程的「匯入名單」。'), findsOneWidget);
    expect(find.textContaining('此檔案為作答或出缺席紀錄'), findsOneWidget);
    // The kind is a code for the app, not a word for the teacher.
    expect(find.textContaining('attendance'), findsNothing);
    expect(find.textContaining('evaluation'), findsNothing);
  });

  testWidgets('preview: quality heads-ups and misconception tags show, and the import is still allowed', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(list: [activityRow()]),
      'POST /courses/c1/question-imports/preview': (o) async => json({
        'total': 2,
        'valid_count': 2,
        'error_count': 0,
        'new_folders': <String>[],
        'rows': [
          row(2, prompt: 'fine'),
          {
            ...row(3, prompt: 'flawed'),
            'options': [
              {'label': '細胞膜由磷脂雙層構成並嵌有蛋白質', 'is_correct': true, 'misconception': null},
              {'label': '細胞壁', 'is_correct': false, 'misconception': '把細胞壁當細胞膜'},
              {'label': '細胞壁。', 'is_correct': false, 'misconception': null},
            ],
          },
        ],
      }),
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/activities/import',
      size: const Size(1280, 900),
      extra: [
        questionFilePickerProvider.overrideWithValue(() async => [PickedSheet('q.csv', Uint8List(1))]),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('qimp-pick')));
    await tester.pumpAndSettle();
    expect(find.text('1 題有提示'), findsOneWidget);
    expect(find.byKey(const ValueKey('qimp-warnings-2')), findsNothing);
    expect(find.textContaining('正確答案（A）明顯比其他選項長'), findsOneWidget);
    expect(find.text('選項 B 與 C 的內容高度相似。'), findsOneWidget);
    expect(find.textContaining('迷思概念：B（把細胞壁當細胞膜）'), findsOneWidget);
    // The flawed row is listed first.
    expect(tester.getTopLeft(find.text('flawed')).dy, lessThan(tester.getTopLeft(find.text('fine')).dy));
    final commit = tester.widget<UButton>(find.descendant(of: find.byKey(const ValueKey('qimp-commit')), matching: find.byType(UButton)));
    expect(commit.onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('QTI: what is lost and what cannot be imported is said, and the rest is imported', (tester) async {
    String? contentType;
    Map<String, dynamic>? query;
    final api = await signedInApi({
      ...activityRoutes(list: [activityRow()]),
      'POST /courses/c1/question-imports/preview': (o) async {
        contentType = o.contentType;
        return json({
          'format': 'qti',
          'total': 2,
          'valid_count': 1,
          'error_count': 1,
          'new_folders': <String>[],
          'rows': [
            {
              ...row(1, type: 'text', prompt: 'Capital of France?'),
              'warnings': [
                {'code': 'textKeyDropped', 'detail': 'Paris'},
                {'code': 'matchingUnclear', 'detail': '巴黎 / 倫敦'},
              ],
            },
            row(
              2,
              type: null,
              prompt: 'Match them',
              errors: [
                {'field': 'type', 'message': 'qimport.validation.qtiUnsupportedType', 'detail': 'qti-match-interaction'},
              ],
            ),
          ],
        });
      },
      'POST /courses/c1/question-imports': (o) async {
        query = o.queryParameters;
        return json({'created': 1, 'folders_created': 0, 'status': 'ready', 'skipped': 1}, 201);
      },
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/activities/import',
      size: const Size(1280, 900),
      extra: [
        questionFilePickerProvider.overrideWithValue(() async => [PickedSheet('bank.zip', Uint8List(4))]),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('qimp-pick')));
    await tester.pumpAndSettle();
    expect(contentType, 'application/zip');
    expect(find.textContaining('正確答案不會匯入（只有考卷能自動批改）：Paris'), findsOneWidget);
    expect(find.textContaining('配合題的配對無法確定，未設定正確答案。原檔的答案：巴黎 / 倫敦'), findsOneWidget);
    expect(find.textContaining('不支援的題型（qti-match-interaction）'), findsOneWidget);
    expect(find.text('匯入 1 題（略過 1 題）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('qimp-commit')));
    await tester.pumpAndSettle();
    expect(query?['skip_invalid'], '1');
    expect(find.byKey(const ValueKey('qimp-done-skipped')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the question bank exports a QTI package and says what was left out', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(list: [activityRow()]),
      'GET /courses/c1/question-exports/qti': (o) async =>
          FakeResponse(200, null, const {'x-unicou-exported': '3', 'x-unicou-skipped': '1'}, 'zip'.codeUnits),
    });
    await bootApp(tester, api, location: '/courses/c1/activities', size: const Size(1280, 900));
    await tester.tap(find.byKey(const ValueKey('bank-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('export-qti')));
    await tester.pumpAndSettle();
    expect([for (final f in api.saved) '${f.name} ${f.mime} ${f.bytes.length}'], ['question-bank-qti.zip application/zip 3']);
    expect(find.textContaining('已匯出 3 題；1 題的題型不支援匯出'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the import check lists what to look at, says AI questions are not verified, and does not block', (tester) async {
    final api = await signedInApi({
      ...activityRoutes(list: [activityRow()]),
      'POST /courses/c1/question-imports/preview': (o) async => json({
        'total': 1,
        'valid_count': 1,
        'error_count': 0,
        'new_folders': <String>[],
        'rows': [
          {
            ...row(2, prompt: '台灣最高的山？'),
            'checks': [
              {'code': 'duplicateInBankKeyDiffers', 'detail': '最高峰'},
              {'code': 'answerInText'},
              {'code': 'duplicateInFile', 'detail': '4'},
            ],
          },
        ],
      }),
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/activities/import',
      size: const Size(1280, 900),
      extra: [
        questionFilePickerProvider.overrideWithValue(() async => [PickedSheet('ai.csv', Uint8List(1))]),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('qimp-pick')));
    await tester.pumpAndSettle();
    expect(find.textContaining('不驗證題目內容的正確性'), findsOneWidget);
    expect(find.text('題庫已有相同題目，但正確答案不同：最高峰'), findsOneWidget);
    expect(find.text('題目或選項中可能包含答案'), findsOneWidget);
    expect(find.text('和第 4 列重複'), findsOneWidget);
    expect(find.text('1 題有提示'), findsOneWidget);
    final commit = tester.widget<UButton>(find.descendant(of: find.byKey(const ValueKey('qimp-commit')), matching: find.byType(UButton)));
    expect(commit.onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('multi-file bundle: zip preview, source labels, skip_invalid=1, and retry keeps bytes and key', (tester) async {
    final picked = [
      PickedSheet('q1.xlsx', Uint8List.fromList([0x50, 0x4b, 1])),
      PickedSheet('q2.xlsx', Uint8List.fromList([0x50, 0x4b, 2])),
      PickedSheet('bad.csv', Uint8List.fromList('bad'.codeUnits)),
    ];
    String? previewContentType;
    Uint8List? previewBytes;
    final commitQueries = <Map<String, dynamic>>[];
    final commitKeys = <String?>[];
    final commitBodies = <Uint8List>[];
    final api = await signedInApi({
      ...activityRoutes(list: [activityRow()]),
      'POST /courses/c1/question-imports/preview': (o) async {
        previewContentType = o.contentType;
        previewBytes = o.data as Uint8List;
        return json({
          'format': 'bundle',
          'total': 3,
          'valid_count': 2,
          'error_count': 1,
          'new_folders': <String>[],
          'rows': [
            {...row(1, prompt: '第一題'), 'source': 'q1.xlsx'},
            {...row(2, prompt: '第二題'), 'source': 'q2.xlsx', 'source_row': 3},
            {
              'row': 3,
              'type': null,
              'prompt': '',
              'options': <Object>[],
              'allow_other': false,
              'folder': null,
              'tags': <String>[],
              'source': 'bad.csv',
              'errors': [
                {'field': 'file', 'message': 'qimport.validation.fileNotRecognized'},
              ],
            },
          ],
        });
      },
      'POST /courses/c1/question-imports': (o) async {
        commitQueries.add(o.queryParameters);
        commitKeys.add(o.headers['Idempotency-Key'] as String?);
        commitBodies.add(o.data as Uint8List);
        if (commitKeys.length == 1) return FakeResponse.error(500, 'common.errInternal');
        return json({'created': 2, 'folders_created': 0, 'status': 'ready', 'skipped': 1}, 201);
      },
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/activities/import',
      size: const Size(1280, 900),
      extra: [questionFilePickerProvider.overrideWithValue(() async => picked)],
    );
    expect(find.byKey(const ValueKey('qimp-zuvio-hint')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('qimp-pick')));
    await tester.pumpAndSettle();

    expect(previewContentType, 'application/zip');
    expect(previewBytes, isNotNull);
    expect(find.text('已選擇 3 個檔案'), findsOneWidget);
    expect(find.byKey(const ValueKey('qimp-source-1')), findsOneWidget);
    expect(find.text('q1.xlsx'), findsOneWidget);
    expect(find.byKey(const ValueKey('qimp-source-2')), findsOneWidget);
    expect(find.text('q2.xlsx，第 3 列'), findsOneWidget);
    expect(find.byKey(const ValueKey('qimp-source-3')), findsOneWidget);
    expect(find.text('第 3 題'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('qimp-commit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('qimp-commit')));
    await tester.pumpAndSettle();

    expect(commitQueries, hasLength(2));
    expect(commitQueries.first['skip_invalid'], '1');
    expect(commitKeys.first, matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(commitKeys.last, commitKeys.first);
    expect(commitBodies.first, equals(previewBytes));
    expect(commitBodies.last, equals(previewBytes));
    expect(find.byKey(const ValueKey('qimp-done-skipped')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mixed types, too many bytes or too many files stay on the pick step, sends nothing, and clears on valid pick', (
    tester,
  ) async {
    var pick = 0;
    final batches = [
      [PickedSheet('a.xlsx', Uint8List(4)), PickedSheet('b.zip', Uint8List(4))],
      [for (var i = 0; i < 21; i++) PickedSheet('$i.xlsx', Uint8List(1024 * 1024))],
      [for (var i = 0; i < 201; i++) PickedSheet('$i.xlsx', Uint8List(4))],
      [
        PickedSheet('a.xlsx', Uint8List.fromList([0x50, 0x4b, 3, 4])),
      ],
    ];
    final api = await signedInApi({
      ...activityRoutes(),
      'POST /courses/c1/question-imports/preview': (o) async => json({
        'total': 1,
        'valid_count': 1,
        'error_count': 0,
        'new_folders': <String>[],
        'rows': [row(2, prompt: 'OK')],
      }),
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/activities/import',
      extra: [questionFilePickerProvider.overrideWithValue(() async => batches[pick++])],
    );
    await tester.tap(find.byKey(const ValueKey('qimp-pick')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('qimp-pick-problem')), findsOneWidget);
    expect(api.calls('POST', '/courses/c1/question-imports/preview'), isEmpty);

    for (final problem in ['這些檔案合計超過 20 MB，請分批匯入。', '一次最多選 200 個檔案，請分批匯入。']) {
      await tester.tap(find.byKey(const ValueKey('qimp-pick')));
      await tester.pumpAndSettle();
      expect(find.text(problem), findsOneWidget);
      expect(api.calls('POST', '/courses/c1/question-imports/preview'), isEmpty);
    }

    await tester.tap(find.byKey(const ValueKey('qimp-pick')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('qimp-pick-problem')), findsNothing);
    expect(api.calls('POST', '/courses/c1/question-imports/preview'), hasLength(1));
  });

  testWidgets('one file picked keeps its own content type', (tester) async {
    String? contentType;
    final api = await signedInApi({
      ...activityRoutes(),
      'POST /courses/c1/question-imports/preview': (o) async {
        contentType = o.contentType;
        return json({
          'total': 1,
          'valid_count': 1,
          'error_count': 0,
          'new_folders': <String>[],
          'rows': [row(2, prompt: 'Single')],
        });
      },
    });
    await bootApp(
      tester,
      api,
      location: '/courses/c1/activities/import',
      extra: [
        questionFilePickerProvider.overrideWithValue(
          () async => [
            PickedSheet('one.xlsx', Uint8List.fromList([0x50, 0x4b, 3, 4])),
          ],
        ),
      ],
    );
    await tester.tap(find.byKey(const ValueKey('qimp-pick')));
    await tester.pumpAndSettle();

    expect(contentType, startsWith('application/vnd.openxmlformats'));
    expect(find.byKey(const ValueKey('qimp-source-2')), findsNothing);
  });
}
