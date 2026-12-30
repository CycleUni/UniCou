import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../core/realtime/live_connection.dart';
import 'demo_english.dart';
import 'demo_exams.dart';
import 'demo_fixtures.dart';
import 'demo_world.dart';

/// The demo build's whole server, in memory (lib/main_demo.dart). It answers the API from a recorded course (made-up
/// people, demo_fixtures.dart; in English through demo_english.dart), fills in the rest of the App (demo_world.dart)
/// and delegates live class state to [DemoWorld.liveDesk]. Nothing leaves the page; a reload starts over.
class DemoBackend {
  DemoBackend({
    Random? random,
    DateTime Function()? clock,
    this.english = false,
    this.student = false,
    Uri? page,
    bool inSeb = false,
    bool inTakeATest = false,
    this.takeATestSecure,
  }) : _random = random ?? Random(),
       _clock = clock ?? DateTime.now {
    final data = jsonDecode(demoFixturesJson) as Map<String, dynamic>;
    _shift = _now() - (data['recorded_at'] as num).toInt();
    _routes = (data['routes'] as Map<String, dynamic>).map((k, v) => MapEntry(k, _shifted(v)));
    _roster = [
      for (final r in _list(_route('GET /attendance/$recordedSheetId/records?limit=100')?['results']))
        {'user_id': r['user_id'], 'display_name': r['display_name'], 'student_no': r['student_no'], 'seat_no': r['seat_no']},
    ];
    world = DemoWorld(
      en: english,
      student: student,
      page: page ?? Uri.parse('https://demo.invalid/demo/'),
      inSeb: inSeb,
      inTakeATest: inTakeATest,
      now: _now,
      recorded: _recorded,
      roster: _roster,
      random: _random,
    )..push = _pushTo;
    world.liveDesk.projectorScreens = _projectorScreens;
  }

  /// Whether Take a Test has locked the PC, asked anew for each status request: it may lock a moment after the page loads.
  final Future<bool?> Function()? takeATestSecure;

  /// The made-up data in English (`?lang=en`).
  final bool english;

  /// `?as=student`: signed in as a student of the course; the teacher's part plays by itself.
  final bool student;
  late final DemoWorld world;

  /// Reads nobody planned for: the App shows them as "not in the demo", and the tests fail on them.
  final unhandled = <String>[];

  static const courseId = demoCourseId;
  static const questionId = '01a28c36-3d6a-709e-9665-37141b9f390f';
  static const examId = '01a28bef-33bb-759e-929c-4b9f9fd7b804';
  static const recordedSheetId = '01a28c35-8dc1-722f-9838-e0fcba46aaa4';

  final Random _random;
  final DateTime Function() _clock;
  late final int _shift;
  late final Map<String, Object?> _routes;
  late final List<Map<String, dynamic>> _roster;
  final _connections = <DemoLiveConnection>{};
  int _seq = 1000;

  int _now() => _clock().millisecondsSinceEpoch;

  // ── recorded answers ──────────────────────────────────────

  /// Epoch milliseconds in the recording move to the same distance from now, so "today" is today; names made of a date
  /// (an attendance sheet, a day's folder) follow, and the texts are in the demo's language.
  Object? _shifted(Object? v) => switch (v) {
    final int n when n > 1700000000000 && n < 1900000000000 => n + _shift,
    final String s => english ? demoEnglish(s) : s,
    final Map<String, dynamic> m => _redated(m.map((k, x) => MapEntry(k, _shifted(x)))),
    final List<dynamic> l => [for (final x in l) _shifted(x)],
    _ => v,
  };

  static final _dateTitle = RegExp(r'^\d{4}-\d\d-\d\d \d\d:\d\d$');

  static Map<String, dynamic> _redated(Map<String, dynamic> m) {
    if (m['title'] case final String t when _dateTitle.hasMatch(t) && m['opened_at'] is int) m['title'] = _stamp(m['opened_at'] as int);
    if (m['auto_date'] is String) m['name'] = m['auto_date'] = _stamp(m['created_at'] as int).substring(0, 10);
    return m;
  }

  /// `2026-12-19 10:50`, on the visitor's clock.
  static String _stamp(int ms) => DateTime.fromMillisecondsSinceEpoch(ms).toString().substring(0, 16);

  Map<String, dynamic>? _route(String key) {
    final v = _routes[key];
    return v == null ? null : _copy(v) as Map<String, dynamic>;
  }

  /// A fresh copy of what was recorded for `GET` [path], or null. A query in [path] must be in the recording's too.
  Object? _recorded(String path) {
    final want = Uri.parse(path);
    for (final e in _routes.entries) {
      final u = Uri.parse(e.key.substring('GET '.length));
      if (u.path == want.path && want.queryParameters.entries.every((q) => u.queryParameters[q.key] == q.value)) return _copy(e.value);
    }
    return null;
  }

  static Object? _copy(Object? v) => jsonDecode(jsonEncode(v));
  static List<Map<String, dynamic>> _list(Object? v) => [
    for (final x in (v as List<dynamic>? ?? const [])) Map<String, dynamic>.from(x as Map),
  ];

  // ── the socket ────────────────────────────────────────────

  LiveConnection connect(Uri uri, List<String> protocols) {
    // The personal channel has no course, and stays quiet.
    final c = DemoLiveConnection(this, course: RegExp('/courses/([^/]+)/').firstMatch(uri.path)?[1]);
    _connections.add(c);
    return c;
  }

