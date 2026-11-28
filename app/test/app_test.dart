import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/app.dart';

import 'helpers/fake_api.dart';

void main() {
  testWidgets('app boots into the session splash, which offers a retry during an outage', (tester) async {
    final api = FakeApi({'GET /me': (o) async => FakeResponse.error(503, 'common.errUnavailable')});
    await api.store.save(const SessionTokens(accessToken: 'at', refreshToken: 'rt'));
    await tester.pumpWidget(ProviderScope(overrides: api.overrides(), child: const UniCouApp()));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('重試'), findsOneWidget);
  });
}
