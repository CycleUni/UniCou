/// A socket ticket handed out with a page's first read (`GET /me/home`, `GET /courses/{cid}?open=true`): the
/// subprotocols that open its socket, good for `expires_in` seconds, so the first connect asks for no ticket of its own.
class LiveTicket {
  const LiveTicket({required this.protocols, required this.expiresAt});

  factory LiveTicket.fromJson(Map<String, dynamic> j, {required int receivedAt}) => LiveTicket(
    protocols: [for (final p in (j['protocols'] as List<dynamic>? ?? const [])) p as String],
    expiresAt: receivedAt + ((j['expires_in'] as num?)?.toInt() ?? 0) * 1000,
  );

  /// The ticket under [key] of a page's answer, if it brought one.
  static LiveTicket? of(Map<String, dynamic> j, String key, {required int receivedAt}) {
    final t = j[key];
    return t is Map ? LiveTicket.fromJson(Map<String, dynamic>.from(t), receivedAt: receivedAt) : null;
  }

  final List<String> protocols;

  /// Local ms.
  final int expiresAt;

  /// Still usable at local [nowMs], with room for the connect itself.
  bool freshAt(int nowMs) => protocols.isNotEmpty && nowMs < expiresAt - 10000;
}
