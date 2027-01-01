import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/errors/app_error.dart';
import 'package:unicou_app/core/storage/page_cache.dart';
import 'package:unicou_app/core/time/clock.dart';
import 'package:unicou_app/shared/widgets/saved_copy.dart';

import '../helpers/pump.dart';

void main() {
  final at = DateTime.utc(2026, 11, 23, 2, 30);
  final CachedPage copy = (data: {'n': 1}, savedAt: at);
  int parse(Map<String, dynamic> json) => json['n'] as int;
  AsyncValue<int> failed(AppError e) => AsyncError(e, StackTrace.empty);

  group('shownOf', () {
    test('the answer shows, not the copy', () {
      expect(shownOf(const AsyncData(2), copy, parse), (value: const AsyncData(2), savedAt: null, offline: false));
    });

    test('the copy shows while the first answer is on its way', () {
      expect(shownOf(const AsyncLoading<int>(), copy, parse), (value: const AsyncData(1), savedAt: at, offline: false));
    });

    for (final e in const [AppError.network(), AppError(code: 'common.errUnavailable', status: 503), AppError(code: 'x', status: 502)]) {
      test('the copy stays after ${e.code} ${e.status}', () {
        expect(shownOf(failed(e), copy, parse), (value: const AsyncData(1), savedAt: at, offline: true));
      });
    }

    test('it stays offline while a failed read is tried again', () async {
      var attempts = 0;
      final p = FutureProvider<int>((ref) async {
        attempts++;
        await Future<void>.delayed(Duration.zero);
        throw const AppError.network();
      }, retry: (_, _) => null);
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.listen(p, (_, _) {});
      await expectLater(c.read(p.future), throwsA(isA<AppError>()));
      c.invalidate(p);
      final again = c.read(p);
      expect(attempts, 2);
      expect(again.isLoading, isTrue);
      expect(shownOf(again, copy, parse).offline, isTrue);
    });

    test('403 shows the error, not the copy', () {
      for (final status in [403, 404, 500]) {
        final server = failed(AppError(code: 'common.errForbidden', status: status));
        expect(shownOf(server, copy, parse), (value: server, savedAt: null, offline: false));
      }
    });

    test('without a copy, or with one that does not parse, the server has the word', () {
      for (final server in [const AsyncLoading<int>(), failed(const AppError.network())]) {
        final none = (value: server, savedAt: null, offline: false);
        expect(shownOf(server, null, parse), none);
        expect(shownOf(server, (data: {'n': 'x'}, savedAt: at), parse), none);
      }
    });
  });

  testWidgets('the note says the time, and the date when that is another day', (tester) async {
    Future<void> show(DateTime now) => pumpApp(tester, SavedCopyNote(at), overrides: [clockProvider.overrideWithValue(() => now)]);
    await show(at.add(const Duration(hours: 2)));
    expect(find.text('上次更新：10:30'), findsOneWidget);
    await show(at.add(const Duration(hours: 20)));
    expect(find.text('上次更新：2026/11/23 10:30'), findsOneWidget);
  });
}
