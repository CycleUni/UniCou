import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/seb/browser_watch.dart';
import 'package:unicou_app/features/seb/seb_repository.dart';

class _Repo implements SebRepository {
  final reported = <String>[];

  @override
  Future<void> browserEvent(String aid, String kind) async => reported.add('$aid:$kind');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<_Repo> _pump(WidgetTester tester, BrowserChecks checks) async {
  final repo = _Repo();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sebRepositoryProvider.overrideWithValue(repo)],
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: BrowserWatch(activityId: 'a1', checks: checks, child: const SizedBox()),
      ),
    ),
  );
  return repo;
}

void main() {
  testWidgets('reports the app going to the background as a tab switch', (tester) async {
    final repo = await _pump(tester, const BrowserChecks(enabled: true));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(repo.reported, ['a1:tab_switch']);
  });

  testWidgets('says nothing when tab switches are not asked for or the checks are off', (tester) async {
    final a = await _pump(tester, const BrowserChecks(enabled: true, tabSwitch: false));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(a.reported, isEmpty);
    final b = await _pump(tester, const BrowserChecks());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(b.reported, isEmpty);
  });
}
