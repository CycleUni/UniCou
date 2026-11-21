import 'dart:async';

import 'package:web_socket_channel/web_socket_channel.dart';

/// The slice of a WebSocket that LiveSocket needs; tests substitute a fake.
abstract class LiveConnection {
  /// Completes when the handshake succeeded; errors when it failed.
  Future<void> get ready;

  /// Text frames from the server; done when the socket closes.
  Stream<Object?> get stream;

  /// Close code once [stream] is done (null when the socket never opened or the platform hides it).
  int? get closeCode;

  void send(String text);

  Future<void> close([int? code]);
}

typedef LiveConnector = LiveConnection Function(Uri uri, List<String> protocols);

/// `WebSocketChannel.connect` works the same on Web and native (SDD §16.7).
class WebSocketLiveConnection implements LiveConnection {
  WebSocketLiveConnection(Uri uri, List<String> protocols) : _channel = WebSocketChannel.connect(uri, protocols: protocols);

  final WebSocketChannel _channel;

  @override
  Future<void> get ready => _channel.ready;

  @override
  Stream<Object?> get stream => _channel.stream;

  @override
  int? get closeCode => _channel.closeCode;

  @override
  void send(String text) => _channel.sink.add(text);

  @override
  Future<void> close([int? code]) => _channel.sink.close(code);
}

LiveConnection connectWebSocket(Uri uri, List<String> protocols) => WebSocketLiveConnection(uri, protocols);
