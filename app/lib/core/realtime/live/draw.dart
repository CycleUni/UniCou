import '../live_socket.dart' show LiveEnvelope;

/// The latest `draw.result` (T-INT-01/02, SDD §10.10): raw data plus `you`, with a serial per event.
class LiveDraw {
  const LiveDraw({required this.data, required this.serial});
  final Map<String, dynamic> data;
  final int serial;

  String get drawId => data['draw_id'] as String? ?? '';
}

/// The latest `draw.result`, with a serial that grows per event.
LiveDraw? reduceDraw(LiveDraw? last, LiveEnvelope e) =>
    e.type == 'draw.result' ? LiveDraw(data: Map<String, dynamic>.of(e.data), serial: (last?.serial ?? 0) + 1) : last;
