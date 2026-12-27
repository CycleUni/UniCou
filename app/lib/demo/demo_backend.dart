import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../core/realtime/live_connection.dart';
import 'demo_english.dart';
import 'demo_fixtures.dart';
import 'demo_world.dart';

/// The demo build's whole server, in memory (lib/main_demo.dart). It answers the API from a recorded course (made-up
/// people, demo_fixtures.dart; in English through demo_english.dart), fills in the rest of the App (demo_world.dart)
/// and plays the parts of the class the guide shows: an attendance students check in to, a question students answer, an
/// exam to grade. Nothing leaves the page; a reload starts over.
class DemoBackend {
  DemoBackend({Random? random, DateTime Function()? clock, this.english = false, this.student = false})
    : _random = random ?? Random(),
      _clock = clock ?? DateTime.now {
    final data = jsonDecode(demoFixturesJson) as Map<String, dynamic>;
    _shift = _now() - (data['recorded_at'] as num).toInt();
    _routes = (data['routes'] as Map<String, dynamic>).map((k, v) => MapEntry(k, _shifted(v)));
    _snapshot = Map<String, dynamic>.from(_shifted(data['snapshot']) as Map);
    _roster = [
      for (final r in _list(_route('GET /attendance/$recordedSheetId/records?limit=100')?['results']))
        {'user_id': r['user_id'], 'display_name': r['display_name'], 'student_no': r['student_no'], 'seat_no': r['seat_no']},
    ];
    world = DemoWorld(en: english, student: student, now: _now, recorded: _recorded, roster: _roster, random: _random)..push = _pushTo;
  }

  /// The made-up data in English (`?lang=en`).
  final bool english;

  /// `?as=student`: signed in as a student of the course; the teacher's part plays by itself.
  final bool student;
  late final DemoWorld world;

  /// Reads nobody planned for: the App shows them as "not in the demo", and the tests fail on them.
  final unhandled = <String>[];

  static const courseId = '01a28bda-6bdf-7366-b486-75cb911f5b38';
  static const questionId = '01a28c36-3d6a-709e-9665-37141b9f390f';
  static const examId = '01a28bef-33bb-759e-929c-4b9f9fd7b804';
  static const recordedSheetId = '01a28c35-8dc1-722f-9838-e0fcba46aaa4';

