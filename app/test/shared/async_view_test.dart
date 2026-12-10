import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/async_view.dart';
import 'package:unicou_app/shared/widgets/empty_view.dart';
import 'package:unicou_app/shared/widgets/error_view.dart';

import '../helpers/pump.dart';

Widget view(AsyncValue<List<int>> v, {VoidCallback? retry}) => AsyncView<List<int>>(
  value: v,
  isEmpty: (d) => d.isEmpty,
  empty: const EmptyView(message: '尚無資料'),
  onRetry: retry,
  data: (d) => Text('n=${d.length}'),
);

void main() {
  testWidgets('loading / empty / error / data', (tester) async {
    await pumpApp(tester, view(const AsyncLoading()), settle: false);
    expect(find.byType(USpinner), findsOneWidget);
    await pumpApp(tester, view(const AsyncData([])));
    expect(find.text('尚無資料'), findsOneWidget);
    await pumpApp(tester, view(const AsyncData([1, 2])));
    expect(find.text('n=2'), findsOneWidget);
    var retried = false;
    await pumpApp(tester, view(AsyncError(const AppError(code: 'common.errInternal'), StackTrace.empty), retry: () => retried = true));
    expect(find.byType(ErrorView), findsOneWidget);
    await tester.tap(find.text('重試'));
    expect(retried, isTrue);
  });

  testWidgets('a 403 error offers no retry (asking again answers the same)', (tester) async {
    await pumpApp(tester, view(AsyncError(const AppError(code: 'common.errForbidden'), StackTrace.empty), retry: () {}));
    expect(find.byType(ErrorView), findsOneWidget);
    expect(find.text('重試'), findsNothing);
  });

  testWidgets('a refresh keeps the previous data on screen', (tester) async {
    var calls = 0;
    final completers = <Completer<List<int>>>[];
    final provider = FutureProvider<List<int>>((ref) {
      calls++;
      final c = Completer<List<int>>();
      completers.add(c);
      return c.future;
    });
    await pumpApp(tester, Consumer(builder: (context, ref, _) => view(ref.watch(provider))), settle: false);
    completers.last.complete([1]);
    await tester.pump();
    expect(find.text('n=1'), findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(find.text('n=1')));
    container.refresh(provider);
    await tester.pump();
    expect(calls, 2);
    expect(find.text('n=1'), findsOneWidget); // still the old data, no spinner
    expect(find.byType(USpinner), findsNothing);
    completers.last.complete([1, 2, 3]);
    await tester.pumpAndSettle();
    expect(find.text('n=3'), findsOneWidget);
  });
}
