import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable, ProviderOrFamily;
import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/auth/account_provider.dart';
import 'package:unicou_app/core/auth/auth_state.dart';

/// The answers asked for, to complete in the test.
final _asked = <Completer<String>>[];

Future<String> _ask(Ref ref) {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  _asked.add(Completer());
  return _asked.last.future;
}

final _future = AccountFutureProvider<String>(_ask, retry: (_, _) => null);
final _family = AccountFutureProvider.family<String, String>((ref, _) => _ask(ref), retry: (_, _) => null);
final _notifier = AccountNotifierProvider<_Page, String>(_Page.new, retry: (_, _) => null);

class _Page extends AsyncNotifier<String> {
  @override
  Future<String> build() => _ask(ref);

  void edit() {
    if (state.value case final now?) state = AsyncData('$now, edited');
  }
}

void main() {
  late ProviderContainer c;

  void signIn(String? id) => c
      .read(authStateProvider.notifier)
      .set(id == null ? const SignedOut() : SignedIn(userId: id, role: GlobalRole.student, displayName: id));

  setUp(() {
    _asked.clear();
    c = ProviderContainer();
    addTearDown(c.dispose);
    signIn('u1');
  });

  for (final (name, page, provider) in <(String, ProviderListenable<AsyncValue<String>>, ProviderOrFamily)>[
    ('a future', _future, _future),
    ('a family', _family('c1'), _family),
    ('a notifier', _notifier, _notifier),
  ]) {
    group(name, () {
      AsyncValue<String> now() => c.read(page);
      Future<void> answer(String text) async {
        now();
        _asked.last.complete(text);
        await pumpEventQueue();
      }

      for (final watched in [true, false]) {
        group(watched ? 'watched' : 'not watched', () {
          final seen = <String?>[];
          setUp(() async {
            seen.clear();
            if (watched) c.listen(page, (_, next) => seen.add(next.value));
            await answer('of u1');
            expect(now().value, 'of u1');
            seen.clear();
          });

          test('another account: no value while it loads, nor when it fails', () async {
            signIn('u2');
            expect(now().isLoading, isTrue);
            expect(now().hasValue, isFalse);
            expect(now().hasError, isFalse);
            _asked.last.completeError(StateError('offline'));
            await pumpEventQueue();
            expect(now().hasError, isTrue);
            expect(now().hasValue, isFalse);
            expect(seen, everyElement(isNull));
            // Theirs is kept over a refresh like any other.
            c.invalidate(provider);
            await answer('of u2');
            c.invalidate(provider);
            expect(now().value, 'of u2');
          });

          test('another account after a sign-out, and the first one again', () async {
            signIn(null);
            now();
            signIn('u2');
            expect(now().hasValue, isFalse);
            await answer('of u2');
            signIn('u1');
            expect(now().hasValue, isFalse);
          });

          test('the same account after a sign-out, and a refresh that fails: the value stays', () async {
            signIn(null);
            expect(now().value, 'of u1');
            signIn('u1');
            expect(now().value, 'of u1');
            c.invalidate(provider);
            expect(now().value, 'of u1');
            _asked.last.completeError(StateError('offline'));
            await pumpEventQueue();
            expect(now().hasError, isTrue);
            expect(now().value, 'of u1');
          });

          test('an answer to the last account that comes late is nobody\'s', () async {
            c.invalidate(provider);
            now();
            final late = _asked.last;
            signIn('u2');
            now();
            late.complete('of u1, late');
            await pumpEventQueue();
            expect(now().hasValue, isFalse);
          });
        });
      }
    });
  }

  test('whoever waits while the account changes gets the answer of the new one', () async {
    final waiting = c.read(_future.future);
    final late = _asked.last;
    signIn('u2');
    c.read(_future);
    late.complete('of u1, late');
    await pumpEventQueue();
    _asked.last.complete('of u2');
    expect(await waiting, 'of u2');
  });

  test('an edit in place finds nothing of the last account to edit', () async {
    c.read(_notifier);
    _asked.last.complete('of u1');
    await pumpEventQueue();
    signIn('u2');
    c.read(_notifier);
    _asked.last.completeError(StateError('offline'));
    await pumpEventQueue();
    c.read(_notifier.notifier).edit();
    expect(c.read(_notifier).hasValue, isFalse);
  });

  test('an override takes the place of the provider', () async {
    final o = ProviderContainer(overrides: [_future.overrideWith((ref) async => 'a'), _family.overrideWith((ref, id) async => id)]);
    addTearDown(o.dispose);
    expect(await o.read(_future.future), 'a');
    expect(await o.read(_family('b').future), 'b');
  });
}
