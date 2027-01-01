// Riverpod carries the last value into every rebuild, where nothing in its public API can take it out again: `state =` merges it
// back in, and a FutureProvider has no state to set. So the elements of its own providers are extended here, and only here, as its
// code generator does. An upgrade of Riverpod that changes them fails to compile, or fails account_provider_test.dart.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';

import 'package:flutter_riverpod/src/internals.dart';

import 'auth_state.dart';

/// Providers of what the server says to the person signed in. Like Riverpod's own, a rebuild keeps the last value until the new one
/// is there, so a refresh does not blank the page, with one difference: a value read for one account is gone as soon as another one
/// is signed in. Whoever reads `value` or `hasValue`, a page, a role gate or a badge, needs no check of its own.
///
/// Signed out, the value stays, for the same person may come back. The provider still has to watch the account itself: this drops
/// the value of a rebuild and starts none.
final class AccountFutureProvider<T> extends $FunctionalProvider<AsyncValue<T>, T, FutureOr<T>>
    with $FutureModifier<T>, $FutureProvider<T>, LegacyProviderMixin<AsyncValue<T>> {
  AccountFutureProvider(this._create, {super.retry})
    : super(name: null, from: null, argument: null, dependencies: null, $allTransitiveDependencies: null, isAutoDispose: false);

  AccountFutureProvider._of(
    this._create, {
    required super.name,
    required super.from,
    required super.argument,
    required super.dependencies,
    required super.$allTransitiveDependencies,
    required super.isAutoDispose,
    required super.retry,
  });

  /// [AccountFutureProvider] with a parameter.
  static AccountFutureProviderFamily<T, A> family<T, A>(FutureOr<T> Function(Ref ref, A arg) create, {Retry? retry}) =>
      AccountFutureProviderFamily._(create, retry: retry);

  final FutureOr<T> Function(Ref ref) _create;

  @override
  FutureOr<T> create(Ref ref) => _create(ref);

  @override
  $FutureProviderElement<T> $createElement($ProviderPointer pointer) => _FutureElement(pointer);
}

final class AccountFutureProviderFamily<T, A> extends FunctionalFamily<AsyncValue<T>, T, A, FutureOr<T>, AccountFutureProvider<T>> {
  AccountFutureProviderFamily._(super._createFn, {super.retry})
    : super(
        providerFactory: AccountFutureProvider<T>._of,
        name: null,
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: false,
      );
}

/// [AccountFutureProvider] for an [AsyncNotifier].
final class AccountNotifierProvider<N extends AsyncNotifier<T>, T> extends $AsyncNotifierProvider<N, T>
    with LegacyProviderMixin<AsyncValue<T>> {
  AccountNotifierProvider(this._create, {super.retry})
    : super(name: null, from: null, argument: null, dependencies: null, $allTransitiveDependencies: null, isAutoDispose: false);

  final N Function() _create;

  @override
  N create() => _create();

  @override
  $AsyncNotifierProviderElement<N, T> $createElement($ProviderPointer pointer) => _NotifierElement(pointer);
}

class _FutureElement<T> = $FutureProviderElement<T> with _OfAccount<T>;

class _NotifierElement<N extends $AsyncNotifier<T>, T> = $AsyncNotifierProviderElement<N, T> with _OfAccount<T>;

mixin _OfAccount<T> on ElementWithFuture<AsyncValue<T>, T> {
  /// The last account this was built for: any value held is theirs, or from before anyone was signed in.
  String? _account;
  bool _dropping = false;

  /// What the next state takes the previous value from.
  @override
  AsyncValue<T> get value => _dropping ? AsyncLoading<T>() : super.value;

  /// Every build starts here, with "loading" on top of what was there before; nobody is told until the build has run.
  @override
  void initState(Ref ref) {
    final auth = ref.read(authStateProvider);
    if (auth is SignedIn && auth.userId != _account) {
      _account = auth.userId;
      _dropping = true;
    }
    try {
      super.initState(ref);
    } finally {
      _dropping = false;
    }
  }
}
