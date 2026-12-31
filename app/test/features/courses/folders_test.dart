import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/course_fixtures.dart';
import '../../helpers/fake_api.dart';
import '../../helpers/ui_finders.dart';

/// In-memory folders backend.
class FolderStore {
  final folders = <Map<String, dynamic>>[];
  var _id = 0;
  final patches = <(String, Map<String, dynamic>)>[];

  Routes routes() => {
    ...courseRoutes(),
    'GET /courses/c1/folders': (o) async {
      final sorted = [...folders]..sort((a, b) => (a['sort'] as int).compareTo(b['sort'] as int));
      return json({'results': sorted});
    },
    'POST /courses/c1/folders': (o) async {
      final f = {
        'id': 'f${++_id}',
        'course_id': 'c1',
        'name': bodyOf(o)['name'],
        'sort': bodyOf(o)['sort'] ?? 0,
        'auto_date': null,
        'created_at': _id,
      };
      folders.add(f);
      return json(f, 201);
    },
  };

  /// PATCH / DELETE /folders/{id} are matched by prefix.
  FakeApi api(Routes base) {
    late FakeApi api;
    api = FakeApi({
      ...base,
      for (var i = 1; i <= 5; i++) ...{
        'PATCH /folders/f$i': (o) async {
          final f = folders.firstWhere((f) => f['id'] == 'f$i');
          patches.add(('f$i', bodyOf(o)));
          f.addAll(bodyOf(o));
          return json(f);
        },
        'DELETE /folders/f$i': (o) async {
          folders.removeWhere((f) => f['id'] == 'f$i');
          return const FakeResponse(204);
        },
      },
    });
    return api;
  }
}

Future<void> addFolder(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(const ValueKey('add-folder')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('folder-name')), name);
  await tester.tap(find.byKey(const ValueKey('folder-save')));
  await tester.pumpAndSettle();
}

void main() {
  late FolderStore store;
  late FakeApi api;

  setUp(() async {
    store = FolderStore();
    api = store.api(store.routes());
    await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
  });

  Future<void> open(WidgetTester tester) async {
    api.routes['GET /me'] = (o) async => json(meJson());
    await bootApp(tester, api, location: '/courses/c1/settings', size: const Size(1280, 1000));
  }

  testWidgets('empty state, then add two chapters in order', (tester) async {
    await open(tester);
    expect(find.byKey(const ValueKey('folders-empty')), findsOneWidget);
    await addFolder(tester, '第一章');
    await addFolder(tester, '第二章');
    expect(store.folders.map((f) => [f['name'], f['sort']]), [
      ['第一章', 0],
      ['第二章', 10],
    ]);
    expect(find.text('第一章'), findsOneWidget);
    expect(find.text('第二章'), findsOneWidget);
  });

  testWidgets('rename and move down rewrite name and sort keys', (tester) async {
    store.folders.addAll([
      {'id': 'f1', 'name': 'A', 'sort': 0},
      {'id': 'f2', 'name': 'B', 'sort': 10},
    ]);
    await open(tester);
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('folder-f1')), matching: byUTooltip('重新命名')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('folder-name')), 'A2');
    await tester.tap(find.byKey(const ValueKey('folder-save')));
    await tester.pumpAndSettle();
    expect(store.patches.last.$1, 'f1');
    expect(store.patches.last.$2, {'name': 'A2'});

    await tester.tap(find.descendant(of: find.byKey(const ValueKey('folder-f1')), matching: byUTooltip('下移')));
    await tester.pumpAndSettle();
    final order = [...store.folders]..sort((a, b) => (a['sort'] as int).compareTo(b['sort'] as int));
    expect(order.map((f) => f['name']), ['B', 'A2']);
  });

  testWidgets('delete asks first and keeps the list on cancel', (tester) async {
    store.folders.add({'id': 'f1', 'name': 'A', 'sort': 0});
    await open(tester);
    await tester.tap(byUTooltip('刪除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.folders, hasLength(1));
    await tester.tap(byUTooltip('刪除'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(store.folders, isEmpty);
    expect(find.byKey(const ValueKey('folders-empty')), findsOneWidget);

    api.routes['POST /folders/f1/restore'] = (o) async {
      store.folders.add({'id': 'f1', 'name': 'A', 'sort': 0});
      return json(store.folders.single);
    };
    await tester.tap(find.text('復原'));
    await tester.pumpAndSettle();
    expect(find.text('A'), findsOneWidget);
    expect(find.byKey(const ValueKey('folders-empty')), findsNothing);
  });

  testWidgets('validation error from the server is shown', (tester) async {
    api.routes['POST /courses/c1/folders'] = (o) async => FakeResponse.error(
      400,
      'common.errValidation',
      extra: {
        'fields': {'_': 'folders.validation.nameTooLong'},
      },
    );
    await open(tester);
    await addFolder(tester, 'x');
    expect(find.text('章節名稱最多 50 字'), findsOneWidget);
  });
}
