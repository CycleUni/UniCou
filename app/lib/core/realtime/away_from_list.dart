import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/providers.dart';
import 'course_changed.dart' show HintLedger;
import 'live_controller.dart' show liveProvider;
import 'live_socket.dart' show LiveStatus;

/// A list whose row was opened on a page above it, and what may have changed in it by the time that page closes. The list is read
/// again only when something may have: this App wrote something meanwhile, a hint the list has not read for came, the course
/// channel was not open the whole time (then nobody would have said), or the page was open for long.
///
///     final away = AwayFromList(ref, courseId, ledger: _ledger, scopes: const ['activities']);
///     await context.push(…);
///     if (mounted && away.mayHaveChanged) await _list.reload();
class AwayFromList {
  AwayFromList(this._ref, this._courseId, {this.ledger, this.scopes = const []}) : _writes = _ref.read(apiClientProvider).writes {
    final live = _ref.read(liveProvider(_courseId));
    _open = live.status == LiveStatus.open;
    _reconnects = live.reconnectRevision;
  }

  /// What is pushed covers every list this is used on; this bounds how long a miss could last, above all on a connection that looks
  /// open but lets nothing through (a phone that changed networks), which nothing here can tell from a quiet one.
  static const maxAge = Duration(minutes: 1);

  final WidgetRef _ref;
  final String _courseId;
  final HintLedger? ledger;

  /// The `course.changed` scopes that speak of this list, checked against [ledger].
  final List<String> scopes;

  final int _writes;
  final _since = Stopwatch()..start();
  late final bool _open;
  late final int _reconnects;

  /// Read while the list is still mounted.
  bool get mayHaveChanged {
    // Read again since (the page above saved and said so): only what was written after that read counts.
    final known = math.max(_writes, ledger?.writesAtRead ?? _writes);
    if (_ref.read(apiClientProvider).writes != known || _since.elapsed > maxAge) return true;
    final live = _ref.read(liveProvider(_courseId));
    if (!_open || live.status != LiveStatus.open || live.reconnectRevision != _reconnects) return true;
    return ledger != null && !ledger!.upToDate(scopes);
  }
}