  final Random _random;
  final DateTime Function() _clock;
  late final int _shift;
  late final Map<String, Object?> _routes;
  late final Map<String, dynamic> _snapshot;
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
    if (c.course != courseId) return c.push(_frame('snapshot', {'server_now': _now(), 'attendance': <Object>[], 'activities': <Object>[]}));
    if (student && _sheet == null) _playTeacher();
    c.push(_frame('snapshot', {..._snapshot, ..._liveNow()}));
  }

  /// The student's side: attendance is open when they arrive, and a question follows.
  void _playTeacher() {
    _startAttendance({'code_required': false});
    Timer(const Duration(seconds: 4), () {
      if (_qPhase == 'ready') _openQuestion({'duration_sec': 300});
    });
  }

  Map<String, dynamic> _frame(String type, Map<String, dynamic> data) => {'v': 1, 'type': type, 'seq': ++_seq, 'ts': _now(), 'data': data};

  void _push(String type, Map<String, dynamic> data) => _pushTo(courseId, type, data);

  /// A frame for everyone on one course's channel.
  void _pushTo(String course, String type, Map<String, dynamic> data) {
    final f = _frame(type, data);
    for (final c in _connections) {
      if (c.course == course) c.push(f);
    }
  }

  /// What the course's live channel holds right now (snapshot and GET /courses/:cid/live).
  Map<String, dynamic> _liveNow() => {
    'server_now': _now(),
    'attendance': [if (_sheet != null && _sheet!['status'] == 'open') _sheetSummary()],
    'activities': [if (_q != null && _qPhase != 'closed') _qSummary()],
  };

  // ── attendance ────────────────────────────────────────────

  Map<String, dynamic>? _sheet;
  final _records = <String, Map<String, dynamic>>{};
  Timer? _checkIns;

  Map<String, int> _counts() {
    final c = {'on_time': 0, 'late': 0, 'leave': 0, 'absent': 0, 'out_of_range': 0, 'roster': _records.length};
    for (final r in _records.values) {
      final s = r['status'] as String;
      c[s] = (c[s] ?? 0) + 1;
    }
    return c;
  }

  Map<String, dynamic> _sheetSummary() => {
    'attendance_id': _sheet!['id'],
    'phase': 'open',
    'title': _sheet!['title'],
    'mode': _sheet!['mode'],
    'opened_at': _sheet!['opened_at'],
    'on_time_until': _sheet!['on_time_until'],
    'closes_at': _sheet!['closes_at'],
    'code_required': _sheet!['code_required'],
    if (!student) 'counts': _counts() else if (_records[_meId]?['status'] != 'absent') 'mine': _checkedIn(),
  };

  String get _meId => _roster.first['user_id'] as String;
  Map<String, dynamic> _checkedIn() => {
    'status': _records[_meId]!['status'],
    'checked_in_at': _records[_meId]!['checked_in_at'],
    'gps_flag': 'none',
  };

  Map<String, dynamic> _checkIn() {
    _records[_meId]!
      ..['status'] = 'on_time'
      ..['checked_in_at'] = _now()
      ..['source'] = 'student';
    return _checkedIn();
  }

  Map<String, dynamic> _startAttendance(Map<String, dynamic> body) {
    _checkIns?.cancel();
    final t = _now();
    final onTime = (body['on_time_min'] as num?)?.toInt() ?? 3;
    final late = (body['late_min'] as num?)?.toInt() ?? 5;
    final local = _clock();
    String two(int n) => n.toString().padLeft(2, '0');
    _sheet = {
      'id': 'demo-attendance-$t',
      'course_id': courseId,
      'title': '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}',
      'mode': body['mode'] ?? 'quick',
      'status': 'open',
      'on_time_min': onTime,
      'late_min': late,
      'record_late': body['record_late'] ?? true,
      'code_required': body['code_required'] ?? true,
      'radius_m': body['radius_m'] ?? 100,
      'center': null,
      'scheduled_open_at': null,
      'schedule_id': null,
      'opened_at': t,
      'on_time_until': t + onTime * 60000,
      'closes_at': t + (onTime + late) * 60000,
      'closed_at': null,
      'close_reason': null,
      'record_count': 0,
      'show_on_home': body['show_on_home'] ?? true,
      'rev': 0,
      'created_at': t,
    };
    _records
      ..clear()
      ..addAll({
        for (final s in _roster)
          s['user_id'] as String: {
            ...s,
            'status': 'absent',
            'leave_type': null,
            'checked_in_at': null,
            'source': 'system',
            'gps': null,
            'gps_flag': 'none',
            'rev': 0,
          },
      });
    _push('attendance.opened', {
      'attendance_id': _sheet!['id'],
      'title': _sheet!['title'],
      'mode': _sheet!['mode'],
      'opened_at': t,
      'on_time_until': _sheet!['on_time_until'],
      'closes_at': _sheet!['closes_at'],
      'code_required': _sheet!['code_required'],
    });
    // A class arriving: a few right away, then one every second or two; a handful never come.
    final order = [..._records.keys]..shuffle(_random);
    if (student) order.remove(_meId);
    final coming = order.take(_records.length - 4).toList();
    var i = 0;
    _checkIns = Timer.periodic(const Duration(milliseconds: 1300), (timer) {
      if (_sheet?['status'] != 'open' || i >= coming.length) return timer.cancel();
      for (var n = 0; n < 1 + _random.nextInt(2) && i < coming.length; n++) {
        final r = _records[coming[i++]]!;
        if (r['status'] != 'absent') continue;
        r
          ..['status'] = _now() <= (_sheet!['on_time_until'] as int) ? 'on_time' : 'late'
          ..['checked_in_at'] = _now()
          ..['source'] = 'student';
        if (student) continue;
        _push('attendance.updated', {
          'attendance_id': _sheet!['id'],
          'counts': _counts(),
          'changed': {'user_id': r['user_id'], 'status': r['status'], 'gps_flag': 'none'},
        });
      }
    });
    return Map<String, dynamic>.from(_sheet!);
  }

  Map<String, dynamic> _closeAttendance() {
    _checkIns?.cancel();
    final t = _now();
    _sheet!
      ..['status'] = 'closed'
      ..['closed_at'] = t
      ..['close_reason'] = 'manual'
      ..['record_count'] = _records.length;
    _push('attendance.closed', {'attendance_id': _sheet!['id'], 'closed_at': t, 'reason': 'manual'});
    Timer(
      const Duration(milliseconds: 800),
      () => _push('attendance.settled', {'attendance_id': _sheet!['id'], 'record_count': _records.length}),
    );
    return {'status': 'closing', 'closed_at': t};
  }

  /// Six codes from the current 10-second step, like the server (they only need to look right).
  Map<String, dynamic> _codes() {
    final t = _now();
    final start = t - t % 10000;
    String code(int step) => ((step ~/ 10000 * 7919 + 104729) % 900000 + 100000).toString();
    return {
      'server_now': t,
      'step_ms': 10000,
      'grace_ms': 5000,
      'codes': [
        for (var k = 0; k < 6; k++) {'code': code(start + k * 10000), 'starts_at': start + k * 10000, 'ends_at': start + (k + 1) * 10000},
      ],
    };
  }

  // ── a question in class ───────────────────────────────────

  Map<String, dynamic>? _q;
  String _qPhase = 'ready';
  bool _qRevealed = false;
  bool _qShowNames = false;
  int? _qOpenedAt;
  int? _qEndsAt;
  final _answers = <Map<String, dynamic>>[];
  Timer? _answering;

  Map<String, dynamic> _question() => _q ??= _route('GET /activities/$questionId')!;
  Map<String, dynamic> get _item => _list(_question()['items']).first;
  List<Map<String, dynamic>> get _options => _list(_item['options']);
  String? get _key => _options.where((o) => o['is_correct'] == true).firstOrNull?['id'] as String?;

  List<Map<String, dynamic>> _itemsFor({required bool withKey}) => [
    for (final it in _list(_question()['items']))
      {
        ...it,
        'options': [
          for (final o in _list(it['options']))
            {
              for (final e in o.entries)
                if (e.key != 'misconception' && (withKey || e.key != 'is_correct')) e.key: e.value,
            },
        ],
      },
  ];

  Map<String, dynamic> _qSummary() => {
    'activity_id': questionId,
    'run_no': 1,
    'phase': _qPhase,
    'title': _question()['title'],
    'kind': 'question',
    'answer_mode': 'individual',
    'anonymous': false,
    'allow_revise': false,
    'revealed': _qRevealed,
    'show_names': _qShowNames,
    'opened_at': _qOpenedAt,
    'ends_at': _qEndsAt,
    'answered_count': _answers.length,
    'items': _itemsFor(withKey: _qRevealed),
    if (_answers.where((a) => a['user_id'] == _meId).firstOrNull case final a? when student)
      'mine': [
        {'item_id': a['item_id'], 'rev': a['rev']},
      ],
  };

  /// The student's own answer; the class finishes shortly after.
  Map<String, dynamic> _answer(Map<String, dynamic> body) {
    final answer = Map<String, dynamic>.from(body['answer'] as Map? ?? const {});
    _answers
      ..removeWhere((a) => a['user_id'] == _meId)
      ..add({
        'response_id': 'demo-response-$_meId',
        'item_id': _item['id'],
        'answer': answer,
        'is_correct': (answer['options'] as List?)?.singleOrNull == _key,
        'submitted_at': _now(),
        'rev': 1,
        'user_id': _meId,
        'display_name': _roster.first['display_name'],
      });
    Timer(const Duration(seconds: 12), () {
      if (_qPhase != 'open') return;
      _patchQuestion({'revealed': true});
      _closeQuestion();
    });
    return {'rev': 1, 'accepted_at': _now(), 'ends_at': _qEndsAt, 'revise_allowed': false};
  }

  Map<String, dynamic> _qStats({bool students = false}) {
    final counts = {for (final o in _options) o['id'] as String: 0};
    for (final a in _answers) {
      final id = ((a['answer'] as Map)['options'] as List).first as String;
      counts[id] = (counts[id] ?? 0) + 1;
    }
    final item = {
      'item_id': _item['id'],
      'type': _item['type'],
      'answered_count': _answers.length,
      'option_counts': counts,
      'correct_count': _answers.where((a) => a['is_correct'] == true).length,
      if (!students) 'answered_user_ids': [for (final a in _answers) a['user_id']],
    };
    return {
      'activity_id': questionId,
      'run_no': 1,
      'answered_count': _answers.length,
      'roster_count': _roster.length,
      'items': [item],
      if (students) 'audience': 'students',
    };
  }

  void _pushStats() {
    _push('stats.update', _qStats());
    if (_qRevealed) _push('stats.update', _qStats(students: true));
  }

  Map<String, dynamic> _openQuestion(Map<String, dynamic> body) {
    _answering?.cancel();
    final t = _now();
    final duration = (body['duration_sec'] as num?)?.toInt() ?? (_question()['duration_sec'] as num?)?.toInt() ?? 120;
    _qPhase = 'open';
    _qRevealed = false;
    _qShowNames = false;
    _qOpenedAt = t;
    _qEndsAt = t + duration * 1000;
    _answers.clear();
    _push('activity.opened', {..._qSummary()}..remove('phase'));
    // Most of the class answers within half a minute; the right option is the most popular, not the only one.
    final weights = [for (final o in _options) o['id'] == _key ? 7 : 1 + _random.nextInt(2)];
    final total = weights.fold(0, (a, b) => a + b);
    final students = [..._roster.skip(student ? 1 : 0)]..shuffle(_random);
    final answering = students.take(_roster.length - 3 - _random.nextInt(3)).toList();
    var i = 0;
    _answering = Timer.periodic(const Duration(milliseconds: 700), (timer) {
      if (_qPhase != 'open' || i >= answering.length) return timer.cancel();
      for (var n = 0; n < 1 + _random.nextInt(2) && i < answering.length; n++) {
        final s = answering[i++];
        var pick = _random.nextInt(total);
        var k = 0;
        while (pick >= weights[k]) {
          pick -= weights[k++];
        }
        final option = _options[k]['id'] as String;
        _answers.add({
          'response_id': 'demo-response-${s['user_id']}',
          'item_id': _item['id'],
          'answer': {
            'options': [option],
          },
          'is_correct': option == _key,
          'submitted_at': _now(),
          'rev': 1,
          'user_id': s['user_id'],
          'display_name': s['display_name'],
        });
      }
      if (!student) _pushStats();
    });
    return _questionJson();
  }

  Map<String, dynamic> _patchQuestion(Map<String, dynamic> body) {
    if (body['revealed'] is bool) _qRevealed = body['revealed'] as bool;
    if (body['show_names'] is bool) _qShowNames = body['show_names'] as bool;
    final extend = (body['extend_sec'] as num?)?.toInt();
    if (extend != null && _qEndsAt != null) _qEndsAt = _qEndsAt! + extend * 1000;
    final data = {
      'activity_id': questionId,
      'run_no': 1,
      'phase': _qPhase,
      'opened_at': _qOpenedAt,
      'ends_at': _qEndsAt,
      'allow_revise': false,
      'revealed': _qRevealed,
      'show_names': _qShowNames,
      'items': _itemsFor(withKey: _qRevealed),
    };
    _push('activity.updated', data);
    _pushStats();
    return data;
  }

  Map<String, dynamic> _closeQuestion() {
    _answering?.cancel();
    final t = _now();
    _qPhase = 'closed';
    _push('activity.closed', {'activity_id': questionId, 'run_no': 1, 'closed_at': t, 'reason': 'manual'});
    Timer(const Duration(milliseconds: 900), () {
      _pushStats();
      _push('activity.settled', {
        'activity_id': questionId,
        'run_no': 1,
        'response_count': _answers.length,
        'revealed': _qRevealed,
        'items': _itemsFor(withKey: true),
        'stats': _qStats(students: true),
      });
    });
    return {'status': 'closing', 'closed_at': t};
  }

  Map<String, dynamic> _questionJson() => {
    ..._question(),
    if (student) 'items': _itemsFor(withKey: _qRevealed),
    'status': _qPhase,
    'revealed': _qRevealed,
    'show_names': _qShowNames,
    'opened_at': _qOpenedAt,
    'ends_at': _qEndsAt,
    'closed_at': _qPhase == 'closed' ? _now() : null,
    'response_count': _qPhase == 'closed' ? _answers.length : null,
    'submission_count': _qPhase == 'closed' ? _answers.length : null,
  };

  // ── grading ───────────────────────────────────────────────

  /// Hand grades given in the demo, by response id.
  final _grades = <String, ({double? score, int rev, int at})>{};

  Object? _withGrades(Object? body) {
    if (body is! Map<String, dynamic> || body['results'] is! List) return body;
    for (final r in _list(body['results'])) {
      final g = _grades[r['response_id']];
      if (g == null) continue;
      final i = (body['results'] as List).indexWhere((x) => (x as Map)['response_id'] == r['response_id']);
      (body['results'] as List)[i] = {...r, 'score': g.score, 'graded_at': g.at, 'graded_by': 'demo', 'grade_rev': g.rev};
    }
    return body;
  }

  Map<String, dynamic> _grade(String responseId, Object? score, int rev) {
    final g = (score: (score as num?)?.toDouble(), rev: rev + 1, at: _now());
    _grades[responseId] = g;
    return {'response_id': responseId, 'score': g.score, 'graded_by': 'demo', 'graded_at': g.at, 'grade_rev': g.rev};
  }

  // ── routing ───────────────────────────────────────────────

  Future<(int, Object?)> handle(String method, String path, String query, Object? data) async {
    final body = data is Map ? Map<String, dynamic>.from(data) : (data is String && data.isNotEmpty ? _decode(data) : <String, dynamic>{});
    final q = Uri.splitQueryString(query);
    final sheet = _sheet;
    final m = RegExp(r'^/attendance/([^/]+)(/.*)?$').firstMatch(path);
    final atId = m?.group(1);
    final atRest = m?.group(2) ?? '';
    final mine = atId != null && sheet != null && atId == sheet['id'];

    switch ((method, path)) {
      // Attendance.
      case ('POST', '/courses/$courseId/attendance'):
        return (201, _startAttendance(body));
      case ('GET', '/courses/$courseId/attendance'):
        final list = _recorded(path)! as Map<String, dynamic>;
        if (sheet != null) list['results'] = [Map<String, dynamic>.from(sheet), ...(list['results'] as List)];
        return (200, list);
      case ('GET', _) when mine && atRest.isEmpty:
        return (200, {...sheet, 'record_count': sheet['status'] == 'open' ? 0 : _records.length});
      case ('GET', _) when mine && atRest == '/records':
        final rows = [..._records.values]..sort((a, b) => (a['seat_no'] as int).compareTo(b['seat_no'] as int));
        return (200, {'results': rows, 'next_cursor': null});
      case ('GET', _) when mine && atRest == '/code':
        return (200, _codes());
      case ('POST', _) when mine && atRest == '/check-in':
        return (200, _checkIn());
      case ('POST', _) when mine && atRest == '/close':
        return (200, _closeAttendance());
      case ('PATCH', _) when mine && atRest.startsWith('/records/'):
        final r = _records[atRest.substring('/records/'.length)];
        if (r == null) return (404, _error('common.errNotFound'));
        if (body['status'] is String) r['status'] = body['status'];
        r
          ..['leave_type'] = body['leave_type'] ?? (r['status'] == 'leave' ? r['leave_type'] : null)
          ..['source'] = 'staff'
          ..['rev'] = (r['rev'] as int) + 1;
        _push('attendance.updated', {
          'attendance_id': sheet['id'],
          'counts': _counts(),
          'changed': {'user_id': r['user_id'], 'status': r['status'], 'gps_flag': 'none'},
        });
        return (200, r);
      case ('GET', '/courses/$courseId/live'):
        final live = _recorded(path)! as Map<String, dynamic>;
        return (200, {...live, ..._liveNow()});

      // The question.
      case ('POST', '/activities/$questionId/open'):
        return (200, _openQuestion(body));
      case ('PATCH', '/activities/$questionId/live'):
        return (200, _patchQuestion(body));
      case ('POST', '/activities/$questionId/close'):
        return (200, _closeQuestion());
      case ('GET', '/activities/$questionId'):
        return (200, _questionJson());
      case ('POST', '/activities/$questionId/responses') when student:
        return (200, _answer(body));
      case ('GET', '/activities/$questionId/my-response'):
        return (
          200,
          {
            'source': 'live',
            'phase': _qPhase,
            'run_no': 1,
            'answer_mode': 'individual',
            'results': [
              for (final a in _answers)
                if (a['user_id'] == _meId) {...a, 'is_correct': _qRevealed ? a['is_correct'] : null, 'submitted_by_me': true},
            ],
          },
        );
      case ('GET', '/activities/$questionId/stats'):
        return (200, {'source': 'live', 'phase': _qPhase, 'stats': _qStats()});
      case ('GET', '/activities/$questionId/responses'):
        return (
          200,
          {'source': 'live', 'phase': _qPhase, 'anonymous': false, 'answer_mode': 'individual', 'results': _answers, 'next_cursor': null},
        );
      case ('GET', '/activities/$questionId/reasons' || '/activities/$questionId/learning'):
        final r = _recorded(path)! as Map<String, dynamic>;
        return (200, {...r, 'status': _qPhase, if (r.containsKey('answered')) 'answered': _answers.length});
      case ('GET', '/courses/$courseId/activities'):
        // The played question is ready until it is opened.
        final (status, page) = world.answer(method, path, {...q}..remove('status'), body)!;
        final wanted = q['status']?.split(',');
        return (
          status,
          {
            ...page! as Map<String, dynamic>,
            'results': [
              for (final a in _list((page as Map)['results']))
                if (a['id'] == questionId ? {...a, 'status': _qPhase, 'response_count': _qPhase == 'closed' ? _answers.length : null} : a
                    case final row when (wanted?.contains(row['status']) ?? true) && (!student || row['status'] != 'ready'))
                  row,
            ],
          },
        );

      // Grading.
      case ('PATCH', _) when path.startsWith('/responses/') && path.endsWith('/grade'):
        final id = path.substring('/responses/'.length, path.length - '/grade'.length);
        return (200, _grade(id, body['score'], (body['rev'] as num?)?.toInt() ?? 0));
      case ('POST', '/activities/$examId/grades:bulk'):
        final results = [
          for (final g in _list(body['grades'])) _grade(g['response_id'] as String, g['score'], (g['rev'] as num?)?.toInt() ?? 0),
        ];
        return (200, {'updated': results.length, 'results': results, 'conflicts': <Object>[]});
      case ('GET', '/activities/$examId/responses'):
        return (200, _withGrades(_examResponses(q)));
    }

    final answered = world.answer(method, path, q, body);
    if (answered != null) return answered;
    if (world.refuses(method, path)) return (403, _error('client.errDemoReadOnly'));
    unhandled.add('$method $path');
    return method == 'GET' ? (404, _error('client.errDemoNoData')) : (403, _error('client.errDemoReadOnly'));
  }

  Map<String, dynamic> _examResponses(Map<String, String> q) {
    final by = q['item'] == null ? (q['user'] == null ? '' : '?user=${q['user']}') : '?item=${q['item']}';
    final page = _recorded('/activities/$examId/responses$by') as Map<String, dynamic>?;
    return page ??
        {'source': 'd1', 'phase': 'closed', 'anonymous': false, 'answer_mode': 'individual', 'results': <Object>[], 'next_cursor': null};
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
    final (status, body) = at < 0 && path.startsWith('/templates/')
        ? await _static(path)
        : await backend.handle(options.method, path, options.uri.query, data);
    if (body is Uint8List || body is List<int>) return ResponseBody.fromBytes(body! as List<int>, status);
    return ResponseBody.fromString(
      body is String ? body : jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [body is String ? Headers.textPlainContentType : Headers.jsonContentType],
      },
    );
  }

  /// The site's question templates, which the demo carries as its own static files (tool/build_demo.sh).
  Future<(int, Object?)> _static(String path) async {
    final bytes = await staticFile?.call(path.substring(1));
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
    if (m['type'] == 'hello') scheduleMicrotask(() => _backend._hello(this));
  }

  @override
  Future<void> close([int? code]) async {
    _backend._connections.remove(this);
    await _frames.close();
  }
}
