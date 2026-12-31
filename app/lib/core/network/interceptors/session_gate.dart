import 'dart:async';

import 'package:dio/dio.dart';

import '../../errors/app_error.dart';

/// Holds every request back while an account restored from this device has not been confirmed by the server.
///
/// Open at first. While held, the first request that comes runs the check and the others wait for the same one, so there is
/// one check, and one refresh, however many pages load at once. A request belongs to the account it was made for
/// ([account]): it goes out for that one or not at all.
class SessionGate {
  Future<void> Function()? _confirm;

  /// The check under way. It only ever completes; what became of the gate says whether a request may go.
  Completer<void>? _running;

  bool get held => _confirm != null;

  /// Moves whenever the requests made until now must not be sent any more ([drop]).
  int get account => _account;
  int _account = 0;

  /// Holds requests until [confirm] succeeds; a failure (no connection, an outage) leaves the gate held, and the next request
  /// runs it again. [confirm] calls [drop] itself when the session is over or someone else's.
  void hold(Future<void> Function() confirm) {
    _confirm = confirm;
    _settle();
  }

  /// The account is confirmed: whatever waits goes out.
  void open() {
    _confirm = null;
    _settle();
  }

  /// The session is over or another account's: whatever was made until now fails, also a request that has not reached the
  /// gate yet. Later ones pass.
  void drop() {
    _account++;
    open();
  }

  /// Completes when a request made for [madeFor] (now, unless given) may go out; else throws `client.errNetwork`.
  Future<void> pass([int? madeFor]) async {
    final mine = madeFor ?? _account;
    if (mine == _account && held) await _check();
    if (mine != _account || held) throw const AppError.network();
  }

  Future<void> _check() {
    if (_running case final running?) return running.future;
    final check = _running = Completer<void>();
    unawaited(_run(_confirm!, check));
    return check.future;
  }

  Future<void> _run(Future<void> Function() confirm, Completer<void> check) async {
    try {
      await confirm();
      if (identical(_running, check)) open();
    } on Object {
      // Still held; a check that hold, open or drop overtook has nobody waiting any more.
      if (identical(_running, check)) _settle();
    }
  }

  void _settle() {
    final running = _running;
    _running = null;
    running?.complete();
  }
}

const _own = 'session';
const _account = 'sessionAccount';

/// Options of a request that belongs to the session itself (its check, a sign-out) or concerns no account at all: it does not
/// wait at the gate.
Options ownRequest([Map<String, Object?> extra = const {}]) => Options(extra: {_own: true, ...extra});

/// Notes on [options] whose request it is. As the request is made: Dio runs its first interceptor only in a later turn of the
/// event loop, when somebody else may be signed in. A replay keeps the note of the first try.
void stampAccount(RequestOptions options, SessionGate gate) => options.extra.putIfAbsent(_account, () => gate.account);

/// The first interceptor: nothing else is done for a request that will not be sent.
class SessionGateInterceptor extends Interceptor {
  SessionGateInterceptor(this.gate);
  final SessionGate gate;

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    if (options.extra[_own] == true) return handler.next(options);
    try {
      await gate.pass(options.extra[_account] as int?);
    } on AppError catch (e) {
      return handler.reject(DioException(requestOptions: options, type: DioExceptionType.connectionError, error: e));
    }
    handler.next(options);
  }
}
