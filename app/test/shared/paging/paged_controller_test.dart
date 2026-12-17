import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/shared/paging/paged.dart';

void main() {
  test('loadAll while a page is already loading waits for it instead of spinning', () async {
    final first = Completer<Page<int>>();
    final c = PagedController<int>((cursor) => cursor == null ? first.future : Future.value(const Page([2], null)));
    unawaited(c.loadMore());
    var finished = false;
    final all = c.loadAll().then((_) => finished = true);
    await Future<void>.delayed(Duration.zero);
    expect(finished, isFalse);
    first.complete(const Page([1], 'next'));
    await all.timeout(const Duration(seconds: 2));
    expect(c.items, [1, 2]);
  });

  test('setFetcher returns once the new first page is in', () async {
    final c = PagedController<int>((_) async => const Page([1], null));
    await c.loadMore();
    await c.setFetcher((_) async => const Page([7], null));
    expect(c.items, [7]);
  });
}