  void _hello(DemoLiveConnection c) {
    final cid = c.course;
    if (cid == null) return c.push(_frame('snapshot', {'server_now': _now(), 'attendance': <Object>[], 'activities': <Object>[]}));
    c.push(_frame('snapshot', world.liveDesk.hello(cid)));
    world.entered(cid);
  }

  int _projectorScreens(String cid) => _connections.where((c) => c.course == cid && c.view == 'projector').length;

  void _onViewChanged(DemoLiveConnection c) {
    final cid = c.course;
    if (cid == null) return;
    final frame = _frame('projector.cursor', world.liveDesk.projectorState(cid), seq: 0);
    for (final conn in _connections) {
      if (conn.course == cid && conn.view != 'projector') conn.push(frame);
    }
  }

  Map<String, dynamic> _frame(String type, Map<String, dynamic> data, {int? seq}) => {
    'v': 1,
    'type': type,
    'seq': seq ?? ++_seq,
    'ts': _now(),
    'data': data,
  };

  /// A frame for everyone on one course's channel.
  void _pushTo(String course, String type, Map<String, dynamic> data) {
    final f = _frame(type, data);
    for (final c in _connections) {
      if (c.course == course) c.push(f);
    }
  }

  // ── routing ───────────────────────────────────────────────

  Future<(int, Object?)> handle(String method, String path, String query, Object? data) async {
    final body = data is Map ? Map<String, dynamic>.from(data) : (data is String && data.isNotEmpty ? _decode(data) : <String, dynamic>{});
    final q = Uri.splitQueryString(query);

    if (world.inTakeATest && path.endsWith('/seb/status')) world.takeATestLocked = await takeATestSecure?.call() ?? false;
    final answered = world.answer(method, path, q, body);
    if (answered != null) return answered;
    if (world.refuses(method, path)) return (403, _error('client.errDemoReadOnly'));
    unhandled.add('$method $path');
    return method == 'GET' ? (404, _error('client.errDemoNoData')) : (403, _error('client.errDemoReadOnly'));
  }

  static Map<String, dynamic> _decode(String s) {
    try {
      return Map<String, dynamic>.from(jsonDecode(s) as Map);
    } on Object {
      return {};
    }
  }

  static Map<String, dynamic> _error(String code) => {
    'error': {'code': code},
  };
}

/// Dio's transport in the demo: every request goes to [DemoBackend.handle] instead of the network.
class DemoAdapter implements HttpClientAdapter {
  DemoAdapter(this.backend, {this.staticFile});
  final DemoBackend backend;

  /// Reads one of the demo's own static files (a path relative to /demo/); null = there are none (tests).
  final Future<List<int>?> Function(String path)? staticFile;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    var path = options.uri.path;
    final at = path.indexOf('/api/v1');
    if (at >= 0) path = path.substring(at + '/api/v1'.length);
    // A beat of latency, so spinners and pushes arrive in a believable order.
    await Future<void>.delayed(const Duration(milliseconds: 60));
    // An upload's bytes come as a stream; they stay in the page.
    final data = options.method == 'PUT' && path.startsWith('/uploads/') && requestStream != null
        ? {
            'bytes': [await for (final chunk in requestStream) ...chunk],
            'content_type': options.contentType,
          }
        : options.data;
    var (status, body) = at < 0 && (path.startsWith('/templates/') || path.startsWith('/seb/'))
        ? await _static(path.substring(1))
        : await backend.handle(options.method, path, options.uri.query, data);
    if (body is DemoFile) (status, body) = await _static(body.path);
    if (body is Uint8List || body is List<int>) return ResponseBody.fromBytes(body! as List<int>, status);
    return ResponseBody.fromString(
      body is String ? body : jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [body is String ? Headers.textPlainContentType : Headers.jsonContentType],
      },
    );
  }

  /// The site's question templates and the SEB settings files, which the demo carries as its own static files
  /// (tool/build_demo.sh, tool/gen_demo_seb.dart).
  Future<(int, Object?)> _static(String path) async {
    final bytes = await staticFile?.call(path);
    return bytes == null ? (404, DemoBackend._error('client.errDemoNoData')) : (200, bytes);
  }

  @override
  void close({bool force = false}) {}
}

/// The live channel in the demo: answers `hello` with a snapshot and carries the backend's pushes.
class DemoLiveConnection implements LiveConnection {
  DemoLiveConnection(this._backend, {this.course});
  final DemoBackend _backend;

  /// The course whose channel this is; null for the personal one.
  final String? course;
  String view = 'console';
  final _frames = StreamController<Object?>();

  @override
  Future<void> get ready => Future.value();

  @override
  Stream<Object?> get stream => _frames.stream;

  @override
  int? get closeCode => null;

  void push(Map<String, dynamic> frame) {
    if (!_frames.isClosed) _frames.add(jsonEncode(frame));
  }

  @override
  void send(String text) {
    final m = DemoBackend._decode(text);
    if (m['type'] == 'hello') {
      scheduleMicrotask(() => _backend._hello(this));
    } else if (m['type'] == 'view') {
      final mode = (m['data'] as Map?)?['mode'];
      if (mode == 'projector' || mode == 'console') {
        final changed = (view == 'projector') != (mode == 'projector');
        view = mode as String;
        if (changed) scheduleMicrotask(() => _backend._onViewChanged(this));
      }
    }
  }

  @override
  Future<void> close([int? code]) async {
    final wasProjector = view == 'projector';
    view = 'console';
    _backend._connections.remove(this);
    if (wasProjector) _backend._onViewChanged(this);
    await _frames.close();
  }
}
