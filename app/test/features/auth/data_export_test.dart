import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_api.dart';

void main() {
  const row = ValueKey('data-export');

  testWidgets('download my data: the privacy page saves the answer as a JSON file', (tester) async {
    final api = await signedInApi({
      'POST /me/data-export': (o) async => json({
        'format': 'unicou.my-data',
        'profile': {'display_name': '王老師'},
      }),
    });
    await bootApp(tester, api, location: '/me/privacy');
    await tester.scrollUntilVisible(find.byKey(row), 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(row));
    await tester.pumpAndSettle();
    final file = api.saved.single;
    expect(file.name, matches(RegExp(r'^unicou-my-data-\d{4}-\d{2}-\d{2}\.json$')));
    expect(file.mime, 'application/json');
    expect(jsonDecode(utf8.decode(file.bytes)), containsPair('format', 'unicou.my-data'));
  });

  testWidgets('download my data: a refusal shows the reason and saves nothing', (tester) async {
    final api = await signedInApi({'POST /me/data-export': (o) async => FakeResponse.error(429, 'common.errThrottled')});
    await bootApp(tester, api, location: '/me/privacy');
    await tester.scrollUntilVisible(find.byKey(row), 200, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(row));
    await tester.pumpAndSettle();
    expect(api.saved, isEmpty);
    expect(find.textContaining('頻繁'), findsWidgets);
  });
}
