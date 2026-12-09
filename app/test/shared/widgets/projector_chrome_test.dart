import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/shared/widgets/projector_chrome.dart';

import '../../helpers/pump.dart';

void main() {
  Future<void> show(WidgetTester tester, LiveStatus status, {bool failed = false, DateTime? at}) =>
      pumpApp(tester, ProjectorStatusBadge(status: status, refreshFailed: failed, lastUpdated: at));

  testWidgets('hidden while the socket is fine', (tester) async {
    for (final s in [LiveStatus.idle, LiveStatus.connecting, LiveStatus.open]) {
      await show(tester, s);
      expect(find.byKey(const ValueKey('projector-status')), findsNothing, reason: '$s');
    }
  });

  testWidgets('reconnecting and closed say so in words, with the time of the data on screen', (tester) async {
    await show(tester, LiveStatus.reconnecting, at: DateTime(2026, 1, 1, 9, 5, 7));
    expect(find.textContaining('重新連線中…'), findsOneWidget);
    expect(find.textContaining('最後更新 09:05:07'), findsOneWidget);
    await show(tester, LiveStatus.closed);
    expect(find.textContaining('連線已中斷'), findsOneWidget);
  });

  testWidgets('a failed refresh shows even while the socket is open', (tester) async {
    await show(tester, LiveStatus.open, failed: true);
    expect(find.textContaining('更新失敗'), findsOneWidget);
  });

  testWidgets('without a page time it remembers when the connection dropped, and clears when it is back', (tester) async {
    await show(tester, LiveStatus.open);
    await show(tester, LiveStatus.reconnecting);
    expect(find.textContaining('最後更新'), findsOneWidget);
    await show(tester, LiveStatus.open);
    expect(find.byKey(const ValueKey('projector-status')), findsNothing);
  });

  test('ProjectorSync keeps the last good time across a failure', () {
    final t = DateTime(2026, 1, 1);
    final s = const ProjectorSync().ok(t).fail();
    expect(s.failed, isTrue);
    expect(s.lastOk, t);
    expect(s.ok(t).failed, isFalse);
  });
}
