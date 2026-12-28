import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'live_socket.dart';

/// Between Home's socket (`HomeLive`) and the course channels (`LiveController`), which do not know each other: while this
/// copy of the App is the only one of this person with Home open ([alone]), a course sends what changes on Home over the
/// course's own socket ([changes]). Told through Home's socket it costs the server one request a person, for a whole class
/// at every question.
class HomeRelay {
  /// Home's socket is up and the server says no other copy has one (SDD §22.10). Never true without a server that says so.
  ValueListenable<bool> get alone => _alone;
  final _alone = ValueNotifier<bool>(false);
  bool _disposed = false;

  void setAlone(bool alone) {
    if (!_disposed) _alone.value = alone;
  }

  final _changes = StreamController<LiveEnvelope>.broadcast();

  /// `home.changed` frames that came over a course's socket.
  Stream<LiveEnvelope> get changes => _changes.stream;

  void add(LiveEnvelope e) {
    if (!_disposed) _changes.add(e);
  }

  void dispose() {
    _disposed = true;
    _alone.dispose();
    unawaited(_changes.close());
  }
}

final homeRelayProvider = Provider<HomeRelay>((ref) {
  final relay = HomeRelay();
  ref.onDispose(relay.dispose);
  return relay;
});
