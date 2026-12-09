import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/features/attendance/live_banner.dart';

import '../../helpers/pump.dart';

void main() {
  testWidgets('while it still retries by itself: no interval in the text and no button', (tester) async {
    await pumpApp(tester, const LiveBanner(courseId: 'c1', state: LiveState(degraded: true)));
    expect(find.text('即時連線中斷，正在重新連線…'), findsOneWidget);
    expect(find.textContaining('秒'), findsNothing);
    expect(find.byKey(const ValueKey('live-retry')), findsNothing);
  });

  testWidgets('once the tries are used up: a retry button', (tester) async {
    await pumpApp(tester, const LiveBanner(courseId: 'c1', state: LiveState(degraded: true, stalled: true)));
    expect(find.text('即時連線中斷'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-retry')), findsOneWidget);
  });

  testWidgets('connected: nothing', (tester) async {
    await pumpApp(tester, const LiveBanner(courseId: 'c1', state: LiveState()));
    expect(find.byKey(const ValueKey('live-banner')), findsNothing);
  });
}
