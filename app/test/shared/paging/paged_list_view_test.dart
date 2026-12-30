// The head of a paged list (tools, filters) is in the list's own scroll and stays in every state.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:unicou_app/core/theme/app_theme.dart';
import 'package:unicou_app/l10n/gen/app_localizations.dart';
import 'package:unicou_app/shared/paging/paged.dart' as paged;
import 'package:unicou_app/shared/ui/ui.dart';
import 'package:unicou_app/shared/widgets/empty_view.dart';

void main() {
  testWidgets('the head stays through loading, empty and rows; the end of the list pulls the next page; a pull refreshes', (tester) async {
    tester.view
      ..physicalSize = const Size(390, 500)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var first = Completer<paged.Page<int>>();
    final cursors = <String?>[];
    var refreshed = 0;
    final c = paged.PagedController<int>((cursor) {
      cursors.add(cursor);
      return cursor == null ? first.future : Future.value(paged.Page([for (var i = 25; i < 50; i++) i], null));
    });
    addTearDown(c.dispose);
    unawaited(c.reload());
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: URefresh(
            onRefresh: () async => refreshed++,
            child: paged.PagedListView<int>(
              controller: c,
              head: const SizedBox(
                key: ValueKey('head'),
                height: 200,
                child: UTextField(key: ValueKey('field')),
              ),
              empty: const EmptyView(message: 'none'),
              itemBuilder: (_, i) => SizedBox(height: 60, child: Text('row $i')),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('head')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('field')), 'typed');
    first.complete(const paged.Page([], null));
    await tester.pumpAndSettle();
    expect(find.text('none'), findsOneWidget);
    expect(find.text('typed'), findsOneWidget);

    first = Completer()..complete(paged.Page([for (var i = 0; i < 25; i++) i], 'n'));
    unawaited(c.reload());
    await tester.pumpAndSettle();
    expect(find.text('typed'), findsOneWidget);
    expect(find.text('row 0'), findsOneWidget);
    expect(cursors, [null, null]);
    final scroll = find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('row 40'), 400, scrollable: scroll);
    expect(cursors, [null, null, 'n']);

    tester.state<ScrollableState>(scroll).position.jumpTo(0);
    await tester.pumpAndSettle();
    // From the head, not the rows.
    await tester.flingFrom(const Offset(200, 150), const Offset(0, 300), 1000);
    await tester.pumpAndSettle();
    expect(refreshed, 1);
  });
}
