import 'dart:async';
import 'dart:convert';

import 'package:unicou_app/core/realtime/live_connection.dart';

/// Scriptable socket: the test opens / fails / closes it and pushes server frames.
class FakeLiveConnection implements LiveConnection {
  FakeLiveConnection(this.uri, this.protocols);

  final Uri uri;
  final List<String> protocols;
  final _ready = Completer<void>();
  final _frames = StreamController<Object?>();
  final sent = <Map<String, dynamic>>[];
  int? _closeCode;
  bool closedByClient = false;

  @override
  Future<void> get ready => _ready.future;
  @override
  Stream<Object?> get stream => _frames.stream;
  @override
  int? get closeCode => _closeCode;

  @override
  void send(String text) => sent.add(jsonDecode(text) as Map<String, dynamic>);

  @override
  Future<void> close([int? code]) async {
    closedByClient = true;
    if (!_frames.isClosed) await _frames.close();
  }

  void open() => _ready.complete();

  void failHandshake() {
    _ready.completeError(StateError('handshake'));
    unawaited(_frames.close());
  }

  void push(String type, {int seq = 0, int ts = 0, bool replay = false, Map<String, Object?> data = const {}}) =>
      _frames.add(jsonEncode({'v': 1, 'type': type, 'seq': seq, 'ts': ts, if (replay) 'replay': true, 'data': data}));

  void serverClose(int code) {
    _closeCode = code;
    unawaited(_frames.close());
  }

  List<String> get sentTypes => [for (final m in sent) m['type'] as String];
}

/// Records every connection the socket makes.
class FakeConnector {
  final connections = <FakeLiveConnection>[];
  FakeLiveConnection get last => connections.last;

  LiveConnection call(Uri uri, List<String> protocols) {
    final c = FakeLiveConnection(uri, protocols);
    connections.add(c);
    return c;
  }
}
