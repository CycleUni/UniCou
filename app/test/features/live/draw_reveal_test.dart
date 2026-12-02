import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/features/live/draws.dart';

import '../../helpers/pump.dart';

DrawResult _draw(String id, String name) => DrawResult.fromJson({
  'draw_id': id,
  'scope': 'all',
  'requested': 1,
  'pool_size': 3,
  'users': [
    {'user_id': 'u-$id', 'display_name': name},
  ],
});

void main() {
  testWidgets('a second draw replaces the open reveal instead of stacking a dialog', (tester) async {
    late BuildContext ctx;
    await pumpApp(
      tester,
      Builder(
        builder: (c) {
          ctx = c;
          return const SizedBox.shrink();
        },
      ),
    );
    unawaited(showDrawReveal(ctx, _draw('d1', '王小明')));
    await tester.pumpAndSettle();
    unawaited(showDrawReveal(ctx, _draw('d2', '陳小華')));
    await tester.pumpAndSettle();
    expect(find.byType(DrawReveal), findsOneWidget);
    expect(find.text('陳小華'), findsOneWidget);
    expect(find.text('王小明'), findsNothing);
  });
}
