part of '../demo_world.dart';

/// What happens in class: attendance, questions being asked, the question wall, feedback, polls, draws and projector.
class LiveDesk {
  LiveDesk._(this.w) {
    _init();
  }

  final DemoWorld w;

  /// Count of connected projector sockets per course; set by [DemoBackend].
  int Function(String cid) projectorScreens = (_) => 0;

  final _sheets = <String, _Sheet>{};
  final _deletedSheets = <String>{};
  final _schedules = <String, List<DemoJson>>{};
  final _runs = <String, Map<int, _ActivityRun>>{};
  final _scheduleTimers = <String, Timer>{};
  final _feedback = <String, _FeedbackState>{};
  final _pulse = <String, _PulseState>{};
  final _qa = <String, _QaState>{};
  final _projector = <String, ({String? activityId, int item})>{};
  bool _playedTeacher = false;

  void _init() {
    // The played question in the main course starts ready until opened (or auto-played for students).
    final q = w._activities[DemoBackend.questionId];
    if (q != null) {
      q
        ..['status'] = 'ready'
        ..['opened_at'] = null
        ..['ends_at'] = null
        ..['closed_at'] = null
        ..['close_reason'] = null
        ..['revealed'] = false
        ..['show_names'] = false
        ..['response_count'] = null
        ..['submission_count'] = null;
    }

    // Seed recorded closed attendance sheets of the main course so overrides and summaries reflect them.
    for (final row in DemoWorld._rows(w.recorded('/courses/${DemoWorld.cid}/attendance'))) {
      final id = row['id'] as String;
      final recs = <String, DemoJson>{};
      for (final r in DemoWorld._rows(w._records(id))) {
        recs[r['user_id'] as String] = r;
      }
      _sheets[id] = _Sheet(row, recs);
    }

    // Seed attendance schedules per course.
    _schedules[DemoWorld.cid] = [
      for (final s in w._schedules) {...s, 'course_id': DemoWorld.cid},
    ];

    // Seed the main course's feedback, pulse and Q&A from the recording; other courses start empty.
    final live = w.recorded('/courses/${DemoWorld.cid}/live');
    if (live is Map) {
      final fb = _asMap(live['feedback']);
      if (fb != null) {
        _feedback[DemoWorld.cid] = _FeedbackState(
          open: fb['open'] == true,
          openedAt: _asInt(fb['opened_at']),
          round: _asInt(fb['round']) ?? 0,
          trend: _asMaps(fb['trend']),
        );
        // The votes of the recording ran out before it was taken: the class has just voted again, the same way.
        final counts = _asMap(_asMaps(fb['trend']).firstOrNull?['counts']) ?? const {};
        final voters = w.roster.where((s) => s['user_id'] != w.me['id']).iterator;
        for (final e in counts.entries) {
          for (var n = 0; n < (e.value as int) && voters.moveNext(); n++) {
            _feedback[DemoWorld.cid]!.votes[voters.current['user_id'] as String] = (choice: e.key, at: w.now());
          }
        }
        // The minutes that led up to it, or the chart by minute stays empty under these shares: more and more have answered,
        // and fewer are lost.
        final minute = w.now() ~/ DemoWorld._min * DemoWorld._min;
        final was = _feedback[DemoWorld.cid]!;
        was.openedAt = minute - 12 * DemoWorld._min;
        was.trend.clear();
        for (var ago = 12; ago > 0; ago--) {
          final ok = (counts['ok'] as int? ?? 0) * (14 - ago) ~/ 14;
          was.trend.add({
            'at': minute - ago * DemoWorld._min,
            'counts': {...counts, 'ok': ok, 'lost': (counts['lost'] as int? ?? 0) + ago ~/ 3},
          });
        }
        was.trend.add({
          'at': minute,
          'counts': {...counts},
        });
      }
      final p = _asMap(live['pulse']);
      if (p != null) {
        _pulse[DemoWorld.cid] = _PulseState(round: _asInt(p['round']) ?? 0, results: _asMaps(p['results']));
      }
      final qa = _asMap(live['qa']);
      if (qa != null) {
        final qs = <_QaQuestion>[
          for (final item in _asMaps(qa['questions']))
            _QaQuestion(
              id: item['id'] as String? ?? w._id('qa'),
              userId: 'demo-other-student',
              text: item['text'] as String? ?? '',
              createdAt: _asInt(item['created_at']) ?? w.now(),
              votes: _asInt(item['votes']) ?? 0,
              answered: item['answered'] == true,
              pinned: item['pinned'] == true,
              hidden: item['hidden'] == true,
            ),
        ];
        _qa[DemoWorld.cid] = _QaState(open: qa['open'] == true, openedAt: _asInt(qa['opened_at']), questions: qs);
      }
    }
  }

  // ── public entry points for DemoBackend ───────────────────

  /// Snapshot for a socket's `hello` on [cid]; triggers the student auto-play on the main course once.
  DemoJson hello(String cid) {
    if (w.student && cid == DemoWorld.cid && !_playedTeacher) {
      _playedTeacher = true;
      _playTeacher();
    }
    return snapshot(cid);
  }

  /// Current live state of [cid] (WS snapshot and `GET /courses/:cid/live`).
  DemoJson snapshot(String cid) => {
    'server_now': w.now(),
    'attendance': [
      for (final s in _sheets.values)
        if (s.data['course_id'] == cid && s.data['status'] == 'open') _sheetSummary(s),
    ],
    'activities': [
      for (final a in w._activities.values)
        if (a['course_id'] == cid && a['status'] == 'open') _activitySummary(a),
    ],
    'feedback': _feedbackView(cid),
    'pulse': _pulseView(cid),
    'qa': _qaView(cid),
  };

  /// Current projector cursor of [cid] with connected screen count.
  DemoJson projectorState(String cid) {
    final cur = _projector[cid];
    return {'activity_id': cur?.activityId, 'item': cur?.item ?? 0, 'screens': projectorScreens(cid)};
  }

  /// The student's side of the main course: attendance is open on arrival, and a question follows.
  void _playTeacher() {
    _createAttendance(DemoWorld.cid, {'mode': 'quick', 'code_required': false});
    Timer(const Duration(seconds: 4), () {
      final a = w._activities[DemoBackend.questionId];
      if (a != null && a['status'] == 'ready') _openActivity(a, {'duration_sec': 300});
    });
  }

  // ── routes ────────────────────────────────────────────────

  late final Map<String, DemoHandler> routes = {
    // Live snapshot & projector.
    'GET /courses/:cid/live': (r) => w.courses.containsKey(r.p[0]) ? (200, snapshot(r.p[0])) : DemoWorld._missing,
    'GET /courses/:cid/projector': (r) => w.courses.containsKey(r.p[0]) ? (200, projectorState(r.p[0])) : DemoWorld._missing,
    'PUT /courses/:cid/projector': _putProjector,

    // Attendance.
    'POST /courses/:cid/attendance': (r) => _postAttendance(r.p[0], r.body),
    'GET /courses/:cid/attendance': (r) => _listAttendance(r.p[0], r.q),
    'GET /attendance/:id': (r) => _getAttendance(r.p[0]),
    'PATCH /attendance/:id': (r) => _patchAttendance(r.p[0], r.body),
    'DELETE /attendance/:id': (r) => _deleteAttendance(r.p[0]),
    'POST /attendance/:id/open': (r) => _openScheduledAttendance(r.p[0], r.body),
    'POST /attendance/:id/close': (r) => _closeAttendanceRoute(r.p[0]),
    'POST /attendance/:id/check-in': (r) => _checkIn(r.p[0], r.body),
    'GET /attendance/:id/code': (r) => _attendanceCode(r.p[0]),
    'GET /attendance/:id/records': (r) => _attendanceRecords(r.p[0]),
    'PATCH /attendance/:id/records/:uid': (r) => _patchAttendanceRecord(r.p[0], r.p[1], r.body),
    'POST /attendance/:id/records:bulk': (r) => _bulkOnTime(r.p[0]),
    'POST /attendance/:id/records:bulk-undo': (r) => _undoBulk(r.p[0], r.body),
    'GET /attendance/:id/locations': (r) => _attendanceLocations(r.p[0]),
    'GET /courses/:cid/attendance/summary': (r) => _attendanceSummary(r.p[0]),
    'GET /courses/:cid/attendance/matrix': (r) => _attendanceMatrix(r.p[0]),
    'GET /courses/:cid/attendance/export': (r) => _attendanceExport(r.p[0]),
    'GET /courses/:cid/attendance-schedules': (r) => _listSchedules(r.p[0]),
    'POST /courses/:cid/attendance-schedules': (r) => _createSchedule(r.p[0], r.body),
    'PATCH /attendance-schedules/:id': (r) => _patchSchedule(r.p[0], r.body),
    'DELETE /attendance-schedules/:id': (r) => _deleteSchedule(r.p[0]),
    'GET /courses/:cid/me/attendance': (r) => _myAttendance(r.p[0]),

    // Activities & questions.
    'GET /courses/:cid/activities': (r) => _listActivities(r.p[0], r.q),
    'POST /courses/:cid/activities': (r) => _createActivity(r.p[0], r.body),
    'POST /courses/:cid/quick': (r) => _createQuick(r.p[0], r.body),
    'POST /courses/:cid/numeric-preview': (r) => _numericPreview(r.p[0], r.body),
    'GET /activities/:id': (r) => _getActivity(r.p[0]),
    'PUT /activities/:id': (r) => _updateActivity(r.p[0], r.body),
    'DELETE /activities/:id': (r) => _deleteActivity(r.p[0]),
    'POST /activities/:id/open': (r) => _openActivityRoute(r.p[0], r.body),
    'PATCH /activities/:id/live': (r) => _patchActivityLive(r.p[0], r.body),
    'POST /activities/:id/close': (r) => _closeActivityRoute(r.p[0]),
    'POST /activities/:id/reset': (r) => _resetActivity(r.p[0]),
    'POST /activities/:id/duplicate': (r) => _duplicateActivity(r.p[0]),
    'PUT /activities/:id/schedule': (r) => _scheduleActivity(r.p[0], r.body),
    'DELETE /activities/:id/schedule': (r) => _unscheduleActivity(r.p[0]),
    'POST /activities/:id/keep-images': (r) => _keepImages(r.p[0]),
    'PUT /activities/:id/misconceptions': (r) => _setMisconceptions(r.p[0], r.body),
    'PUT /activities/:id/items/:item/correct-text': (r) => _setCorrectText(r.p[0], r.p[1], r.body),
    'POST /activities/:id/responses': (r) => _submitResponse(r.p[0], r.body),
    'POST /activities/:id/submission': (r) => _submitSet(r.p[0], r.body),
    'PUT /activities/:id/draft': (r) => _putDraft(r.p[0], r.body),
    'GET /activities/:id/draft': (r) => _getDraft(r.p[0]),
    'POST /activities/:id/monitor-events': (r) => _postMonitorEvents(r.p[0], r.body),
    'GET /activities/:id/monitor': (r) => _getMonitor(r.p[0]),
    'GET /activities/:id/exam-entry': (r) => _getExamEntry(r.p[0]),
    'GET /activities/:id/exam-stats': (r) => _getExamStats(r.p[0]),
    'GET /activities/:id/my-response': (r) => _getMyResponse(r.p[0]),
    'GET /activities/:id/stats': (r) => _getStats(r.p[0]),
    'GET /activities/:id/responses': (r) => _getResponses(r.p[0], r.q),
    'GET /activities/:id/review': (r) => _getReview(r.p[0], r.q),

    'PATCH /responses/:id/grade': (r) => _gradeResponse(r.p[0], r.body),
    'POST /activities/:id/grades:bulk': (r) => _gradeMany(r.p[0], r.body),

    // Class tools: draws, live feedback, 30s pulse, anonymous Q&A wall.
    'POST /courses/:cid/draws': (r) => _postDraw(r.p[0], r.body),
    'PUT /courses/:cid/live-feedback': (r) => _setFeedback(r.p[0], r.body),
    'POST /courses/:cid/live-feedback/reset': (r) => _resetFeedback(r.p[0]),
    'PUT /courses/:cid/live-feedback/mine': (r) => _voteFeedback(r.p[0], r.body),
    'POST /courses/:cid/live-feedback/pulse': (r) => _startPulse(r.p[0]),
    'POST /courses/:cid/live-feedback/pulse/end': (r) => _endPulse(r.p[0]),
    'PUT /courses/:cid/live-feedback/pulse/mine': (r) => _answerPulse(r.p[0], r.body),
    'PUT /courses/:cid/live-qa': (r) => _setQa(r.p[0], r.body),
    'POST /courses/:cid/live-qa/clear': (r) => _clearQa(r.p[0]),
    'POST /courses/:cid/live-qa/questions': (r) => _askQa(r.p[0], r.body),
    'PATCH /courses/:cid/live-qa/questions/:id': (r) => _moderateQa(r.p[0], r.p[1], r.body),
    'DELETE /courses/:cid/live-qa/questions/:id': (r) => _withdrawQa(r.p[0], r.p[1]),
    'PUT /courses/:cid/live-qa/questions/:id/vote': (r) => _voteQa(r.p[0], r.p[1], r.body),
  };

  // ── shared helpers ────────────────────────────────────────

  String get _meId => '${w.me['id'] ?? w._person(0)['user_id']}';

  bool _isArchived(String cid) => w.courses[cid]?['archived_at'] != null;

  DemoAnswer? _checkActiveCourse(String cid) {
    if (!w.courses.containsKey(cid)) return DemoWorld._missing;
    if (_isArchived(cid)) return DemoWorld._refusal(409, 'courses.errArchived');
    return null;
  }

  static String _stamp(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms + DemoWorld._taipei, isUtc: true);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }

  static String _hm(int ms) => _stamp(ms).substring(11, 16);

  static int? _asInt(Object? v) => v is num ? v.toInt() : null;
  static double? _asDouble(Object? v) => v is num ? v.toDouble() : null;
  static String? _asStr(Object? v) => v is String ? v : null;

  static DemoJson? _asMap(Object? v) => v is Map ? DemoJson.from(v) : null;

  static List<DemoJson> _asMaps(Object? v) => [
    for (final x in (v is List ? v : const <Object>[]))
      if (x is Map) DemoJson.from(x),
  ];

  static List<String> _asStrings(Object? v) => [
    for (final x in (v is List ? v : const <Object>[]))
      if (x is String) x,
  ];

  /// Deep copy of JSON-like maps/lists so request bodies can never alias stored state.
  static Object? _copyJson(Object? v) => switch (v) {
    final Map<Object?, Object?> m => <String, dynamic>{for (final e in m.entries) '${e.key}': _copyJson(e.value)},
    final List<Object?> l => <dynamic>[for (final x in l) _copyJson(x)],
    _ => v,
  };

  static int _seatCmp(DemoJson a, DemoJson b) {
    final sa = _asInt(a['seat_no']) ?? 1000000000;
    final sb = _asInt(b['seat_no']) ?? 1000000000;
    if (sa != sb) return sa.compareTo(sb);
    return '${a['user_id']}'.compareTo('${b['user_id']}');
  }

  /// Groups of [cid], consulting `GET /courses/:cid/groups` so courses created/edited by `_CourseDesk` work too.
  List<DemoJson> _groupsOf(String cid) {
    final ans = w.answer('GET', '/courses/$cid/groups', const {}, const {});
    if (ans != null && ans.$1 == 200 && ans.$2 is Map) {
      return _asMaps((ans.$2! as Map)['groups']);
    }
    return w._isMain(cid) ? w._groups : const [];
  }

  void _prependActivity(String id, DemoJson activity) {
    final old = <String, DemoJson>{...w._activities};
    w._activities
      ..clear()
      ..[id] = activity
      ..addAll(old);
  }

  // ── projector ─────────────────────────────────────────────

  DemoAnswer _putProjector(DemoRequest r) {
    final cid = r.p[0];
    if (!w.courses.containsKey(cid)) return DemoWorld._missing;
    final aid = _asStr(r.body['activity_id']);
    final a = aid == null ? null : w._activities[aid];
    if (a == null || a['course_id'] != cid) return DemoWorld._missing;
    final item = (_asInt(r.body['item']) ?? 0).clamp(0, 999);
    _projector[cid] = (activityId: aid, item: item);
    final state = projectorState(cid);
    w.push(cid, 'projector.cursor', state);
    return (200, state);
  }

  // ── attendance ────────────────────────────────────────────

  /// `review_reasons` of a record as the server works them out: the location flag, then the signs that have no flag; none once confirmed.
  List<String> _reviewReasons(DemoJson r) {
    final flag = r['gps_flag'];
    if (flag == 'confirmed') return const [];
    return [
      if (flag == 'out_of_range' || flag == 'low_accuracy') flag as String,
      for (final x in r['review_reasons'] as List? ?? const [])
        if (x == 'mock_location' || x == 'shared_device') x as String,
    ];
  }

  DemoJson _withReview(DemoJson r) {
    final reasons = _reviewReasons(r);
    return {...r, 'needs_review': reasons.isNotEmpty, 'review_reasons': reasons};
  }

  /// `changed` of `attendance.updated`.
  DemoJson _changedRecord(DemoJson r) => {
    'user_id': r['user_id'],
    'status': r['status'],
    'gps_flag': r['gps_flag'] ?? 'none',
    'rev': r['rev'],
    'checked_in_at': r['checked_in_at'],
    'leave_type': r['leave_type'],
  };

  Map<String, int> _sheetCounts(_Sheet s) {
    final c = {'on_time': 0, 'late': 0, 'leave': 0, 'absent': 0, 'out_of_range': 0, 'needs_review': 0, 'roster': s.records.length};
    for (final r in s.records.values) {
      final st = r['status'] as String? ?? 'absent';
      c[st] = (c[st] ?? 0) + 1;
      if (r['gps_flag'] == 'out_of_range') c['out_of_range'] = (c['out_of_range'] ?? 0) + 1;
      if (_reviewReasons(r).isNotEmpty) c['needs_review'] = (c['needs_review'] ?? 0) + 1;
    }
    return c;
  }

  Map<String, int> _statusCounts(_Sheet s) {
    final all = _sheetCounts(s);
    return {for (final k in _statuses) k: all[k]!};
  }

  DemoJson _sheetSummary(_Sheet s) {
    final mine = s.records[_meId];
    return {
      'attendance_id': s.data['id'],
      'phase': s.data['status'],
      'title': s.data['title'],
      'mode': s.data['mode'],
      'opened_at': s.data['opened_at'],
      'on_time_until': s.data['on_time_until'],
      'closes_at': s.data['closes_at'],
      'code_required': s.data['code_required'],
      if (!w.student)
        'counts': _sheetCounts(s)
      else if (mine != null && mine['status'] != 'absent')
        'mine': {'status': mine['status'], 'checked_in_at': mine['checked_in_at'], 'gps_flag': mine['gps_flag'] ?? 'none'},
    };
  }

  DemoJson _sheetJson(_Sheet s) => {
    ...s.data,
    // Records somebody wrote; an absence nobody touched is not one.
    'record_count': s.data['status'] == 'open' ? 0 : s.records.values.where((r) => r['source'] != 'system').length,
  };

  DemoAnswer _postAttendance(String cid, DemoJson body) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final mode = _asStr(body['mode']) ?? 'quick';
    final manual = mode == 'manual';
    final openNow = !manual && body['open'] != false;
    final onTime = _asInt(body['on_time_min']) ?? 3;
    final late = _asInt(body['late_min']) ?? 5;
    if (onTime < 0 || late < 0 || onTime + late < 1 || onTime + late > 180) {
      return DemoWorld._refusal(400, 'common.errValidation', {'late_min': 'attendance.validation.windowRange'});
    }
    final radius = _asInt(body['radius_m']);
    if (radius != null && (radius < 50 || radius > 500)) return DemoWorld._refusal(422, 'attendance.errRadiusRange');
    if (mode == 'gps' && openNow && body['center'] is! Map) {
      return DemoWorld._refusal(400, 'common.errValidation', {'center': 'attendance.validation.centerRequired'});
    }
    if (openNow && _sheets.values.any((s) => s.data['course_id'] == cid && s.data['status'] == 'open')) {
      return DemoWorld._refusal(409, 'attendance.errAnotherOpen');
    }
    return (201, _createAttendance(cid, body));
  }

  DemoJson _createAttendance(String cid, DemoJson body) {
    final t = w.now();
    final mode = _asStr(body['mode']) ?? 'quick';
    final manual = mode == 'manual';
    final openNow = !manual && body['open'] != false;
    final onTime = _asInt(body['on_time_min']) ?? 3;
    final late = _asInt(body['late_min']) ?? 5;
    final titleRaw = _asStr(body['title'])?.trim();
    final id = w._id('attendance');
    final center = body['center'] is Map ? _copyJson(body['center']) as DemoJson : null;
    final students = w.studentsOf(cid);
    final data = <String, dynamic>{
      'id': id,
      'course_id': cid,
      'title': titleRaw != null && titleRaw.isNotEmpty ? titleRaw : _stamp(t),
      'mode': mode,
      'status': manual ? 'closed' : (openNow ? 'open' : 'scheduled'),
      'on_time_min': onTime,
      'late_min': late,
      'record_late': body['record_late'] != false,
      'code_required': !manual && (body['code_required'] ?? true) == true,
      'radius_m': _asInt(body['radius_m']) ?? 100,
      'center': center,
      'scheduled_open_at': null,
      'schedule_id': null,
      'opened_at': (manual || openNow) ? t : null,
      // Nobody late: on time to the end, as the server says it.
      'on_time_until': openNow ? t + (body['record_late'] == false ? onTime + late : onTime) * DemoWorld._min : null,
      'closes_at': openNow ? t + (onTime + late) * DemoWorld._min : null,
      'closed_at': manual ? t : null,
      'close_reason': null,
      'record_count': manual ? students.length : 0,
      'show_on_home': body['show_on_home'] != false,
      'rev': 0,
      'created_at': t,
    };
    final records = _blankRecords(students);
    final sheet = _Sheet(data, records);
    _sheets[id] = sheet;
    if (openNow) _beginOpenSheet(sheet);
    return _sheetJson(sheet);
  }

  Map<String, DemoJson> _blankRecords(List<DemoJson> students) => {
    for (final s in students)
      s['user_id'] as String: {
        ...w._who(s),
        'status': 'absent',
        'leave_type': null,
        'checked_in_at': null,
        'source': 'system',
        'gps': null,
        'gps_flag': 'none',
        'rev': 0,
      },
  };

  void _beginOpenSheet(_Sheet sheet) {
    final cid = sheet.data['course_id'] as String;
    final id = sheet.data['id'] as String;
    final t = sheet.data['opened_at'] as int;
    final closesAt = sheet.data['closes_at'] as int;
    w.push(cid, 'attendance.opened', {
      'attendance_id': id,
      'title': sheet.data['title'],
      'mode': sheet.data['mode'],
      'opened_at': t,
      'on_time_until': sheet.data['on_time_until'],
      'closes_at': closesAt,
      'code_required': sheet.data['code_required'],
    });
    // Auto-close at closes_at so timers stop by themselves and sheets expire on schedule.
    final leftMs = closesAt - w.now();
    sheet.autoClose?.cancel();
    sheet.autoClose = Timer(Duration(milliseconds: max(1, leftMs)), () {
      if (sheet.data['status'] == 'open') _closeSheet(sheet, 'timer');
    });
    // Simulate students arriving one by one; empty courses simply do nothing.
    final order = [...sheet.records.keys]..shuffle(w.random);
    if (w.student) order.remove(_meId);
    if (order.isEmpty) return;
    final drop = order.length > 4 ? 4 : (order.length > 1 ? 1 : 0);
    final coming = order.take(order.length - drop).toList();
    final center = _asMap(sheet.data['center']);
    final radius = _asInt(sheet.data['radius_m']) ?? 100;
    var i = 0;
    sheet.checkIns?.cancel();
    sheet.checkIns = Timer.periodic(const Duration(milliseconds: 1300), (timer) {
      if (sheet.data['status'] != 'open' || i >= coming.length) return timer.cancel();
      for (var n = 0; n < 1 + w.random.nextInt(2) && i < coming.length; n++) {
        final r = sheet.records[coming[i++]]!;
        if (r['status'] != 'absent') continue;
        final nowMs = w.now();
        final onTime = nowMs <= (sheet.data['on_time_until'] as int);
        if (!onTime && sheet.data['record_late'] == false) continue;
        var gpsFlag = 'none';
        DemoJson? gps;
        if (sheet.data['mode'] == 'gps' && center != null) {
          final clat = _asDouble(center['lat']) ?? 25.033;
          final clng = _asDouble(center['lng']) ?? 121.565;
          final far = i == coming.length && coming.length > 3;
          final dist = far ? radius + 65.0 : w.random.nextDouble() * radius * 0.7;
          final angle = w.random.nextDouble() * 2 * pi;
          final lat = clat + (dist * cos(angle)) / 111320.0;
          final lng = clng + (dist * sin(angle)) / (111320.0 * max(0.2, cos(clat * pi / 180.0)));
          gps = {'lat': lat, 'lng': lng, 'accuracy_m': 12.0, 'distance_m': dist.round()};
          if (far) gpsFlag = 'out_of_range';
        }
        r
          ..['status'] = onTime ? 'on_time' : 'late'
          ..['checked_in_at'] = nowMs
          ..['source'] = 'student'
          ..['gps'] = gps
          ..['gps_flag'] = gpsFlag
          ..['rev'] = (_asInt(r['rev']) ?? 0) + 1;
        if (w.student) continue;
        w.push(cid, 'attendance.updated', {'attendance_id': id, 'counts': _sheetCounts(sheet), 'changed': _changedRecord(r)});
      }
    });
  }

  DemoAnswer _openScheduledAttendance(String id, DemoJson body) {
    final s = _sheets[id];
    if (s == null) return DemoWorld._missing;
    final cid = s.data['course_id'] as String;
    if (_checkActiveCourse(cid) case final err?) return err;
    if (s.data['status'] == 'open') return (200, _sheetJson(s));
    if (s.data['status'] == 'closed') return DemoWorld._refusal(409, 'attendance.errClosed');
    if (s.data['status'] != 'scheduled' || s.data['mode'] == 'manual') return DemoWorld._refusal(409, 'attendance.errNotOpenable');
    if (_sheets.values.any((o) => o.data['course_id'] == cid && o.data['status'] == 'open')) {
      return DemoWorld._refusal(409, 'attendance.errAnotherOpen');
    }
    final center = body['center'] is Map ? _copyJson(body['center']) as DemoJson : _asMap(s.data['center']);
    if (s.data['mode'] == 'gps' && center == null) {
      return DemoWorld._refusal(400, 'common.errValidation', {'center': 'attendance.validation.centerRequired'});
    }
    final t = w.now();
    final onTime = _asInt(s.data['on_time_min']) ?? 3;
    final late = _asInt(s.data['late_min']) ?? 5;
    s.records
      ..clear()
      ..addAll(_blankRecords(w.studentsOf(cid)));
    s.data
      ..['status'] = 'open'
      ..['opened_at'] = t
      ..['on_time_until'] = t + (s.data['record_late'] == false ? onTime + late : onTime) * DemoWorld._min
      ..['closes_at'] = t + (onTime + late) * DemoWorld._min
      ..['radius_m'] = _asInt(body['radius_m']) ?? s.data['radius_m']
      ..['center'] = center;
    _beginOpenSheet(s);
    return (200, _sheetJson(s));
  }

  DemoAnswer _listAttendance(String cid, Map<String, String> q) {
    if (!w.courses.containsKey(cid)) return DemoWorld._missing;
    final view = q['view'];
    final cutoff = w.now() + DemoWorld._day;
    final rows = [
      for (final s in _sheets.values)
        if (s.data['course_id'] == cid)
          if (view == 'upcoming'
              ? s.data['status'] == 'scheduled'
              : (view == 'recent' ? (s.data['status'] != 'scheduled' || (_asInt(s.data['scheduled_open_at']) ?? 0) < cutoff) : true))
            s,
    ];
    int keyOf(_Sheet s) => view == null
        ? (_asInt(s.data['created_at']) ?? 0)
        : (_asInt(s.data['opened_at']) ?? _asInt(s.data['scheduled_open_at']) ?? _asInt(s.data['created_at']) ?? 0);
    rows.sort((a, b) => view == 'upcoming' ? keyOf(a).compareTo(keyOf(b)) : keyOf(b).compareTo(keyOf(a)));
    return (
      200,
      {
        'results': [
          for (final s in rows) {..._sheetJson(s), 'counts': view != 'upcoming' && s.data['status'] == 'closed' ? _statusCounts(s) : null},
        ],
        'next_cursor': null,
      },
    );
  }

  /// The course of attendance sheet [id].
  String? courseOfSheet(String id) => _sheets[id]?.data['course_id'] as String?;

  DemoAnswer _getAttendance(String id) {
    if (_deletedSheets.contains(id)) return DemoWorld._missing;
    final s = _sheets[id];
    if (s != null) return (200, _sheetJson(s));
    final rec = w.recorded('/attendance/$id');
    return rec == null ? DemoWorld._missing : (200, rec);
  }

  DemoAnswer _patchAttendance(String id, DemoJson body) {
    final s = _sheets[id];
    if (s == null) return DemoWorld._missing;
    const settingKeys = {'title', 'on_time_min', 'late_min', 'record_late', 'code_required', 'radius_m'};
    final editsSettings = body.keys.any(settingKeys.contains);
    if (editsSettings && s.data['status'] != 'scheduled') return DemoWorld._refusal(409, 'attendance.errNotEditable');
    final rev = _asInt(body['rev']);
    if (rev != null && rev != s.data['rev']) return DemoWorld._conflict;
    final onTime = _asInt(body['on_time_min']) ?? _asInt(s.data['on_time_min']) ?? 3;
    final late = _asInt(body['late_min']) ?? _asInt(s.data['late_min']) ?? 5;
    if (editsSettings && (onTime + late < 1 || onTime + late > 180)) {
      return DemoWorld._refusal(400, 'common.errValidation', {'late_min': 'attendance.validation.windowRange'});
    }
    if (body['title'] is String && (body['title'] as String).trim().isNotEmpty) s.data['title'] = (body['title'] as String).trim();
    if (body['on_time_min'] is num) s.data['on_time_min'] = onTime;
    if (body['late_min'] is num) s.data['late_min'] = late;
    if (body['record_late'] is bool) s.data['record_late'] = body['record_late'];
    if (body['code_required'] is bool) s.data['code_required'] = body['code_required'];
    if (body['radius_m'] is num) s.data['radius_m'] = _asInt(body['radius_m']);
    if (body['show_on_home'] is bool) s.data['show_on_home'] = body['show_on_home'];
    s.data['rev'] = (_asInt(s.data['rev']) ?? 0) + 1;
    return (200, _sheetJson(s));
  }

  DemoAnswer _deleteAttendance(String id) {
    final s = _sheets[id];
    if (s == null) return DemoWorld._missing;
    if (s.data['status'] == 'open') return DemoWorld._refusal(409, 'attendance.errSettling');
    s.cancelTimers();
    _sheets.remove(id);
    _deletedSheets.add(id);
    return DemoWorld._gone;
  }

  DemoAnswer _closeAttendanceRoute(String id) {
    final s = _sheets[id];
    if (s == null) return DemoWorld._missing;
    final st = s.data['status'] as String?;
    if (st == 'scheduled' || st == 'cancelled') return DemoWorld._refusal(409, 'attendance.errNotStarted');
    if (st == 'closed') return (200, {'status': 'closed', 'closed_at': s.data['closed_at']});
    return (200, _closeSheet(s, 'manual'));
  }

  DemoJson _closeSheet(_Sheet s, String reason) {
    s.checkIns?.cancel();
    s.autoClose?.cancel();
    final t = w.now();
    final cid = s.data['course_id'] as String;
    final id = s.data['id'] as String;
    s.data
      ..['status'] = 'closed'
      ..['closed_at'] = t
      ..['close_reason'] = reason
      ..['record_count'] = s.records.length;
    w.push(cid, 'attendance.closed', {'attendance_id': id, 'closed_at': t, 'reason': reason});
    s.settle?.cancel();
    s.settle = Timer(
      const Duration(milliseconds: 800),
      () => w.push(cid, 'attendance.settled', {'attendance_id': id, 'record_count': s.records.length}),
    );
    return {'status': 'closing', 'closed_at': t};
  }

  static String _codeAt(String id, int step) {
    final seed = id.codeUnits.fold<int>(0, (h, c) => (h * 31 + c) & 0x7fffffff);
    return (((step ~/ 10000 * 7919 + seed + 104729) % 900000).abs() + 100000).toString();
  }

  DemoAnswer _attendanceCode(String id) {
    final s = _sheets[id];
    if (s == null) return DemoWorld._missing;
    if (s.data['status'] != 'open') return DemoWorld._refusal(409, 'attendance.errClosed');
    if (s.data['code_required'] != true) return DemoWorld._refusal(409, 'attendance.errCodeNotEnabled');
    final t = w.now();
    final start = t - t % 10000;
    return (
      200,
      {
        'server_now': t,
        'step_ms': 10000,
        'grace_ms': 5000,
        'codes': [
          for (var k = 0; k < 6; k++)
            {'code': _codeAt(id, start + k * 10000), 'starts_at': start + k * 10000, 'ends_at': start + (k + 1) * 10000},
        ],
      },
    );
  }

  bool _validCode(String id, String code, int t) {
    final step = t - t % 10000;
    if (code == _codeAt(id, step)) return true;
    if (t - step <= 5000 && code == _codeAt(id, step - 10000)) return true;
    if (step + 10000 - t <= 1000 && code == _codeAt(id, step + 10000)) return true;
    return false;
  }

  DemoAnswer _checkIn(String id, DemoJson body) {
    final s = _sheets[id];
    if (s == null) return DemoWorld._missing;
    if (s.data['status'] != 'open') return DemoWorld._refusal(409, 'attendance.errClosed');
    final t = w.now();
    if (s.data['code_required'] == true) {
      final code = _asStr(body['code']);
      if (code == null || !_validCode(id, code, t)) return DemoWorld._refusal(400, 'attendance.errCodeInvalid');
    }
    final lat = _asDouble(body['lat']);
    final lng = _asDouble(body['lng']);
    if (s.data['mode'] == 'gps' && (lat == null || lng == null)) return DemoWorld._refusal(400, 'attendance.errLocationRequired');

    final uid = _meId;
    var r = s.records[uid];
    if (r == null) {
      r = {
        ...w._who(w._person(0)),
        'user_id': uid,
        'display_name': w.me['display_name'],
        'status': 'absent',
        'leave_type': null,
        'checked_in_at': null,
        'source': 'system',
        'gps': null,
        'gps_flag': 'none',
        'rev': 0,
      };
      s.records[uid] = r;
    }
    // Idempotent once already checked in.
    if (r['status'] != 'absent') {
      return (200, {'status': r['status'], 'checked_in_at': r['checked_in_at'], 'gps_flag': r['gps_flag'] ?? 'none'});
    }
    final onTimeUntil = _asInt(s.data['on_time_until']) ?? t;
    final onTime = t <= onTimeUntil;
    final nextStatus = onTime ? 'on_time' : 'late';
    var gpsFlag = 'none';
    DemoJson? gps;
    if (lat != null && lng != null) {
      final acc = _asDouble(body['accuracy_m']) ?? 20.0;
      final center = _asMap(s.data['center']);
      double? dist;
      if (center != null) {
        final clat = _asDouble(center['lat']) ?? lat;
        final clng = _asDouble(center['lng']) ?? lng;
        dist = _haversineM(clat, clng, lat, lng);
        final radius = _asInt(s.data['radius_m']) ?? 100;
        if (acc > 200) {
          gpsFlag = 'low_accuracy';
        } else if (dist > radius) {
          gpsFlag = 'out_of_range';
        }
      }
      gps = {'lat': lat, 'lng': lng, 'accuracy_m': acc, 'distance_m': dist?.round()};
    }
    r
      ..['status'] = nextStatus
      ..['checked_in_at'] = nextStatus == 'absent' ? null : t
      ..['source'] = 'student'
      ..['gps'] = gps
      ..['gps_flag'] = gpsFlag
      ..['rev'] = (_asInt(r['rev']) ?? 0) + 1;
    if (!w.student) {
      w.push(s.data['course_id'] as String, 'attendance.updated', {
        'attendance_id': id,
        'counts': _sheetCounts(s),
        'changed': _changedRecord(r),
      });
    }
    return (200, {'status': r['status'], 'checked_in_at': r['checked_in_at'], 'gps_flag': gpsFlag});
  }

  static double _haversineM(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = (lat2 - lat1) * pi / 180.0;
    final dLng = (lng2 - lng1) * pi / 180.0;
    final a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * pi / 180.0) * cos(lat2 * pi / 180.0) * sin(dLng / 2) * sin(dLng / 2);
    return 2 * r * asin(sqrt(a.clamp(0.0, 1.0)));
  }

  DemoAnswer _attendanceRecords(String id) {
    final s = _sheets[id];
    if (s == null) return DemoWorld._missing;
    final active = _activeIn(s);
    final rows = [
      for (final r in s.records.values) {..._withReview(r), 'in_class': active.contains(r['user_id'])},
    ]..sort(_seatCmp);
    final open = s.data['status'] == 'open';
    return (
      200,
      {'results': rows, 'next_cursor': null, 'phase': s.data['status'], 'source': open ? 'live' : 'd1', 'counts': _sheetCounts(s)},
    );
  }

  /// What the course is told after a closed sheet was corrected.
  void _recordsChanged(_Sheet s) {
    final cid = s.data['course_id'] as String;
    w.push(cid, 'course.changed', {'course_id': cid, 'scope': 'attendance', 'id': s.data['id']});
    w.push(cid, 'course.changed', {'course_id': cid, 'scope': 'stats'});
  }

  /// The sheet [id] when it is closed; otherwise the refusal.
  (_Sheet?, DemoAnswer?) _closedSheet(String id) {
    final s = _sheets[id];
    if (s == null) return (null, DemoWorld._missing);
    if (_checkActiveCourse(s.data['course_id'] as String) case final err?) return (null, err);
    return switch (s.data['status']) {
      'closed' => (s, null),
      'scheduled' || 'cancelled' => (null, DemoWorld._refusal(409, 'attendance.errNotStarted')),
      _ => (null, DemoWorld._refusal(409, 'attendance.errSettling')),
    };
  }

  Set<Object?> _activeIn(_Sheet s) => {for (final m in w.studentsOf(s.data['course_id'] as String)) m['user_id']};

  DemoAnswer _bulkOnTime(String id) {
    final (s, refused) = _closedSheet(id);
    if (s == null) return refused!;
    final active = _activeIn(s);
    final changed = <DemoJson>[];
    for (final r in s.records.values) {
      if (r['source'] != 'system' || r['status'] != 'absent' || !active.contains(r['user_id'])) continue;
      r
        ..['status'] = 'on_time'
        ..['source'] = 'staff'
        ..['rev'] = (_asInt(r['rev']) ?? 0) + 1;
      _markedNow(s, r);
      changed.add({'user_id': r['user_id'], 'rev': r['rev']});
    }
    if (changed.isNotEmpty) _recordsChanged(s);
    return (200, {'changed': changed});
  }

  DemoAnswer _undoBulk(String id, DemoJson body) {
    final (s, refused) = _closedSheet(id);
    if (s == null) return refused!;
    var reverted = 0;
    for (final m in _asMaps(body['records'])) {
      final r = s.records[m['user_id']];
      if (r == null || r['rev'] != m['rev'] || r['source'] != 'staff' || r['status'] != 'on_time') continue;
      r
        ..['status'] = 'absent'
        ..['source'] = 'system'
        ..['checked_in_at'] = null
        ..['rev'] = (_asInt(r['rev']) ?? 0) + 1;
      reverted++;
    }
    if (reverted > 0) _recordsChanged(s);
    return (200, {'reverted': reverted});
  }

  /// A mark by staff has a time only where staff do the marking; on any other closed sheet it is no check-in.
  void _markedNow(_Sheet s, DemoJson r) {
    if (s.data['mode'] == 'manual' || s.data['status'] == 'open') r['checked_in_at'] ??= w.now();
  }

  DemoAnswer _patchAttendanceRecord(String id, String uid, DemoJson body) {
    final s = _sheets[id];
    if (s == null) return DemoWorld._missing;
    final st = s.data['status'] as String?;
    if (st == 'scheduled' || st == 'cancelled') return DemoWorld._refusal(409, 'attendance.errNotStarted');
    final r = s.records[uid];
    if (r == null) return DemoWorld._missing;
    final rev = _asInt(body['rev']);
    if (rev != null && rev != r['rev']) return DemoWorld._conflict;
    final newStatus = _asStr(body['status']) ?? r['status'] as String;
    r['status'] = newStatus;
    if (newStatus == 'leave') {
      if (body.containsKey('leave_type')) r['leave_type'] = _asStr(body['leave_type']);
    } else {
      r['leave_type'] = null;
    }
    if (body['gps_flag'] is String) r['gps_flag'] = body['gps_flag'];
    if (newStatus == 'on_time' || newStatus == 'late') _markedNow(s, r);
    r
      ..['source'] = 'staff'
      ..['rev'] = (_asInt(r['rev']) ?? 0) + 1;
    if (st == 'open') {
      w.push(s.data['course_id'] as String, 'attendance.updated', {
        'attendance_id': id,
        'counts': _sheetCounts(s),
        'changed': _changedRecord(r),
      });
    } else {
      _recordsChanged(s);
    }
    // Like the server, without the review fields: a confirmed record has nothing left to review.
    return (
      200,
      {...r, 'source_of_truth': st == 'open' ? 'live' : 'd1'}
        ..remove('needs_review')
        ..remove('review_reasons'),
    );
  }

  DemoAnswer _attendanceLocations(String id) {
    final s = _sheets[id];
    if (s == null) return DemoWorld._missing;
    final pins = <DemoJson>[];
    for (final r in s.records.values) {
      final gps = _asMap(r['gps']);
      if (gps == null || gps['lat'] is! num || gps['lng'] is! num) continue;
      final reasons = _reviewReasons(r);
      pins.add({
        'user_id': r['user_id'],
        'display_name': r['display_name'],
        'student_no': r['student_no'],
        'seat_no': r['seat_no'],
        'status': r['status'],
        'checked_in_at': r['checked_in_at'],
        'lat': gps['lat'],
        'lng': gps['lng'],
        'accuracy_m': gps['accuracy_m'],
        'distance_m': gps['distance_m'],
        'gps_flag': r['gps_flag'] ?? 'none',
        'needs_review': reasons.isNotEmpty,
        'review_reasons': reasons,
        'rev': r['rev'],
      });
    }
    pins.sort(_seatCmp);
    return (
      200,
      {
        'attendance_id': id,
        'mode': s.data['mode'],
        'phase': s.data['status'],
        'radius_m': s.data['radius_m'],
        'center': s.data['center'],
        'purged': false,
        'results': pins,
      },
    );
  }

  static const _statuses = ['on_time', 'late', 'absent', 'leave'];

  /// On time or late, out of the sheets the student has a record on; null when there is none.
  static double? _attendanceRate(Map<String, int> n) {
    final all = n.values.fold(0, (a, b) => a + b);
    return all == 0 ? null : ((n['on_time']! + n['late']!) / all * 10000).round() / 10000;
  }

  /// The students of a course by its closed sheets, the oldest first: what the summary, the table and the file are made of.
  ({List<_Sheet> sheets, List<({DemoJson who, List<DemoJson?> marks, Map<String, int> totals})> students}) _attendanceTable(String cid) {
    int at(_Sheet s) => _asInt(s.data['opened_at']) ?? _asInt(s.data['created_at']) ?? 0;
    final sheets = [
      for (final s in _sheets.values)
        if (s.data['course_id'] == cid && s.data['status'] == 'closed') s,
    ]..sort((a, b) => at(a) != at(b) ? at(a).compareTo(at(b)) : (a.data['id'] as String).compareTo(b.data['id'] as String));
    final students = [...w.studentsOf(cid)]..sort(_seatCmp);
    return (
      sheets: sheets,
      students: [
        for (final st in students)
          if ([for (final s in sheets) s.records[st['user_id']]] case final marks)
            (who: w._who(st), marks: marks, totals: {for (final k in _statuses) k: marks.where((m) => m?['status'] == k).length}),
      ],
    );
  }

  /// Attendance, a question or an exam is running.
  bool _somethingOpen(String cid) =>
      _sheets.values.any((s) => s.data['course_id'] == cid && s.data['status'] == 'open') ||
      w._activities.values.any((a) => a['course_id'] == cid && a['status'] == 'open');

  DemoAnswer _attendanceSummary(String cid) {
    if (!w.courses.containsKey(cid)) return DemoWorld._missing;
    final t = _attendanceTable(cid);
    return (
      200,
      {
        'closed_sessions': t.sheets.length,
        'results': [
          for (final s in t.students) {...s.who, ...s.totals, 'attendance_rate': _attendanceRate(s.totals)},
        ],
      },
    );
  }

  DemoAnswer _attendanceMatrix(String cid) {
    if (!w.courses.containsKey(cid)) return DemoWorld._missing;
    final t = _attendanceTable(cid);
    return (
      200,
      {
        'in_progress': _somethingOpen(cid),
        'sheets': [
          for (final s in t.sheets)
            {'id': s.data['id'], 'title': s.data['title'], 'mode': s.data['mode'], 'opened_at': s.data['opened_at']},
        ],
        'students': [
          for (final s in t.students)
            {
              ...s.who,
              'marks': [for (final m in s.marks) m?['status']],
              ...s.totals,
              'attendance_rate': _attendanceRate(s.totals),
            },
        ],
      },
    );
  }

  DemoAnswer _attendanceExport(String cid) {
    if (!w.courses.containsKey(cid)) return DemoWorld._missing;
    final t = _attendanceTable(cid);
    final word = {'on_time': w.t('準時', 'On time'), 'late': w.t('遲到', 'Late'), 'absent': w.t('未到', 'Absent'), 'leave': w.t('請假', 'Leave')};
    String mark(DemoJson? m) {
      if (m == null) return w.t('不在名單', 'Not on roster');
      final type = m['status'] == 'leave' ? _asStr(m['leave_type']) : null;
      return type == null || type.isEmpty ? word[m['status']]! : w.t('${word['leave']}（$type）', '${word['leave']} ($type)');
    }

    String cell(Object? v) {
      final s = '${v ?? ''}';
      return s.contains(RegExp('[",\r\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
    }

    // As the server writes it: without a trailing `.0`.
    String percent(double? r) => r == null ? '' : '${(r * 10000).round() / 100}'.replaceFirst(RegExp(r'\.0$'), '');
    final emails = {for (final s in w.studentsOf(cid)) s['user_id']: s['email']};
    final rows = <List<Object?>>[
      if (_somethingOpen(cid))
        [w.t('註：進行中或結算中的活動與點名未納入', 'Note: activities and attendance sheets in progress or being settled are not included')],
      [
        ...w.t('座號,學號,姓名,Email', 'Seat no.,Student no.,Name,Email').split(','),
        for (final s in t.sheets) s.data['title'],
        ...word.values,
        w.t('出席率（%）', 'Attendance rate (%)'),
      ],
      for (final s in t.students)
        [
          s.who['seat_no'],
          s.who['student_no'],
          s.who['display_name'],
          emails[s.who['user_id']],
          ...s.marks.map(mark),
          ...s.totals.values,
          percent(_attendanceRate(s.totals)),
        ],
    ];
    return (200, DemoWorld.csv([for (final r in rows) r.map(cell).join(',')].join('\r\n')));
  }

  DemoAnswer _myAttendance(String cid) {
    final course = w.courses[cid];
    if (course == null) return DemoWorld._missing;
    if (course['student_history_enabled'] == false) return DemoWorld._refusal(403, 'courses.errHistoryDisabled');
    final uid = _meId;
    final closed = [
      for (final s in _sheets.values)
        if (s.data['course_id'] == cid && s.data['status'] == 'closed') s,
    ]..sort((a, b) => (_asInt(b.data['opened_at']) ?? 0).compareTo(_asInt(a.data['opened_at']) ?? 0));
    var onTime = 0, late = 0, absent = 0, leave = 0;
    final rows = <DemoJson>[];
    for (final s in closed) {
      final rec = s.records[uid];
      final st = rec?['status'] as String?;
      switch (st) {
        case 'on_time':
          onTime++;
        case 'late':
          late++;
        case 'leave':
          leave++;
        case 'absent':
          absent++;
      }
      rows.add({
        'attendance_id': s.data['id'],
        'title': s.data['title'],
        'mode': s.data['mode'],
        'opened_at': s.data['opened_at'],
        'closed_at': s.data['closed_at'],
        'status': st,
        'leave_type': rec?['leave_type'],
        'checked_in_at': rec?['checked_in_at'],
      });
    }
    return (
      200,
      {
        'summary': {
          'closed_sessions': closed.length,
          'on_time': onTime,
          'late': late,
          'absent': absent,
          'leave': leave,
          'attendance_rate': _attendanceRate({'on_time': onTime, 'late': late, 'absent': absent, 'leave': leave}),
        },
        'results': rows,
      },
    );
  }

  // ── attendance schedules ──────────────────────────────────

  DemoJson _scheduleView(DemoJson sc) {
    final sid = sc['id'] as String;
    final cid = sc['course_id'] as String?;
    final linked = [
      for (final s in _sheets.values)
        if (s.data['schedule_id'] == sid && (cid == null || s.data['course_id'] == cid)) s.data,
    ];
    if (linked.isEmpty && sc['sessions'] is Map) return DemoJson.from(sc);
    var scheduled = 0, started = 0, cancelled = 0;
    int? nextOpen;
    for (final s in linked) {
      final st = s['status'] as String?;
      if (st == 'scheduled') {
        scheduled++;
        final at = _asInt(s['scheduled_open_at']);
        if (at != null && (nextOpen == null || at < nextOpen)) nextOpen = at;
      } else if (st == 'cancelled') {
        cancelled++;
      } else {
        started++;
      }
    }
    return {
      ...sc,
      'sessions': {'scheduled': scheduled, 'started': started, 'cancelled': cancelled},
      'next_open_at': nextOpen,
    };
  }

  DemoAnswer _listSchedules(String cid) {
    if (!w.courses.containsKey(cid)) return DemoWorld._missing;
    final list = _schedules[cid] ?? const <DemoJson>[];
    return (
      200,
      {
        'results': [for (final s in list) _scheduleView(s)],
      },
    );
  }

  DemoAnswer _createSchedule(String cid, DemoJson body) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final startStr = _asStr(body['start_date']) ?? '';
    final endStr = _asStr(body['end_date']) ?? '';
    final timeStr = _asStr(body['time_of_day']) ?? '09:00';
    final weekdays = {
      for (final d in (body['weekdays'] is List ? body['weekdays'] as List<dynamic> : const <dynamic>[]))
        if (d is num && d.toInt() >= 0 && d.toInt() <= 6) d.toInt(),
    }.toList()..sort();
    final startDate = DateTime.tryParse('${startStr}T00:00:00Z');
    final endDate = DateTime.tryParse('${endStr}T00:00:00Z');
    final hm = timeStr.split(':');
    final hh = hm.length == 2 ? int.tryParse(hm[0]) : null;
    final mm = hm.length == 2 ? int.tryParse(hm[1]) : null;
    if (startDate == null || endDate == null || endDate.isBefore(startDate) || weekdays.isEmpty || hh == null || mm == null) {
      return DemoWorld._refusal(400, 'common.errValidation', {'start_date': 'attendance.validation.dateFormat'});
    }
    final mode = _asStr(body['mode']) ?? 'quick';
    final center = body['center'] is Map ? _copyJson(body['center']) as DemoJson : null;
    if (mode == 'gps' && center == null) {
      return DemoWorld._refusal(400, 'common.errValidation', {'center': 'attendance.validation.centerRequired'});
    }
    final t = w.now();
    final occurrences = <({String date, int at})>[];
    for (var day = startDate; !day.isAfter(endDate); day = day.add(const Duration(days: 1))) {
      // DateTime.weekday is 1=Mon..7=Sun; schedule weekdays are 0=Sun..6=Sat.
      final wd = day.weekday % 7;
      if (!weekdays.contains(wd)) continue;
      final at = DateTime.utc(day.year, day.month, day.day, hh, mm).millisecondsSinceEpoch - DemoWorld._taipei;
      if (at <= t) continue;
      final date = day.toIso8601String().substring(0, 10);
      occurrences.add((date: date, at: at));
      if (occurrences.length > 120) {
        return DemoWorld._refusal(400, 'common.errValidation', {'end_date': 'attendance.validation.scheduleTooMany'});
      }
    }
    if (occurrences.isEmpty) {
      return DemoWorld._refusal(400, 'common.errValidation', {'start_date': 'attendance.validation.scheduleEmpty'});
    }
    final sid = w._id('schedule');
    final onTime = _asInt(body['on_time_min']) ?? 3;
    final late = _asInt(body['late_min']) ?? 5;
    final recordLate = body['record_late'] != false;
    final codeReq = body['code_required'] == true;
    final radius = _asInt(body['radius_m']) ?? 100;
    final showOnHome = body['show_on_home'] != false;
    final autoOpen = body['auto_open'] == true;
    final createdSessions = <DemoJson>[];
    for (final o in occurrences) {
      final atid = w._id('attendance');
      final title = '${o.date} $timeStr';
      _sheets[atid] = _Sheet({
        'id': atid,
        'course_id': cid,
        'title': title,
        'mode': mode,
        'status': 'scheduled',
        'on_time_min': onTime,
        'late_min': late,
        'record_late': recordLate,
        'code_required': codeReq,
        'radius_m': radius,
        'center': center == null ? null : _copyJson(center),
        'scheduled_open_at': o.at,
        'schedule_id': sid,
        'opened_at': null,
        'on_time_until': null,
        'closes_at': null,
        'closed_at': null,
        'close_reason': null,
        'record_count': 0,
        'show_on_home': showOnHome,
        'rev': 0,
        'created_at': t,
      }, <String, DemoJson>{});
      createdSessions.add({'id': atid, 'title': title, 'scheduled_open_at': o.at});
    }
    final sc = <String, dynamic>{
      'id': sid,
      'course_id': cid,
      'mode': mode,
      'start_date': startStr,
      'end_date': endStr,
      'weekdays': weekdays,
      'time_of_day': timeStr,
      'timezone': _asStr(body['timezone']) ?? 'Asia/Taipei',
      'on_time_min': onTime,
      'late_min': late,
      'record_late': recordLate,
      'code_required': codeReq,
      'radius_m': radius,
      'center': center,
      'show_on_home': showOnHome,
      'auto_open': autoOpen,
      'created_at': t,
    };
    (_schedules[cid] ??= []).insert(0, sc);
    return (201, {..._scheduleView(sc), 'created_sessions': createdSessions});
  }

  DemoAnswer _patchSchedule(String sid, DemoJson body) {
    for (final list in _schedules.values) {
      for (final sc in list) {
        if (sc['id'] != sid) continue;
        if (body['auto_open'] is bool) sc['auto_open'] = body['auto_open'];
        return (200, _scheduleView(sc));
      }
    }
    return DemoWorld._missing;
  }

  DemoAnswer _deleteSchedule(String sid) {
    for (final list in _schedules.values) {
      final at = list.indexWhere((s) => s['id'] == sid);
      if (at < 0) continue;
      list.removeAt(at);
      var cancelled = 0;
      for (final id in _sheets.keys.toList()) {
        final s = _sheets[id]!;
        if (s.data['schedule_id'] == sid && s.data['status'] == 'scheduled') {
          s.cancelTimers();
          _sheets.remove(id);
          _deletedSheets.add(id);
          cancelled++;
        }
      }
      return (200, {'cancelled': cancelled});
    }
    return DemoWorld._missing;
  }

  // ── activities & questions ────────────────────────────────

  _ActivityRun? _runOf(String aid, [int? runNo]) {
    final map = _runs[aid];
    if (map == null) return null;
    final a = w._activities[aid];
    final no = runNo ?? _asInt(a?['run_no']) ?? 1;
    return map[no];
  }

  /// The run's state. One that ended before the visitor came starts from what was recorded or made up for it.
  _ActivityRun _ensureRun(String aid, int runNo) {
    final runs = _runs[aid] ??= {};
    if (runs[runNo] case final run?) return run;
    final run = runs[runNo] = _ActivityRun(runNo);
    final a = w._activities[aid];
    if (a == null || a['status'] != 'closed' || (_asInt(a['run_no']) ?? 1) != runNo) return run;
    if (aid == DemoBackend.examId) {
      run.recorded = true;
      _hydrateRecordedExam(a, run);
    } else {
      run.answers.addAll(w._madeUpAnswers(a));
    }
    return run;
  }

  DemoJson _normalizeExamSettings(Object? raw, {DemoJson? prev}) {
    final m = _asMap(raw) ?? const <String, dynamic>{};
    final base = prev ?? const <String, dynamic>{};
    final timing = m['timing'] == 'personal'
        ? 'personal'
        : (m['timing'] == 'class' ? 'class' : (base['timing'] == 'personal' ? 'personal' : 'class'));
    final review = switch (m['review'] ?? base['review']) {
      'paper' => 'paper',
      'score' => 'score',
      _ => 'full',
    };
    final monitor = (m['monitor'] ?? base['monitor']) == true;
    final drawGroups = m.containsKey('draw_groups')
        ? [
            for (final g in _asMaps(m['draw_groups']))
              {'key': '${g['key'] ?? ''}', 'title': _asStr(g['title']), 'pick': (_asInt(g['pick']) ?? 1).clamp(1, 99)},
          ]
        : _asMaps(base['draw_groups']);
    return {
      'shuffle_items': (m['shuffle_items'] ?? base['shuffle_items']) == true,
      'shuffle_options': (m['shuffle_options'] ?? base['shuffle_options']) == true,
      'multi_scoring': (m['multi_scoring'] ?? base['multi_scoring']) == 'per_option' ? 'per_option' : 'all_or_nothing',
      'monitor': monitor,
      'monitor_fullscreen': monitor && (m['monitor_fullscreen'] ?? base['monitor_fullscreen']) == true,
      'cover_on_blur': (m['cover_on_blur'] ?? base['cover_on_blur']) == true,
      'watermark': (m['watermark'] ?? base['watermark']) == true,
      'page_size': m.containsKey('page_size') ? _asInt(m['page_size']) : _asInt(base['page_size']),
      'draw_groups': drawGroups,
      'review': review,
      'timing': timing,
      'latest_end_at': timing == 'personal'
          ? (m.containsKey('latest_end_at') ? _asInt(m['latest_end_at']) : _asInt(base['latest_end_at']))
          : null,
      'score_on_submit': (m['score_on_submit'] ?? base['score_on_submit']) == true,
    };
  }

  DemoJson _normalizePeer(Object? raw) {
    final m = _asMap(raw) ?? const <String, dynamic>{};
    final mode = m['mode'] == 'intra' ? 'intra' : 'inter';
    final criteria = [
      for (final c in _asMaps(m['criteria']))
        {
          'id': (_asStr(c['id'])?.isNotEmpty == true) ? c['id'] : w._id('crit'),
          'name': _asStr(c['name'])?.trim() ?? '',
          'max_score': (_asInt(c['max_score']) ?? 10).clamp(1, 30),
          'descriptions': c['descriptions'] is List ? _asStrings(c['descriptions']) : null,
          'rating_enabled': c['rating_enabled'] != false,
          'comment_enabled': c['comment_enabled'] != false,
        },
    ];
    return {'mode': mode, 'criteria': criteria};
  }

  List<DemoJson> _normalizeItems(Object? raw, {bool keepIds = false}) {
    final out = <DemoJson>[];
    for (final it in _asMaps(raw)) {
      final type = _asStr(it['type']) ?? 'single';
      final itemId = (keepIds && _asStr(it['id'])?.isNotEmpty == true) ? it['id'] as String : w._id('item');
      final isChoice = type == 'single' || type == 'multi';
      final opts = <DemoJson>[
        if (isChoice)
          for (final o in _asMaps(it['options']))
            {
              'id': (keepIds && _asStr(o['id'])?.isNotEmpty == true) ? o['id'] as String : w._id('opt'),
              'label': _asStr(o['label'])?.trim() ?? '',
              'media_file_id': _asStr(o['media_file_id']),
              'is_correct': o['is_correct'] == true,
              'misconception': _filled(o['misconception']),
            },
      ];
      final item = <String, dynamic>{
        'id': itemId,
        'type': type,
        'prompt': _asStr(it['prompt']) ?? '',
        'max_chars': _asInt(it['max_chars']) ?? 1000,
        'require_image': type == 'image' || it['require_image'] == true,
        'allow_other': type == 'single' && it['allow_other'] == true,
        'media_file_id': _asStr(it['media_file_id']),
        'options': opts,
      };
      if (it['points'] is num) item['points'] = _asDouble(it['points']);
      if (it.containsKey('explanation_file_id')) item['explanation_file_id'] = _asStr(it['explanation_file_id']);
      if (it.containsKey('draw_group')) item['draw_group'] = _asStr(it['draw_group']);
      if (_filled(it['section']) case final sec?) item['section'] = sec;
      if (_filled(it['teacher_note']) case final note?) item['teacher_note'] = note;
      if (type == 'text' && item['require_image'] != true && it.containsKey('correct_text')) {
        item['correct_text'] = _normalizeTextKey(it['correct_text']);
      }
      if (type == 'hotspot' && it['hotspot'] is Map) item['hotspot'] = _copyJson(it['hotspot']);
      if (type == 'numeric' && it['numeric'] is Map) item['numeric'] = _copyJson(it['numeric']);
      if (type == 'ordering' && it['ordering'] is Map) item['ordering'] = _normalizeOrdering(_asMap(it['ordering'])!);
      out.add(item);
    }
    return out;
  }

  DemoJson _normalizeOrdering(DemoJson raw) {
    final rawSteps = _asMaps(raw['steps']);
    final steps = [
      for (final s in rawSteps)
        {'id': (_asStr(s['id'])?.isNotEmpty == true) ? s['id'] as String : w._id('step'), 'text': _asStr(s['text'])?.trim() ?? ''},
    ];
    final inter = [
      for (final n in (raw['interchangeable'] is List ? raw['interchangeable'] as List<dynamic> : const <dynamic>[]))
        if (n is num && n.toInt() >= 0 && n.toInt() < steps.length) n.toInt(),
    ]..sort();
    // Shuffle `shown` so it is not already an accepted order when >= 2 ranks exist.
    final ranks = _orderingRanks(steps.length, inter);
    final order = [for (var i = 0; i < steps.length; i++) i];
    bool accepted() {
      for (var p = 1; p < order.length; p++) {
        if (ranks[order[p - 1]] > ranks[order[p]]) return false;
      }
      return true;
    }

    if (ranks.toSet().length >= 2) {
      for (var tries = 0; tries < 20 && accepted(); tries++) {
        order.shuffle(w.random);
      }
      if (accepted() && order.length >= 2) {
        final tmp = order[0];
        order[0] = order[order.length - 1];
        order[order.length - 1] = tmp;
      }
    }
    return {
      'steps': steps,
      'interchangeable': inter,
      'shown': [for (final i in order) steps[i]['id']],
    };
  }

  static List<int> _orderingRanks(int n, List<int> inter) {
    final first = inter.isEmpty ? -1 : inter.reduce(min);
    final set = inter.toSet();
    return [for (var i = 0; i < n; i++) set.contains(i) ? first : i];
  }

  static List<DemoJson> _shownCards(DemoJson spec) {
    final steps = _asMaps(spec['steps']);
    final byId = {for (final s in steps) s['id'] as String: s};
    final shown = _asStrings(spec['shown']);
    if (shown.isEmpty) {
      return [
        for (final s in steps) {'id': s['id'], 'text': s['text']},
      ];
    }
    return [
      for (final id in shown)
        if (byId[id] case final s?) {'id': s['id'], 'text': s['text']},
    ];
  }

  static String? _filled(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

  static String? _normalizeTextKey(Object? raw) {
    if (raw is! String) return null;
    final lines = [
      for (final l in raw.split(RegExp(r'\r?\n')))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    return lines.isEmpty ? null : lines.join('\n');
  }

  static bool _matchTextKey(String key, String answer) {
    final norm = answer.trim().toLowerCase();
    for (final line in key.split('\n')) {
      if (line.trim().toLowerCase() == norm) return true;
    }
    return false;
  }

  static ({int itemsPerStudent, double totalPoints}) _examPaperShape(List<DemoJson> items, DemoJson exam) {
    final groups = _asMaps(exam['draw_groups']);
    final fixed = groups.isEmpty
        ? items
        : [
            for (final i in items)
              if (i['draw_group'] == null) i,
          ];
    var n = fixed.length;
    var pts = fixed.fold<double>(0, (s, i) => s + (_asDouble(i['points']) ?? 0));
    for (final g in groups) {
      final key = g['key'];
      final inGroup = [
        for (final i in items)
          if (i['draw_group'] == key) i,
      ];
      final k = min(_asInt(g['pick']) ?? 1, inGroup.length);
      n += k;
      if (inGroup.isNotEmpty) pts += k * (_asDouble(inGroup.first['points']) ?? 0);
    }
    return (itemsPerStudent: n, totalPoints: (pts * 100).round() / 100);
  }

  static List<String> _normalizeTags(Object? raw) {
    final seen = <String>{};
    final out = <String>[];
    for (final t in _asStrings(raw)) {
      final trimmed = t.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) out.add(trimmed);
    }
    return out;
  }

  String _defaultTitle(String kind, List<DemoJson> items) {
    if (kind == 'peer') return w.t('未命名互評', 'Untitled peer review');
    final prompt = items.isEmpty ? '' : (_asStr(items.first['prompt'])?.trim() ?? '');
    if (prompt.isEmpty) return w.t('未命名題目', 'Untitled question');
    return prompt.length > 50 ? prompt.substring(0, 50) : prompt;
  }

  DemoAnswer _createActivity(String cid, DemoJson body) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final kind = _asStr(body['kind']) ?? 'question';
    final isPeer = kind == 'peer';
    final isExam = kind == 'exam';
    final items = isPeer ? <DemoJson>[] : _normalizeItems(body['items']);
    final title = _filled(body['title']) ?? _defaultTitle(kind, items);
    final status = body['status'] == 'draft' ? 'draft' : 'ready';
    final exam = isExam ? _normalizeExamSettings(body['exam']) : null;
    final peer = isPeer ? _normalizePeer(body['peer']) : null;
    final shape = isExam ? _examPaperShape(items, exam!) : null;
    final id = w._id('activity');
    final t = w.now();
    final activity = <String, dynamic>{
      'id': id,
      'course_id': cid,
      'folder_id': _asStr(body['folder_id']),
      'kind': kind,
      'title': title,
      'status': status,
      'answer_mode': isExam || isPeer ? 'individual' : (_asStr(body['answer_mode']) == 'group' ? 'group' : 'individual'),
      'anonymous': !isExam && body['anonymous'] == true,
      'allow_revise': !isExam && body['allow_revise'] == true,
      'revealed': false,
      'show_names': body['show_names'] == true,
      'duration_sec': _asInt(body['duration_sec']),
      'opened_at': null,
      'ends_at': null,
      'closed_at': null,
      'close_reason': null,
      'scheduled_open_at': null,
      'scheduled_close_at': null,
      'public_enabled': false,
      'public_code': null,
      'run_no': 1,
      'rev': 0,
      'response_count': null,
      'submission_count': null,
      'created_at': t,
      'tags': _normalizeTags(body['tags']),
      'item_type': items.isEmpty ? null : items.first['type'],
      'item_count': items.length,
      'items': items,
      'exam': ?exam,
      if (shape != null) ...{'total_points': shape.totalPoints, 'items_per_student': shape.itemsPerStudent},
      'peer': ?peer,
    };
    _prependActivity(id, activity);
    return (201, _staffActivityJson(activity));
  }

  DemoAnswer _createQuick(String cid, DemoJson body) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final type = switch (body['type']) {
      'multi' => 'multi',
      'text' => 'text',
      _ => 'single',
    };
    final prompt = _asStr(body['prompt'])?.trim() ?? '';
    final correct = _asStrings(body['correct']).toSet();
    final title =
        _filled(body['title']) ??
        (prompt.isNotEmpty ? (prompt.length > 50 ? prompt.substring(0, 50) : prompt) : '${w.t('即時題', 'Quick')} ${_hm(w.now())}');
    final item = <String, dynamic>{
      'type': type,
      'prompt': prompt,
      'max_chars': _asInt(body['max_chars']) ?? 1000,
      'options': type == 'text'
          ? const <Object>[]
          : [
              for (final label in const ['A', 'B', 'C', 'D']) {'label': label, 'is_correct': correct.contains(label)},
            ],
    };
    final (made, created) = _createActivity(cid, {
      'kind': 'quick',
      'title': title,
      'folder_id': _asStr(body['folder_id']),
      'status': 'ready',
      'answer_mode': _asStr(body['answer_mode']) ?? 'individual',
      'anonymous': body['anonymous'] == true,
      'allow_revise': body['allow_revise'] == true,
      'show_names': body['show_names'] == true,
      'duration_sec': _asInt(body['duration_sec']),
      'items': [item],
    });
    if (made != 201 || created is! Map<String, dynamic>) return (made, created);
    final a = w._activities[created['id'] as String]!;
    _openActivity(a, const {});
    return (201, _staffActivityJson(a));
  }

  DemoAnswer _updateActivity(String id, DemoJson body) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final rev = _asInt(body['rev']);
    if (rev != null && rev != a['rev']) return DemoWorld._conflict;
    final status = a['status'] as String;
    final editable = status == 'draft' || status == 'ready';
    const contentKeys = {'items', 'status', 'answer_mode', 'anonymous', 'allow_revise', 'show_names', 'duration_sec', 'peer', 'exam'};
    final editsContent = body.keys.any(contentKeys.contains);
    if (!editable && editsContent) return DemoWorld._refusal(409, 'live.errNotEditable');
    final runNo = _asInt(a['run_no']) ?? 1;
    if (runNo > 1 && body.containsKey('items')) return DemoWorld._refusal(409, 'live.errNotEditable');

    if (_filled(body['title']) case final t?) a['title'] = t;
    if (body.containsKey('folder_id')) a['folder_id'] = _asStr(body['folder_id']);
    if (body.containsKey('tags')) a['tags'] = _normalizeTags(body['tags']);

    if (editable) {
      if (body['status'] == 'draft' || body['status'] == 'ready') a['status'] = body['status'];
      if (a['kind'] != 'exam' && a['kind'] != 'peer' && (body['answer_mode'] == 'individual' || body['answer_mode'] == 'group')) {
        a['answer_mode'] = body['answer_mode'];
      }
      if (a['kind'] != 'exam' && body['anonymous'] is bool) a['anonymous'] = body['anonymous'];
      if (a['kind'] != 'exam' && body['allow_revise'] is bool) a['allow_revise'] = body['allow_revise'];
      if (body['show_names'] is bool) a['show_names'] = body['show_names'];
      if (body.containsKey('duration_sec')) a['duration_sec'] = _asInt(body['duration_sec']);
      if (a['kind'] != 'peer' && body['items'] is List) {
        final items = _normalizeItems(body['items']);
        a['items'] = items;
        a['item_type'] = items.isEmpty ? null : items.first['type'];
        a['item_count'] = items.length;
      }
      if (a['kind'] == 'exam' && body['exam'] is Map) {
        a['exam'] = _normalizeExamSettings(body['exam'], prev: _asMap(a['exam']));
      }
      if (a['kind'] == 'exam') {
        final shape = _examPaperShape(_asMaps(a['items']), _asMap(a['exam']) ?? const {});
        a['total_points'] = shape.totalPoints;
        a['items_per_student'] = shape.itemsPerStudent;
      }
      if (a['kind'] == 'peer' && body['peer'] is Map && runNo == 1 && a['opened_at'] == null) {
        a['peer'] = _normalizePeer(body['peer']);
      }
    }
    a['rev'] = (_asInt(a['rev']) ?? 0) + 1;
    return (200, _staffActivityJson(a));
  }

  DemoAnswer _deleteActivity(String id) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    if (a['status'] == 'open') return DemoWorld._refusal(409, 'live.errStillOpen');
    _scheduleTimers.remove(id)?.cancel();
    final runs = _runs.remove(id);
    if (runs != null) {
      for (final run in runs.values) {
        run.cancelTimers();
      }
    }
    w._activities.remove(id);
    return DemoWorld._gone;
  }

  DemoAnswer _duplicateActivity(String id) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final cid = a['course_id'] as String;
    if (_checkActiveCourse(cid) case final err?) return err;
    final exam = _asMap(a['exam']);
    return _createActivity(cid, {
      'kind': a['kind'],
      'title': a['title'],
      'folder_id': a['folder_id'],
      'status': a['status'] == 'draft' ? 'draft' : 'ready',
      'answer_mode': a['answer_mode'],
      'anonymous': a['anonymous'],
      'allow_revise': a['allow_revise'],
      'show_names': a['show_names'],
      'duration_sec': a['duration_sec'],
      'tags': _asStrings(a['tags']),
      'items': _copyJson(a['items']),
      if (exam != null) 'exam': {...exam, 'latest_end_at': null},
      if (a['peer'] is Map) 'peer': _copyJson(a['peer']),
    });
  }

  DemoAnswer _listActivities(String cid, Map<String, String> q) {
    if (!w.courses.containsKey(cid)) return DemoWorld._missing;
    final statuses = q['status']?.split(',').toSet();
    final kinds = q['kind']?.split(',').toSet();
    final folder = q['folder'];
    final since = q['opened_since'] == null ? null : int.tryParse(q['opened_since']!);
    final results = <DemoJson>[];
    for (final a in w._activities.values) {
      if (a['course_id'] != cid) continue;
      final st = a['status'] as String?;
      if (w.student && st != 'open' && st != 'closed') continue;
      if (statuses != null && !statuses.contains(st)) continue;
      if (kinds != null && !kinds.contains(a['kind'])) continue;
      if (folder != null && (folder == 'none' ? a['folder_id'] != null : a['folder_id'] != folder)) continue;
      if (since != null && (_asInt(a['opened_at']) ?? 0) < since) continue;
      final row = <String, dynamic>{
        for (final e in a.entries)
          if (!DemoWorld._itemOnly.contains(e.key)) e.key: e.value,
      };
      if (w.student) {
        row
          ..remove('response_count')
          ..remove('submission_count')
          ..remove('rev')
          ..remove('tags');
      }
      results.add(row);
    }
    return (200, {'results': results, 'next_cursor': null});
  }

  // ── item serialization (strictly hiding keys for students before reveal) ──

  bool _showKeyForStudent(DemoJson a) {
    if (a['revealed'] != true) return false;
    if (a['kind'] == 'exam') {
      if (a['status'] != 'closed') return false;
      final review = (_asMap(a['exam'])?['review'] as String?) ?? 'full';
      return review == 'full';
    }
    return true;
  }

  DemoJson _serializeItem(DemoJson item, DemoJson activity, {required bool staff, required bool showKey, String? studentId}) {
    final type = item['type'] as String? ?? 'single';
    final out = <String, dynamic>{
      'id': item['id'],
      'type': type,
      'prompt': item['prompt'] ?? '',
      'max_chars': item['max_chars'] ?? 1000,
      'require_image': type == 'image' || item['require_image'] == true,
      'allow_other': item['allow_other'] == true,
      'media_file_id': item['media_file_id'],
      if (item['section'] is String) 'section': item['section'],
      if (staff && item['teacher_note'] is String) 'teacher_note': item['teacher_note'],
      'options': [
        for (final o in _asMaps(item['options']))
          {
            'id': o['id'],
            'label': o['label'],
            'media_file_id': o['media_file_id'],
            if (staff || showKey) 'is_correct': o['is_correct'] == true,
            if (staff) 'misconception': o['misconception'],
          },
      ],
    };
    if (activity['kind'] == 'exam') {
      out['points'] = item['points'];
      if (staff) out['draw_group'] = item['draw_group'];
      out['explanation_file_id'] = (staff || showKey) ? item['explanation_file_id'] : null;
      if (type == 'text') out['correct_text'] = (staff || showKey) ? item['correct_text'] : null;
    }
    if (type == 'hotspot' && item['hotspot'] is Map) {
      if (staff || showKey) out['hotspot'] = _copyJson(item['hotspot']);
    }
    if (type == 'numeric' && item['numeric'] is Map) {
      final spec = _asMap(item['numeric'])!;
      if (staff) {
        out['numeric'] = _copyJson(spec);
      } else if (studentId != null) {
        final seed = '${activity['id']}:${activity['run_no'] ?? 1}:u:$studentId:${item['id']}';
        final vals = _drawValues(spec, seed);
        out['prompt'] = _fillPrompt(out['prompt'] as String, spec, vals);
        if (showKey) {
          final exp = _expectedAnswer(spec, vals);
          if (exp != null) out['expected'] = exp;
        }
      }
    }
    if (type == 'ordering' && item['ordering'] is Map) {
      final spec = _asMap(item['ordering'])!;
      out['cards'] = _shownCards(spec);
      if (staff || showKey) {
        out['ordering'] = {'steps': _copyJson(spec['steps']), 'interchangeable': _copyJson(spec['interchangeable'])};
      }
    }
    return out;
  }

  DemoJson _staffActivityJson(DemoJson a) {
    final items = _asMaps(a['items']);
    final hasImage = items.any((i) => i['type'] == 'image' || i['require_image'] == true);
    final closedAt = _asInt(a['closed_at']);
    final expireAt = a['status'] == 'closed' && closedAt != null && hasImage
        ? (_asInt(a['images_expire_at']) ?? closedAt + 365 * DemoWorld._day)
        : null;
    return {
      ...a,
      'items': [for (final it in items) _serializeItem(it, a, staff: true, showKey: true)],
      if (expireAt != null) ...{'images_expire_at': expireAt, 'images_expired': expireAt <= w.now()},
    };
  }

  DemoAnswer _getActivity(String id) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    if (!w.student) return (200, _staffActivityJson(a));

    final showKey = _showKeyForStudent(a);
    final uid = _meId;
    final items = [for (final it in _asMaps(a['items'])) _serializeItem(it, a, staff: false, showKey: showKey, studentId: uid)];
    final base = <String, dynamic>{...a, 'items': items}
      ..remove('response_count')
      ..remove('submission_count')
      ..remove('rev')
      ..remove('tags');

    if (a['kind'] == 'exam') {
      final exam = _normalizeExamSettings(a['exam']);
      base['exam'] = DemoJson.from(exam)..remove('draw_groups');
      final runNo = _asInt(a['run_no']) ?? 1;
      final seed = _orderSeed(id, runNo, uid);
      base['order_seed'] = seed;
      final run = a['status'] == 'closed' ? _ensureRun(id, runNo) : _runOf(id, runNo);
      DemoJson? sub = run?.submissions[uid];
      if (a['status'] == 'open') {
        final activeRun = _ensureRun(id, runNo);
        sub = activeRun.submissions[uid] ??= {
          'submission_id': w._id('sub'),
          'rev': 0,
          'status': 'in_progress',
          'started_at': w.now(),
          'submitted_at': null,
          'order_seed': seed,
          'auto_score': null,
          'manual_score': null,
          'total_score': null,
        };
      }
      final endsAt = _studentExamEndsAt(a, sub);
      final handedIn = sub != null && sub['status'] != 'in_progress';
      final review = exam['review'] as String? ?? 'full';
      if (review == 'score' && (handedIn || a['status'] != 'open')) base['items'] = <Object>[];
      base['my_submission'] = sub == null
          ? null
          : _studentSubmissionJson(sub, revealed: a['revealed'] == true && a['status'] == 'closed', review: review);
      if (a['status'] == 'open') {
        base['my_window'] = {'state': 'class', 'ends_at': endsAt, 'starts_at': null, 'extra_sec': null};
        base['my_ends_at'] = endsAt;
      }
      if (a['status'] == 'closed') base['results_pending'] = a['revealed'] != true;
    }
    return (200, base);
  }

  int? _studentExamEndsAt(DemoJson a, DemoJson? sub) {
    final exam = _normalizeExamSettings(a['exam']);
    if (exam['timing'] == 'personal') {
      final started = _asInt(sub?['started_at']);
      if (started == null) return null;
      final dur = _asInt(a['duration_sec']);
      final latest = _asInt(exam['latest_end_at']) ?? _asInt(a['ends_at']);
      final own = dur == null ? null : started + dur * 1000;
      if (own == null) return latest;
      return latest == null ? own : min(own, latest);
    }
    return _asInt(a['ends_at']);
  }

  static DemoJson _studentSubmissionJson(DemoJson sub, {required bool revealed, required String review}) => {
    'submission_id': sub['submission_id'],
    'rev': sub['rev'] ?? 0,
    'status': sub['status'],
    'started_at': sub['started_at'],
    'submitted_at': sub['submitted_at'],
    if (revealed)
      ...(review == 'score'
          ? {'total_score': sub['total_score']}
          : {'auto_score': sub['auto_score'], 'manual_score': sub['manual_score'], 'total_score': sub['total_score']}),
  };

  static int _orderSeed(String aid, int runNo, String uid) {
    final h = _hash32('$aid:$runNo:$uid') & 0x7fffffff;
    return h == 0 ? 1 : h;
  }

  // ── opening, live patch, closing, reset, schedule ─────────

  DemoJson _activitySummary(DemoJson a) {
    final id = a['id'] as String;
    final runNo = _asInt(a['run_no']) ?? 1;
    final run = _runOf(id, runNo);
    final showKey = w.student ? _showKeyForStudent(a) : a['revealed'] == true;
    final uid = _meId;
    final mine = [
      if (w.student && run != null)
        for (final ans in run.answers)
          if (ans['user_id'] == uid) {'item_id': ans['item_id'], 'rev': ans['rev'], if (ans['revoted'] == true) 'revoted': true},
    ];
    final respondents = _distinctRespondents(a, run);
    final out = <String, dynamic>{
      'activity_id': id,
      'run_no': runNo,
      'phase': a['status'],
      'title': a['title'],
      'kind': a['kind'],
      'answer_mode': a['answer_mode'] ?? 'individual',
      'anonymous': a['anonymous'] == true,
      'allow_revise': a['kind'] != 'exam' && a['allow_revise'] == true,
      'revealed': a['revealed'] == true,
      'show_names': a['show_names'] == true,
      'opened_at': a['opened_at'],
      'ends_at': a['ends_at'],
      'answered_count': respondents,
      'items': [
        for (final it in _asMaps(a['items'])) _serializeItem(it, a, staff: false, showKey: showKey, studentId: w.student ? uid : null),
      ],
      if (w.student && mine.isNotEmpty) 'mine': mine,
      ..._learningState(a),
    };
    if (a['kind'] == 'exam') {
      final exam = _normalizeExamSettings(a['exam']);
      final sub = run?.submissions[uid];
      final handedIn = sub != null && sub['status'] != 'in_progress';
      if (exam['timing'] == 'personal') {
        out['timing'] = 'personal';
        out['duration_sec'] = a['duration_sec'];
        out['latest_end_at'] = exam['latest_end_at'];
      }
      if (w.student) {
        final myEnd = _studentExamEndsAt(a, sub);
        out['my_window'] = {'state': 'class', 'ends_at': myEnd};
        out['my_ends_at'] = myEnd;
        out['review'] = exam['review'];
        out['handed_in'] = handedIn;
        if (exam['review'] == 'score' && handedIn) out['items'] = <Object>[];
      } else {
        out['submitted_count'] = run == null ? 0 : run.submissions.values.where((s) => s['status'] != 'in_progress').length;
      }
    }
    if (a['kind'] == 'peer') {
      out['peer'] = _peerLiveSnapshot(a);
    }
    return out;
  }

  DemoJson _peerLiveSnapshot(DemoJson a) {
    final peer = _asMap(a['peer']) ?? w._peerSettings();
    final cid = a['course_id'] as String;
    final groups = _groupsOf(cid);
    final id = a['id'] as String;
    final targets = w._workDesk._peerTargets[id] ?? const <DemoJson>[];
    final base = <String, dynamic>{'mode': peer['mode'] ?? 'inter', 'criteria': peer['criteria'] ?? const <Object>[], 'targets': targets};
    if (!w.student) {
      base['reviewer_count'] = _distinctRespondents(a, null);
    } else {
      DemoJson? myGroup;
      for (final g in groups) {
        final members = _asMaps(g['members']);
        if (members.any((m) => m['user_id'] == _meId)) {
          myGroup = {
            'group_id': g['id'],
            'group_name': g['name'],
            'user_ids': [for (final m in members) m['user_id']],
          };
          break;
        }
      }
      base['my_group'] = myGroup;
      base['reviewed'] = [
        for (final x in w._workDesk._peerReviews[id] ?? const <DemoJson>[])
          if (x['reviewer_id'] == _meId) x['target_key'],
      ];
    }
    return base;
  }

  int _distinctRespondents(DemoJson a, _ActivityRun? run) {
    if (a['kind'] == 'peer') return w._workDesk._peerReviewers(a['id'] as String)?.length ?? 0;
    if (run == null) return 0;
    if (a['kind'] == 'exam') return run.submissions.values.where((s) => s['status'] != 'in_progress').length;
    return {for (final r in run.answers) r['user_id']}.length;
  }

  DemoAnswer _openActivityRoute(String id, DemoJson body) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final cid = a['course_id'] as String;
    if (_checkActiveCourse(cid) case final err?) return err;
    final st = a['status'] as String?;
    if (st == 'open' || st == 'draft' || st == 'scheduled') return DemoWorld._refusal(409, 'live.errNotOpenable');
    return (200, _openActivity(a, body));
  }

  DemoJson _openActivity(DemoJson a, DemoJson body) {
    final id = a['id'] as String;
    final cid = a['course_id'] as String;
    _scheduleTimers.remove(id)?.cancel();
    final t = w.now();
    final runNo = _asInt(a['run_no']) ?? 1;
    final reopen = a['status'] == 'closed';
    final run = _ensureRun(id, runNo);
    run.cancelTimers();
    if (!reopen) {
      run.answers.clear();
      run.submissions.clear();
      run.drafts.clear();
      if (a['kind'] == 'peer') w._workDesk._startPeer(id);
    }
    run
      ..recorded = false
      ..discussionEndsAt = null
      ..heldAt = null;
    for (final r in run.answers) {
      r
        ..remove('first')
        ..remove('revoted');
    }
    final duration = body.containsKey('duration_sec') ? _asInt(body['duration_sec']) : _asInt(a['duration_sec']);
    if (body.containsKey('duration_sec')) a['duration_sec'] = duration;
    if (a['kind'] != 'exam' && body['allow_revise'] is bool) a['allow_revise'] = body['allow_revise'];
    if (a['kind'] == 'exam' && body.containsKey('latest_end_at')) {
      final exam = _normalizeExamSettings(a['exam']);
      if (exam['timing'] == 'personal') {
        exam['latest_end_at'] = _asInt(body['latest_end_at']);
        a['exam'] = exam;
      }
    }
    final endsAt = duration == null ? null : t + duration * 1000;
    a
      ..['status'] = 'open'
      ..['opened_at'] = t
      ..['ends_at'] = endsAt
      ..['closed_at'] = null
      ..['close_reason'] = null
      ..['scheduled_open_at'] = null
      ..['scheduled_close_at'] = null
      ..['revealed'] = false
      ..['show_names'] = false;

    final openedData = {..._activitySummary(a)}..remove('phase');
    w.push(cid, 'activity.opened', openedData);
    _armAutoClose(a, run);
    _startAnswering(a, run);
    return {..._staffActivityJson(a), 'activity_id': id, 'phase': 'open'};
  }

  void _armAutoClose(DemoJson a, _ActivityRun run) {
    run.autoClose?.cancel();
    final endsAt = _asInt(a['ends_at']);
    if (endsAt == null) return;
    final leftMs = endsAt - w.now();
    run.autoClose = Timer(Duration(milliseconds: max(1, leftMs)), () {
      if (a['status'] == 'open' && (_asInt(a['run_no']) ?? 1) == run.runNo) {
        _closeActivity(a, 'timer');
      }
    });
  }

  void _startAnswering(DemoJson a, _ActivityRun run) {
    final cid = a['course_id'] as String;
    final id = a['id'] as String;
    final roster = [...w.studentsOf(cid)];
    if (w.student) roster.removeWhere((s) => s['user_id'] == _meId);
    if (roster.isEmpty) return;
    roster.shuffle(w.random);
    final skip = roster.length > 5 ? 3 + w.random.nextInt(3) : (roster.length > 2 ? 1 : 0);
    final answering = roster.take(max(0, roster.length - skip)).toList();
    if (answering.isEmpty) return;
    final items = _asMaps(a['items']);
    final kind = a['kind'] as String? ?? 'question';
    if (kind == 'peer') return w._workDesk._classRates(id, a);
    final multiScoring = (_asMap(a['exam'])?['multi_scoring'] as String?) ?? 'all_or_nothing';
    var i = 0;
    run.answering?.cancel();
    run.answering = Timer.periodic(const Duration(milliseconds: 700), (timer) {
      if (a['status'] != 'open' || i >= answering.length || run.heldAt != null || run.discussionEndsAt != null) return timer.cancel();
      for (var n = 0; n < 1 + w.random.nextInt(2) && i < answering.length; n++) {
        final s = answering[i++];
        final uid = s['user_id'] as String;
        if (kind == 'exam') {
          if (run.submissions.containsKey(uid)) continue;
          final nowMs = w.now();
          final subId = w._id('sub');
          var auto = 0.0;
          var hasManual = false;
          for (final item in items) {
            final ans = _simulateAnswer(a, item, uid);
            final ok = _markAnswer(item, ans);
            final sc = _scoreExamAnswer(item, ans, multiScoring);
            if (sc == null && _isManualItem(item)) hasManual = true;
            auto += sc ?? 0;
            run.answers.add({
              'response_id': w._id('resp'),
              'item_id': item['id'],
              'answer': ans,
              'is_correct': ok,
              'submitted_at': nowMs,
              'rev': 1,
              'user_id': uid,
              'display_name': s['display_name'],
              'score': sc,
              'graded_by': null,
              'graded_at': null,
              'grade_rev': 0,
            });
          }
          final rounded = (auto * 100).round() / 100;
          run.submissions[uid] = {
            'submission_id': subId,
            'rev': 1,
            'status': hasManual ? 'submitted' : 'graded',
            'started_at': max(_asInt(a['opened_at']) ?? nowMs, nowMs - 15000),
            'submitted_at': nowMs,
            'order_seed': _orderSeed(id, run.runNo, uid),
            'auto_score': rounded,
            'manual_score': hasManual ? null : 0.0,
            'total_score': rounded,
          };
          if (!w.student) {
            final submitted = run.submissions.values.where((x) => x['status'] != 'in_progress').length;
            w.push(cid, 'exam.submitted', {'activity_id': id, 'run_no': run.runNo, 'submitted_count': submitted});
          }
          continue;
        }
        for (final item in items) {
          if (run.answers.any((r) => r['user_id'] == uid && r['item_id'] == item['id'])) continue;
          final ans = _simulateAnswer(a, item, uid);
          run.answers.add({
            'response_id': w._id('resp'),
            'item_id': item['id'],
            'answer': ans,
            'is_correct': _markAnswer(item, ans),
            'submitted_at': w.now(),
            'rev': 1,
            'user_id': uid,
            'display_name': s['display_name'],
            ..._besides(a, _markAnswer(item, ans)),
          });
        }
      }
      if (!w.student) _pushStats(a, run);
    });
  }

  // ── peer instruction: hold, discuss, vote again (SDD §22.49, §22.57) ──

  static const _confidence = ['sure', 'unsure', 'guess'];

  /// What a simulated student adds to the vote when the question asks for it.
  DemoJson _besides(DemoJson a, bool? correct) => {
    if (w._workDesk._asksConfidence(a)) 'confidence': _confidence[correct == true ? w.random.nextInt(10) ~/ 6 : w.random.nextInt(3)],
    if (w._workDesk._asksReason(a) && w.random.nextInt(3) > 0)
      'reason': correct == false
          ? w.t('我記得課本上好像是這樣寫的', 'I think the book put it this way')
          : [
              w.t('上課的例子就是這樣', 'It is the example from class'),
              w.t('用刪去法，其他都不符合定義', 'The others do not fit the definition'),
              w.t('定義裡直接提到了', 'The definition says so'),
            ][w.random.nextInt(3)],
  };

  /// The part of a live state that peer instruction adds.
  DemoJson _learningState(DemoJson a) {
    final run = _runOf(a['id'] as String);
    return {
      if (w._workDesk._asksConfidence(a)) 'confidence': true,
      if (w._workDesk._asksReason(a)) 'reason': true,
      if (run?.discussionEndsAt case final at?) 'two_round': {'discussion_ends_at': at},
      if (run?.heldAt != null) 'held': true,
    };
  }

  DemoJson _liveState(DemoJson a) => {
    'activity_id': a['id'],
    'run_no': _asInt(a['run_no']) ?? 1,
    'phase': a['status'],
    'opened_at': a['opened_at'],
    'ends_at': a['ends_at'],
    'allow_revise': a['kind'] != 'exam' && a['allow_revise'] == true,
    'revealed': a['revealed'] == true,
    'show_names': a['show_names'] == true,
    ..._learningState(a),
  };

  DemoJson _pushState(DemoJson a, [DemoJson more = const {}]) {
    final state = _liveState(a);
    w.push(a['course_id'] as String, 'activity.updated', {...state, ...more});
    return state;
  }

  /// Everyone's answer becomes the first vote; answering pauses for [seconds], and then the class votes again.
  DemoAnswer _startDiscussion(DemoJson a, int seconds) {
    if (a['status'] != 'open') return DemoWorld._refusal(409, 'live.errClosed');
    final run = _ensureRun(a['id'] as String, _asInt(a['run_no']) ?? 1);
    if (run.discussionEndsAt != null) return (200, _liveState(a));
    if (a['revealed'] == true) return DemoWorld._refusal(409, 'learning.errRevealed');
    run
      ..answering?.cancel()
      ..autoClose?.cancel()
      ..heldAt = null
      ..discussionEndsAt = w.now() + seconds * 1000;
    a['ends_at'] = null;
    for (final r in run.answers) {
      r
        ..['first'] = {
          for (final k in const ['answer', 'is_correct', 'confidence', 'reason']) k: ?_copyJson(r[k]),
        }
        ..['rev'] = (_asInt(r['rev']) ?? 1) + 1;
    }
    final state = _pushState(a, {'discussion_started': true});
    run.revote = Timer(Duration(seconds: seconds), () => _voteAgain(a, run));
    return (200, state);
  }

  DemoAnswer _endDiscussion(DemoJson a) {
    if (a['status'] != 'open') return DemoWorld._refusal(409, 'live.errClosed');
    final run = _ensureRun(a['id'] as String, _asInt(a['run_no']) ?? 1);
    final at = run.discussionEndsAt;
    if (at == null) return DemoWorld._refusal(409, 'learning.errNoDiscussion');
    if (w.now() >= at) return (200, _liveState(a));
    run.discussionEndsAt = w.now();
    final state = _pushState(a);
    _voteAgain(a, run);
    return (200, state);
  }

  /// Talking it over helps: most who were wrong change to the right answer, and nearly everyone votes again.
  void _voteAgain(DemoJson a, _ActivityRun run) {
    run.revote?.cancel();
    final item = _asMaps(a['items']).first;
    final again = [
      for (final r in run.answers)
        if (r['user_id'] != _meId && w.random.nextInt(12) > 0) r,
    ]..shuffle(w.random);
    run.revote = Timer.periodic(const Duration(milliseconds: 700), (timer) {
      if (a['status'] != 'open' || run.heldAt != null || again.isEmpty) return timer.cancel();
      for (var n = 0; n < 2 && again.isNotEmpty; n++) {
        final r = again.removeLast();
        if (r['is_correct'] == false && w.random.nextInt(10) < 7) {
          r['answer'] = {
            'options': [
              for (final o in _asMaps(item['options']))
                if (o['is_correct'] == true) o['id'],
            ],
          };
          r['is_correct'] = _markAnswer(item, _asMap(r['answer'])!);
        }
        r
          ..['revoted'] = true
          ..['submitted_at'] = w.now()
          ..['rev'] = (_asInt(r['rev']) ?? 1) + 1
          ..remove('reason')
          ..addAll(_besides(a, r['is_correct'] as bool?));
      }
      if (!w.student) _pushStats(a, run);
    });
  }

  /// Stops taking answers without ending the question.
  DemoAnswer _hold(DemoJson a) {
    final run = _ensureRun(a['id'] as String, _asInt(a['run_no']) ?? 1);
    if (run.heldAt != null) return (200, _liveState(a));
    if (a['revealed'] == true) return DemoWorld._refusal(409, 'learning.errRevealed');
    if (run.discussionEndsAt case final at? when w.now() < at) return DemoWorld._refusal(409, 'live.errDiscussing');
    run
      ..heldAt = w.now()
      ..answering?.cancel()
      ..autoClose?.cancel()
      ..revote?.cancel();
    a['ends_at'] = null;
    return (200, _pushState(a));
  }

  // ── grading by hand and corrections ───────────────────────

  /// A paper's totals from its answers: marked by the key, and by hand.
  void _retotal(DemoJson a, _ActivityRun run, String uid) {
    final sub = run.submissions[uid];
    if (sub == null) return;
    final mine = {
      for (final r in run.answers)
        if (r['user_id'] == uid) r['item_id']: r,
    };
    var auto = 0.0, manual = 0.0;
    var byHand = false, waiting = false;
    for (final item in _asMaps(a['items'])) {
      final r = mine[item['id']];
      if (r == null) {
        if (run.fullCredit.contains(item['id'])) auto += _asDouble(item['points']) ?? 0;
      } else if (r['graded_at'] != null) {
        byHand = true;
        manual += _asDouble(r['score']) ?? 0;
      } else {
        final score = _asDouble(r['score']);
        auto += score ?? 0;
        waiting = waiting || (score == null && _isManualItem(item));
      }
    }
    sub
      ..['auto_score'] = _r2(auto)
      ..['manual_score'] = byHand || !waiting ? _r2(manual) : null
      ..['total_score'] = _r2(auto + manual)
      ..['status'] = waiting ? 'submitted' : 'graded';
  }

  (DemoJson, _ActivityRun, DemoJson)? _findResponse(String rid) {
    for (final a in w._activities.values) {
      if (a['kind'] != 'exam' || a['status'] != 'closed') continue;
      final run = _ensureRun(a['id'] as String, _asInt(a['run_no']) ?? 1);
      for (final r in run.answers) {
        if (r['response_id'] == rid) return (a, run, r);
      }
    }
    return null;
  }

  DemoAnswer _gradeResponse(String rid, DemoJson body) {
    final found = _findResponse(rid);
    if (found == null) return DemoWorld._missing;
    final (a, run, r) = found;
    if ((_asInt(body['rev']) ?? 0) != (_asInt(r['grade_rev']) ?? 0)) return DemoWorld._conflict;
    final score = _asDouble(body['score']);
    r
      ..['score'] = score
      ..['graded_by'] = score == null ? null : _meId
      ..['graded_at'] = score == null ? null : w.now()
      ..['grade_rev'] = (_asInt(r['grade_rev']) ?? 0) + 1;
    _retotal(a, run, r['user_id'] as String);
    return (
      200,
      {
        for (final k in const ['response_id', 'score', 'graded_by', 'graded_at', 'grade_rev']) k: r[k],
      },
    );
  }

  DemoAnswer _gradeMany(String id, DemoJson body) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    if (a['kind'] != 'exam') return DemoWorld._refusal(409, 'exam.errNotExam');
    if (a['status'] != 'closed') return DemoWorld._refusal(409, 'live.errNotClosed');
    final results = <Object?>[];
    final conflicts = <DemoJson>[];
    for (final g in _asMaps(body['grades'])) {
      final rid = '${g['response_id']}';
      final (status, answer) = _gradeResponse(rid, g);
      if (status == 200) {
        results.add(answer);
      } else if (_findResponse(rid) case (_, _, final r)?) {
        conflicts.add({'response_id': rid, 'current_rev': r['grade_rev'] ?? 0});
      }
    }
    return (200, {'updated': results.length, 'results': results, 'conflicts': conflicts});
  }

  /// Works out a correction of one item for every paper, and writes it down when [apply] is set.
  ({List<DemoJson> students, List<DemoJson> changes, Map<String, int> counts, bool sameKey}) _correct(
    DemoJson a,
    DemoJson item,
    DemoJson change,
    Set<String> override, {
    bool apply = false,
  }) {
    final run = _ensureRun(a['id'] as String, _asInt(a['run_no']) ?? 1);
    final itemId = item['id'] as String;
    final full = change['op'] == 'full_credit';
    final adds = change['op'] == 'add_accepted';
    final next = _copyJson(item)! as DemoJson;
    if (change['option_ids'] is List) {
      final wanted = _asStrings(change['option_ids']).toSet();
      for (final o in next['options'] as List<dynamic>) {
        final option = o as DemoJson;
        option['is_correct'] = wanted.contains(option['id']) || (adds && option['is_correct'] == true);
      }
    }
    if (change['correct_text'] is String) {
      next['correct_text'] = _normalizeTextKey([if (adds) item['correct_text'] ?? '', change['correct_text']].join('\n'));
    }
    if (_asMap(change['hotspot']) case final h?) {
      final old = _asMap(item['hotspot']) ?? const {};
      next['hotspot'] = {
        ...old,
        ...h,
        'regions': [if (adds) ..._asMaps(old['regions']), ..._asMaps(h['regions'])],
      };
    }
    if (_asMap(change['numeric']) case final n? when !adds) next['numeric'] = {...?_asMap(item['numeric']), ...n};
    final judge = _asMap(change['numeric']) == null
        ? next
        : {
            ...next,
            'numeric': {...?_asMap(item['numeric']), ...?_asMap(change['numeric'])},
          };
    final multi = (_asMap(a['exam'])?['multi_scoring'] as String?) ?? 'all_or_nothing';
    final had = run.fullCredit.contains(itemId);
    final sameKey = had == full && jsonEncode(judge) == jsonEncode(item);
    final points = _asDouble(item['points']) ?? 0;
    final counts = {
      for (final k in const ['papers', 'answered', 'blank', 'changed', 'up', 'down', 'marks_changed', 'manual_kept', 'manual_replaced'])
        k: 0,
    };
    void count(String k) => counts[k] = counts[k]! + 1;
    final students = <DemoJson>[];
    final changes = <DemoJson>[];
    for (final s in [...w.studentsOf(a['course_id'] as String)]..sort(_seatCmp)) {
      final uid = s['user_id'] as String;
      final sub = run.submissions[uid];
      if (sub == null || sub['status'] == 'in_progress') continue;
      final r = run.answers.where((x) => x['user_id'] == uid && x['item_id'] == itemId).firstOrNull;
      count('papers');
      double? before, after;
      DemoJson? manual;
      var replaced = false, marked = false;
      if (r == null) {
        count('blank');
        before = had ? points : null;
        after = full ? points : null;
      } else {
        count('answered');
        before = _asDouble(r['score']);
        final answer = _asMap(r['answer']) ?? const <String, dynamic>{};
        final right = (adds && r['is_correct'] == true) || _markAnswer(judge, answer) == true;
        final auto = full || right ? points : _scoreExamAnswer(judge, answer, multi);
        final graded = r['graded_at'] != null;
        if (graded && auto != null && auto != before) {
          replaced = override.contains(r['response_id']);
          count(replaced ? 'manual_replaced' : 'manual_kept');
          manual = {'response_id': r['response_id'], 'score': before, 'corrected': auto, 'replace': replaced};
        }
        final keep = graded && !replaced;
        after = keep ? before : auto;
        // Points for everyone change the score only: whether the answer was right stays what it was.
        final mark = keep || full || !_itemHasKey(judge) ? r['is_correct'] : right;
        marked = mark != r['is_correct'];
        if (marked) count('marks_changed');
        if (apply && !keep) {
          r
            ..['is_correct'] = mark
            ..['score'] = after
            ..['graded_by'] = null
            ..['graded_at'] = null
            ..['grade_rev'] = (_asInt(r['grade_rev']) ?? 0) + 1;
        }
      }
      final delta = _r2((after ?? 0) - (before ?? 0));
      if (delta != 0) {
        count('changed');
        count(delta > 0 ? 'up' : 'down');
      }
      final total = _asDouble(sub['total_score']) ?? 0;
      final row = {
        ...w._who(s),
        'answered': r != null,
        'item_before': before,
        'item_after': after,
        'total_before': total,
        'total_after': _r2(total + delta),
      };
      if (delta != 0 || manual != null) students.add({...row, 'manual': ?manual});
      if (before != after || marked || replaced) changes.add({...row, 'replaced_manual': replaced ? before : null});
    }
    if (apply) {
      full ? run.fullCredit.add(itemId) : run.fullCredit.remove(itemId);
      item.addAll(next);
      a['rev'] = (_asInt(a['rev']) ?? 0) + 1;
      for (final uid in run.submissions.keys) {
        _retotal(a, run, uid);
      }
    }
    return (students: students, changes: changes, counts: counts, sameKey: sameKey);
  }

  DemoJson _simulateAnswer(DemoJson a, DemoJson item, String uid) {
    final type = item['type'] as String? ?? 'single';
    switch (type) {
      case 'single':
        final opts = _asMaps(item['options']);
        if (opts.isEmpty) return {'options': <String>[]};
        if (item['allow_other'] == true && w.random.nextInt(8) == 0) {
          return {'options': <String>[], 'other': w.t('其他想法', 'Another idea')};
        }
        final keys = {
          for (final o in opts)
            if (o['is_correct'] == true) o['id'] as String,
        };
        final weights = [for (final o in opts) keys.contains(o['id']) ? 7 : 1 + w.random.nextInt(2)];
        final total = weights.fold<int>(0, (sum, x) => sum + x);
        var pick = w.random.nextInt(total);
        var k = 0;
        while (pick >= weights[k]) {
          pick -= weights[k++];
        }
        return {
          'options': [opts[k]['id'] as String],
        };
      case 'multi':
        final opts = _asMaps(item['options']);
        if (opts.isEmpty) return {'options': <String>[]};
        final correct = [
          for (final o in opts)
            if (o['is_correct'] == true) o['id'] as String,
        ];
        if (correct.isEmpty) {
          final shuffled = [...opts]..shuffle(w.random);
          return {
            'options': [for (final o in shuffled.take(1 + w.random.nextInt(min(2, opts.length)))) o['id'] as String],
          };
        }
        if (w.random.nextInt(10) < 6) return {'options': correct};
        final chosen = {...correct};
        if (chosen.length > 1 && w.random.nextBool()) {
          chosen.remove(chosen.last);
        } else {
          final wrong = [
            for (final o in opts)
              if (o['is_correct'] != true) o['id'] as String,
          ];
          if (wrong.isNotEmpty) chosen.add(wrong[w.random.nextInt(wrong.length)]);
        }
        return {'options': chosen.toList()};
      case 'text':
        if (item['require_image'] == true) return {'file_id': 'demo-img', 'note': w.t('課堂筆記截圖', 'Class notes photo')};
        final key = _asStr(item['correct_text']);
        if (key != null && key.isNotEmpty) {
          final accepted = key.split('\n').where((l) => l.trim().isNotEmpty).toList();
          if (accepted.isNotEmpty && w.random.nextInt(10) < 7) {
            return {'text': accepted[w.random.nextInt(accepted.length)]};
          }
          return {'text': w.t('不確定', 'Not sure')};
        }
        final samples = [
          w.t('Uniqlo，讓人想到平價又耐穿。', 'Uniqlo: affordable clothes that last.'),
          w.t('IKEA，設計感與價格兼具。', 'IKEA: design and value together.'),
          w.t('星巴克，強調第三空間體驗。', 'Starbucks: the third-place experience.'),
          w.t('全聯，口號簡明好記。', 'PX Mart: a clear, memorable slogan.'),
        ];
        return {'text': samples[w.random.nextInt(samples.length)]};
      case 'image':
        return {'file_id': 'demo-img', 'note': w.t('手寫作答', 'Handwritten answer')};
      case 'hotspot':
        final spec = _asMap(item['hotspot']);
        final regions = spec == null ? const <DemoJson>[] : _asMaps(spec['regions']);
        if (regions.isNotEmpty && w.random.nextInt(10) < 7) {
          final reg = regions[w.random.nextInt(regions.length)];
          final cx = reg['shape'] == 'rect'
              ? (_asDouble(reg['x']) ?? 0.4) + (_asDouble(reg['w']) ?? 0.2) * (0.2 + w.random.nextDouble() * 0.6)
              : (_asDouble(reg['x']) ?? 0.5) + (w.random.nextDouble() - 0.5) * (_asDouble(reg['r']) ?? 0.08);
          final cy = reg['shape'] == 'rect'
              ? (_asDouble(reg['y']) ?? 0.4) + (_asDouble(reg['h']) ?? 0.2) * (0.2 + w.random.nextDouble() * 0.6)
              : (_asDouble(reg['y']) ?? 0.5) + (w.random.nextDouble() - 0.5) * (_asDouble(reg['r']) ?? 0.08);
          return {
            'point': {'x': _r4(cx.clamp(0.02, 0.98)), 'y': _r4(cy.clamp(0.02, 0.98))},
          };
        }
        return {
          'point': {'x': _r4(0.1 + w.random.nextDouble() * 0.8), 'y': _r4(0.1 + w.random.nextDouble() * 0.8)},
        };
      case 'numeric':
        final spec = _asMap(item['numeric']);
        if (spec == null) return {'number': 0};
        final seed = '${a['id']}:${a['run_no'] ?? 1}:u:$uid:${item['id']}';
        final vals = _drawValues(spec, seed);
        final exp = _expectedAnswer(spec, vals) ?? 0.0;
        final right = w.random.nextInt(10) < 7;
        final numVal = right ? exp : (exp == 0 ? 5.0 : _r2(exp * 1.15));
        return {'number': numVal, 'vars': vals};
      case 'ordering':
        final spec = _asMap(item['ordering']);
        final steps = spec == null ? const <DemoJson>[] : _asMaps(spec['steps']);
        final ids = [for (final st in steps) st['id'] as String];
        if (ids.length >= 2) {
          final roll = w.random.nextInt(10);
          if (roll >= 5) {
            final at = w.random.nextInt(ids.length - 1);
            final tmp = ids[at];
            ids[at] = ids[at + 1];
            ids[at + 1] = tmp;
          }
          if (roll >= 8 && ids.length >= 3) {
            final tmp = ids[0];
            ids[0] = ids[ids.length - 1];
            ids[ids.length - 1] = tmp;
          }
        }
        return {'order': ids, if (ids.isNotEmpty && w.random.nextInt(4) == 0) 'unsure': ids[w.random.nextInt(ids.length)]};
      default:
        return {'text': ''};
    }
  }

  static double _r2(double v) => (v * 100).round() / 100;
  static double _r4(double v) => (v * 10000).round() / 10000;

  static bool _isManualItem(DemoJson item) {
    final type = item['type'] as String? ?? 'single';
    return type == 'text' || type == 'image';
  }

  static bool _itemHasKey(DemoJson item) {
    final type = item['type'] as String? ?? 'single';
    if (type == 'single' || type == 'multi') return _asMaps(item['options']).any((o) => o['is_correct'] == true);
    if (type == 'text') return item['require_image'] != true && _filled(item['correct_text']) != null;
    if (type == 'hotspot') return _asMaps(_asMap(item['hotspot'])?['regions']).isNotEmpty;
    if (type == 'numeric') return item['numeric'] is Map;
    if (type == 'ordering') return _asMaps(_asMap(item['ordering'])?['steps']).length >= 2;
    return false;
  }

  static bool? _markAnswer(DemoJson item, DemoJson answer) {
    final type = item['type'] as String? ?? 'single';
    if (type == 'single' || type == 'multi') {
      final opts = _asMaps(item['options']);
      final keys = {
        for (final o in opts)
          if (o['is_correct'] == true) o['id'] as String,
      };
      if (keys.isEmpty) return null;
      if (answer['other'] is String) return false;
      final picked = _asStrings(answer['options']).toSet();
      if (type == 'single') return picked.length == 1 && keys.contains(picked.first);
      return picked.length == keys.length && picked.containsAll(keys);
    }
    if (type == 'text') {
      final key = _asStr(item['correct_text']);
      if (item['require_image'] == true || key == null || key.isEmpty) return null;
      final text = _asStr(answer['text']);
      return text != null && _matchTextKey(key, text);
    }
    if (type == 'hotspot') {
      final spec = _asMap(item['hotspot']);
      if (spec == null) return null;
      final regions = _asMaps(spec['regions']);
      if (regions.isEmpty) return null;
      final pt = _asMap(answer['point']);
      final px = _asDouble(pt?['x']), py = _asDouble(pt?['y']);
      if (px == null || py == null) return false;
      final aspect = _asDouble(spec['aspect']) ?? 1.0;
      final tol = _asDouble(spec['tolerance']) ?? 0.0;
      return regions.any((r) => _hitsRegion(r, px, py, aspect, tol));
    }
    if (type == 'numeric') {
      final spec = _asMap(item['numeric']);
      final n = _asDouble(answer['number']);
      final rawVars = _asMap(answer['vars']);
      if (spec == null || n == null || rawVars == null) return false;
      final vars = {
        for (final e in rawVars.entries)
          if (e.value is num) e.key: e.value as num,
      };
      final exp = _expectedAnswer(spec, vars);
      if (exp == null) return false;
      return _isWithin(n, exp, _asMap(spec['tolerance']) ?? const {'mode': 'rel', 'value': 0.01});
    }
    if (type == 'ordering') {
      final spec = _asMap(item['ordering']);
      final steps = spec == null ? const <DemoJson>[] : _asMaps(spec['steps']);
      if (steps.length < 2) return null;
      final order = _asStrings(answer['order']);
      if (order.length != steps.length) return false;
      final inter = [
        for (final n in (spec!['interchangeable'] is List ? spec['interchangeable'] as List<dynamic> : const <dynamic>[]))
          if (n is num) n.toInt(),
      ];
      final ranks = _orderingRanks(steps.length, inter);
      final rankById = {for (var i = 0; i < steps.length; i++) steps[i]['id'] as String: ranks[i]};
      if (order.toSet().length != steps.length || order.any((id) => !rankById.containsKey(id))) return false;
      for (var i = 1; i < order.length; i++) {
        if (rankById[order[i - 1]]! > rankById[order[i]]!) return false;
      }
      return true;
    }
    return null;
  }

  static double? _scoreExamAnswer(DemoJson item, DemoJson answer, String multiScoring) {
    final pts = _asDouble(item['points']);
    if (pts == null) return null;
    final type = item['type'] as String? ?? 'single';
    if (type == 'multi' && multiScoring == 'per_option') {
      final opts = _asMaps(item['options']);
      if (opts.isEmpty) return 0;
      final keys = {
        for (final o in opts)
          if (o['is_correct'] == true) o['id'] as String,
      };
      final picked = _asStrings(answer['options']).toSet();
      final right = opts.where((o) => keys.contains(o['id']) == picked.contains(o['id'])).length;
      return _r2(pts * right / opts.length);
    }
    final ok = _markAnswer(item, answer);
    if (ok == null) return null;
    return ok ? pts : 0.0;
  }

  static bool _hitsRegion(DemoJson reg, double px, double py, double aspect, double tol) {
    final pyA = py * aspect;
    final slack = tol + 1e-9;
    if (reg['shape'] == 'circle') {
      final rx = _asDouble(reg['x']) ?? 0;
      final ry = _asDouble(reg['y']) ?? 0;
      final rr = _asDouble(reg['r']) ?? 0;
      final dx = px - rx, dy = pyA - ry * aspect;
      return sqrt(dx * dx + dy * dy) <= rr + slack;
    }
    final rx = _asDouble(reg['x']) ?? 0;
    final ry = _asDouble(reg['y']) ?? 0;
    final rw = _asDouble(reg['w']) ?? 0;
    final rh = _asDouble(reg['h']) ?? 0;
    final dx = max(max(rx - px, 0.0), px - (rx + rw));
    final dy = max(max(ry * aspect - pyA, 0.0), pyA - (ry + rh) * aspect);
    return sqrt(dx * dx + dy * dy) <= slack;
  }

  DemoAnswer _patchActivityLive(String id, DemoJson body) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final st = a['status'] as String?;
    if (st != 'open' && st != 'closed') return DemoWorld._refusal(409, 'live.errClosed');
    if (st == 'closed' && (body['extend_sec'] != null || (body['allow_revise'] != null && a['kind'] != 'exam'))) {
      return DemoWorld._refusal(409, 'live.errClosed');
    }
    final runNo = _asInt(a['run_no']) ?? 1;
    final run = _runOf(id, runNo);

    if (body['correct'] is List) {
      final rawItems = a['items'] as List<dynamic>? ?? const [];
      final first = rawItems.isNotEmpty && rawItems.first is Map<String, dynamic> ? rawItems.first as Map<String, dynamic> : null;
      if (a['kind'] != 'quick' || first == null || (first['type'] != 'single' && first['type'] != 'multi')) {
        return DemoWorld._refusal(409, 'live.errKindMismatch');
      }
      final labels = _asStrings(body['correct']).toSet();
      if (first['type'] == 'single' && labels.length > 1) {
        return DemoWorld._refusal(400, 'common.errValidation', {'correct': 'activities.validation.singleOneCorrect'});
      }
      // Mutate the stored option maps in place, then re-mark existing answers.
      for (final rawOpt in first['options'] as List<dynamic>? ?? const []) {
        if (rawOpt is Map<String, dynamic>) rawOpt['is_correct'] = labels.contains(rawOpt['label']);
      }
      if (run != null) {
        for (final ans in run.answers) {
          if (ans['item_id'] == first['id']) ans['is_correct'] = _markAnswer(first, _asMap(ans['answer']) ?? const {});
        }
      }
    }

    if (body['revealed'] is bool) a['revealed'] = body['revealed'];
    if (body['show_names'] is bool) a['show_names'] = body['show_names'];
    if (a['kind'] != 'exam' && body['allow_revise'] is bool) a['allow_revise'] = body['allow_revise'];
    final extend = _asInt(body['extend_sec']);
    if (extend != null && a['ends_at'] is int) {
      final nextEnd = (a['ends_at'] as int) + extend * 1000;
      final openedAt = _asInt(a['opened_at']) ?? w.now();
      if (nextEnd - openedAt > 3 * DemoWorld._hour) return DemoWorld._refusal(422, 'live.errExtendBeyondCap');
      a['ends_at'] = nextEnd;
      if (run != null) _armAutoClose(a, run);
    }

    final showKey = w.student ? _showKeyForStudent(a) : a['revealed'] == true;
    final data = <String, dynamic>{
      ..._liveState(a),
      'items': [
        for (final it in _asMaps(a['items'])) _serializeItem(it, a, staff: false, showKey: showKey, studentId: w.student ? _meId : null),
      ],
      if (w.student && showKey && run != null) 'my_correct': _myMarks(run, _meId),
    };
    if (st == 'open') {
      w.push(a['course_id'] as String, 'activity.updated', data);
      if (run != null && a['kind'] != 'peer') _pushStats(a, run);
    }
    return (200, data);
  }

  Map<String, bool?> _myMarks(_ActivityRun run, String uid) => {
    for (final ans in run.answers)
      if (ans['user_id'] == uid) ans['item_id'] as String: ans['is_correct'] as bool?,
  };

  DemoAnswer _closeActivityRoute(String id) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final st = a['status'] as String?;
    if (st == 'closed') return (200, {'status': 'closed', 'closed_at': a['closed_at']});
    if (st != 'open') return DemoWorld._refusal(409, 'live.errClosed');
    return (200, _closeActivity(a, 'manual'));
  }

  DemoJson _closeActivity(DemoJson a, String reason) {
    final id = a['id'] as String;
    final cid = a['course_id'] as String;
    final runNo = _asInt(a['run_no']) ?? 1;
    final run = _ensureRun(id, runNo);
    run.answering?.cancel();
    run.autoClose?.cancel();
    run.studentClose?.cancel();
    run.revote?.cancel();
    final t = w.now();

    // Turn any unsubmitted exam drafts into submissions on close.
    if (a['kind'] == 'exam') {
      for (final entry in run.drafts.entries.toList()) {
        final sub = run.submissions[entry.key];
        if (sub == null || sub['status'] == 'in_progress') {
          _commitExamSubmission(a, run, entry.key, entry.value.answers, t);
        }
      }
      run.drafts.clear();
    }

    final respondents = _distinctRespondents(a, run);
    final respCount = a['kind'] == 'peer' ? respondents : run.answers.length;
    a
      ..['status'] = 'closed'
      ..['closed_at'] = t
      ..['close_reason'] = reason
      ..['response_count'] = respCount
      ..['submission_count'] = respondents;

    w.push(cid, 'activity.closed', {'activity_id': id, 'run_no': runNo, 'closed_at': t, 'reason': reason});
    run.settle?.cancel();
    run.settle = Timer(const Duration(milliseconds: 900), () {
      if (a['kind'] != 'peer') _pushStats(a, run, diagnose: true);
      final showKey = !w.student || _showKeyForStudent(a);
      w.push(cid, 'activity.settled', {
        'activity_id': id,
        'run_no': runNo,
        'response_count': respCount,
        'revealed': a['revealed'] == true,
        'items': [
          for (final it in _asMaps(a['items'])) _serializeItem(it, a, staff: false, showKey: showKey, studentId: w.student ? _meId : null),
        ],
        if (a['kind'] != 'peer' && (!w.student || showKey)) 'stats': _computeStats(a, run.answers, students: true, diagnose: true),
        if (w.student && showKey) 'my_correct': _myMarks(run, _meId),
      });
    });
    return {'status': 'closing', 'closed_at': t};
  }

  DemoAnswer _resetActivity(String id) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final cid = a['course_id'] as String;
    if (_checkActiveCourse(cid) case final err?) return err;
    if (a['status'] == 'open') return DemoWorld._refusal(409, 'live.errStillOpen');
    if (a['status'] != 'closed') return DemoWorld._refusal(409, 'live.errNotClosed');
    _ensureRun(id, _asInt(a['run_no']) ?? 1);
    final nextRun = (_asInt(a['run_no']) ?? 1) + 1;
    a
      ..['status'] = 'ready'
      ..['run_no'] = nextRun
      ..['revealed'] = false
      ..['show_names'] = false
      ..['opened_at'] = null
      ..['ends_at'] = null
      ..['closed_at'] = null
      ..['close_reason'] = null
      ..['response_count'] = null
      ..['submission_count'] = null;
    w.push(cid, 'activity.reset', {'activity_id': id, 'run_no': nextRun});
    return (200, _staffActivityJson(a));
  }

  DemoAnswer _scheduleActivity(String id, DemoJson body) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final cid = a['course_id'] as String;
    if (_checkActiveCourse(cid) case final err?) return err;
    if (a['status'] != 'ready' && a['status'] != 'scheduled') return DemoWorld._refusal(409, 'live.errNotSchedulable');
    final openAt = _asInt(body['open_at']);
    final closeAt = _asInt(body['close_at']);
    final t = w.now();
    if (openAt == null || openAt <= t) {
      return DemoWorld._refusal(400, 'common.errValidation', {'open_at': 'live.validation.openAtPast'});
    }
    if (closeAt != null && (closeAt <= openAt || closeAt - openAt > 3 * DemoWorld._hour)) {
      return DemoWorld._refusal(400, 'common.errValidation', {'close_at': 'live.validation.closeAtRange'});
    }
    a
      ..['status'] = 'scheduled'
      ..['scheduled_open_at'] = openAt
      ..['scheduled_close_at'] = closeAt;
    _scheduleTimers.remove(id)?.cancel();
    _scheduleTimers[id] = Timer(Duration(milliseconds: max(1, openAt - t)), () {
      _scheduleTimers.remove(id);
      if (w._activities[id] == null || a['status'] != 'scheduled') return;
      final dur = closeAt == null ? _asInt(a['duration_sec']) : max(1, (closeAt - w.now()) ~/ 1000);
      _openActivity(a, {'duration_sec': ?dur});
    });
    return (200, {'activity_id': id, 'status': 'scheduled', 'scheduled_open_at': openAt, 'scheduled_close_at': closeAt});
  }

  DemoAnswer _unscheduleActivity(String id) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    if (a['status'] == 'ready') return (200, {'activity_id': id, 'status': 'ready', 'scheduled_open_at': null, 'scheduled_close_at': null});
    if (a['status'] != 'scheduled') return DemoWorld._refusal(409, 'live.errNotSchedulable');
    _scheduleTimers.remove(id)?.cancel();
    a
      ..['status'] = 'ready'
      ..['scheduled_open_at'] = null
      ..['scheduled_close_at'] = null;
    return (200, {'activity_id': id, 'status': 'ready', 'scheduled_open_at': null, 'scheduled_close_at': null});
  }

  DemoAnswer _keepImages(String id) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final closedAt = _asInt(a['closed_at']);
    if (a['status'] != 'closed' || closedAt == null) return DemoWorld._refusal(409, 'live.errNotClosed');
    const retain = 365 * DemoWorld._day;
    const maxKeep = 730 * DemoWorld._day;
    final current = max(closedAt + retain, _asInt(a['images_expire_at']) ?? 0);
    if (current <= w.now()) return DemoWorld._refusal(409, 'live.errImagesExpired');
    final next = min(current + retain, closedAt + maxKeep);
    if (next <= current) return DemoWorld._refusal(409, 'live.errImagesKeepMax');
    a['images_expire_at'] = next;
    return (200, {'images_expire_at': next, 'images_expired': false});
  }

  DemoAnswer _setMisconceptions(String id, DemoJson body) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final cid = a['course_id'] as String;
    if (_checkActiveCourse(cid) case final err?) return err;
    final rev = _asInt(body['rev']);
    if (rev != null && rev != a['rev']) return DemoWorld._conflict;
    final byId = <String, DemoJson>{};
    for (final it in _asMaps(a['items'])) {
      for (final o in _asMaps(it['options'])) {
        byId[o['id'] as String] = o;
      }
    }
    final updates = _asMaps(body['options']);
    for (final u in updates) {
      if (!byId.containsKey(u['option_id'])) return DemoWorld._missing;
    }
    for (final u in updates) {
      byId[u['option_id'] as String]!['misconception'] = _filled(u['misconception']);
    }
    // Persist updated options onto stored items.
    final items = a['items'] as List<dynamic>? ?? const [];
    for (final rawItem in items) {
      final it = rawItem as Map<String, dynamic>;
      final opts = it['options'] as List<dynamic>? ?? const [];
      for (var k = 0; k < opts.length; k++) {
        final o = opts[k] as Map<String, dynamic>;
        final updated = byId[o['id'] as String];
        if (updated != null) o['misconception'] = updated['misconception'];
      }
    }
    a['rev'] = (_asInt(a['rev']) ?? 0) + 1;
    return (200, _staffActivityJson(a));
  }

  DemoAnswer _numericPreview(String cid, DemoJson body) {
    if (!w.courses.containsKey(cid)) return DemoWorld._missing;
    final prompt = _asStr(body['prompt']) ?? '';
    final spec = _asMap(body['numeric']);
    if (spec == null) return DemoWorld._refusal(400, 'common.errValidation', {'numeric': 'activities.validation.numericRequired'});
    final samples = <DemoJson>[];
    for (var i = 0; i < 3; i++) {
      final vals = _drawValues(spec, 'preview:${w.random.nextInt(1 << 30)}:$i');
      final ans = _expectedAnswer(spec, vals);
      if (ans == null) return DemoWorld._refusal(400, 'common.errValidation', {'formula': 'activities.validation.numericFormula'});
      samples.add({'values': vals, 'prompt': _fillPrompt(prompt, spec, vals), 'answer': ans});
    }
    return (200, {'samples': samples});
  }

  DemoAnswer _setCorrectText(String aid, String itemId, DemoJson body) {
    final a = w._activities[aid];
    if (a == null) return DemoWorld._missing;
    if (a['kind'] != 'exam') return DemoWorld._refusal(409, 'exam.errNotExam');
    if (a['status'] == 'open') return DemoWorld._refusal(409, 'exam.errKeyWhileOpen');
    final rev = _asInt(body['rev']);
    if (rev != null && rev != a['rev']) return DemoWorld._conflict;
    final items = a['items'] as List<dynamic>? ?? const [];
    DemoJson? target;
    for (final raw in items) {
      final it = raw as Map<String, dynamic>;
      if (it['id'] == itemId) {
        target = it;
        break;
      }
    }
    if (target == null) return DemoWorld._missing;
    if (target['type'] != 'text' || target['require_image'] == true) {
      return DemoWorld._refusal(400, 'common.errValidation', {'correct_text': 'exam.validation.keyTextOnly'});
    }
    final key = _normalizeTextKey(body['correct_text']);
    target['correct_text'] = key;
    a['rev'] = (_asInt(a['rev']) ?? 0) + 1;

    var regraded = 0;
    var keptManual = 0;
    if (a['status'] == 'closed') {
      final runNo = _asInt(a['run_no']) ?? 1;
      final run = _ensureRun(aid, runNo);
      if (run.answers.isNotEmpty) {
        final multi = (_asMap(a['exam'])?['multi_scoring'] as String?) ?? 'all_or_nothing';
        final touchedUsers = <String>{};
        for (final r in run.answers) {
          if (r['item_id'] != itemId) continue;
          if (r['graded_at'] != null) {
            keptManual++;
            r['grade_rev'] = (_asInt(r['grade_rev']) ?? 0) + 1;
            continue;
          }
          final ans = _asMap(r['answer']) ?? const {};
          r
            ..['is_correct'] = _markAnswer(target, ans)
            ..['score'] = _scoreExamAnswer(target, ans, multi)
            ..['grade_rev'] = (_asInt(r['grade_rev']) ?? 0) + 1;
          if (r['user_id'] is String) touchedUsers.add(r['user_id'] as String);
          regraded++;
        }
        // Recompute totals for affected submissions so exam-stats matches the new key.
        for (final uid in touchedUsers) {
          _retotal(a, run, uid);
        }
      }
    }
    return (200, {'activity': _staffActivityJson(a), 'regraded': regraded, 'kept_manual': keptManual});
  }

  /// Hydrates every recorded response & submission of the recorded exam so rescoring one item preserves all others.
  void _hydrateRecordedExam(DemoJson a, _ActivityRun run) {
    final seen = <String>{
      for (final r in run.answers)
        if (r['response_id'] is String) r['response_id'] as String,
    };
    void addRows(Object? body) {
      for (final r in DemoWorld._rows(body)) {
        final rid = r['response_id'] as String?;
        if (rid != null && seen.add(rid)) run.answers.add(r);
      }
    }

    addRows(w.recorded('/activities/${DemoBackend.examId}/responses'));
    for (final it in _asMaps(a['items'])) {
      addRows(w.recorded('/activities/${DemoBackend.examId}/responses?item=${it['id']}'));
    }
    for (final s in w.studentsOf(a['course_id'] as String)) {
      addRows(w.recorded('/activities/${DemoBackend.examId}/responses?user=${s['user_id']}'));
    }
    final stats = w.recorded('/activities/${DemoBackend.examId}/exam-stats');
    for (final s in DemoWorld._rows(stats, 'students')) {
      final uid = s['user_id'] as String?;
      if (uid != null && s['submission_id'] != null) {
        run.submissions.putIfAbsent(
          uid,
          () => {
            'submission_id': s['submission_id'],
            'rev': 1,
            'status': s['status'] ?? 'graded',
            'started_at': s['started_at'],
            'submitted_at': s['submitted_at'],
            'order_seed': _orderSeed(DemoBackend.examId, 1, uid),
            'auto_score': s['auto_score'],
            'manual_score': s['manual_score'],
            'total_score': s['total_score'],
          },
        );
      }
    }
    // The statistics were recorded after grading and the answers before it: the paper's hand marks go to its answer.
    final byHand = {
      for (final it in _asMaps(a['items']))
        if (_isManualItem(it) && _filled(it['correct_text']) == null) it['id'],
    };
    for (final r in run.answers) {
      final sub = run.submissions[r['user_id']];
      if (!byHand.contains(r['item_id']) || r['score'] != null || sub?['manual_score'] == null) continue;
      r
        ..['score'] = sub!['manual_score']
        ..['graded_by'] = 'demo-teacher'
        ..['graded_at'] = (_asInt(a['closed_at']) ?? _asInt(sub['submitted_at'])!) + DemoWorld._hour
        ..['grade_rev'] = 1;
    }
  }

  // ── student responses, submissions, drafts, monitor ───────

  DemoAnswer _submitResponse(String id, DemoJson body) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    if (a['status'] != 'open') return DemoWorld._refusal(409, 'live.errClosed');
    final items = _asMaps(a['items']);
    final itemId = _asStr(body['item_id']);
    final item = itemId == null ? items.firstOrNull : items.where((i) => i['id'] == itemId).firstOrNull;
    if (item == null) return DemoWorld._missing;
    final resolvedItemId = item['id'] as String;
    final runNo = _asInt(a['run_no']) ?? 1;
    final run = _ensureRun(id, runNo);
    final uid = _meId;
    final allowRevise = a['kind'] != 'exam' && a['allow_revise'] == true;
    final existingAt = run.answers.indexWhere((r) => r['user_id'] == uid && r['item_id'] == resolvedItemId);
    if (run.heldAt != null) return DemoWorld._refusal(409, 'live.errHeld');
    if (run.discussionEndsAt case final at? when w.now() < at) return DemoWorld._refusal(409, 'live.errDiscussing');
    final first = existingAt < 0 ? null : run.answers[existingAt]['first'];
    final votesAgain = first != null && run.answers[existingAt]['revoted'] != true;
    if (existingAt >= 0 && !allowRevise && !votesAgain) return DemoWorld._refusal(409, 'live.errAlreadyAnswered');

    final rawAns = _copyJson(body['answer']);
    final answer = rawAns is Map ? DemoJson.from(rawAns) : <String, dynamic>{};
    if (item['type'] == 'numeric' && item['numeric'] is Map && answer['vars'] == null) {
      final seed = '$id:$runNo:u:$uid:$resolvedItemId';
      answer['vars'] = _drawValues(_asMap(item['numeric'])!, seed);
    }
    final t = w.now();
    final nextRev = existingAt >= 0 ? (_asInt(run.answers[existingAt]['rev']) ?? 1) + 1 : 1;
    final respId = existingAt >= 0 ? run.answers[existingAt]['response_id'] as String : w._id('resp');
    final row = <String, dynamic>{
      'response_id': respId,
      'item_id': resolvedItemId,
      'answer': answer,
      'is_correct': _markAnswer(item, answer),
      'submitted_at': t,
      'rev': nextRev,
      'user_id': uid,
      'display_name': w.me['display_name'],
      if (body['confidence'] is String) 'confidence': body['confidence'],
      'reason': ?_filled(body['reason']),
      if (first != null) ...{'first': first, 'revoted': true},
    };
    if (existingAt >= 0) {
      run.answers[existingAt] = row;
    } else {
      run.answers.add(row);
    }
    w.push(a['course_id'] as String, 'answer.accepted', {'activity_id': id, 'item_id': resolvedItemId, 'rev': nextRev});

    // Student auto-play on the main course's demo question: reveal & close shortly after answering.
    if (w.student && id == DemoBackend.questionId) {
      run.studentClose?.cancel();
      run.studentClose = Timer(const Duration(seconds: 12), () {
        if (a['status'] != 'open') return;
        _patchActivityLive(id, {'revealed': true});
        _closeActivity(a, 'manual');
      });
    }
    return (
      200,
      {'response_id': respId, 'rev': nextRev, 'accepted_at': t, 'ends_at': a['ends_at'], 'revise_allowed': allowRevise, 'group_id': null},
    );
  }

  DemoAnswer _submitSet(String id, DemoJson body) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    if (a['status'] != 'open') return DemoWorld._refusal(409, 'live.errClosed');
    final runNo = _asInt(a['run_no']) ?? 1;
    final run = _ensureRun(id, runNo);
    final uid = _meId;
    final isExam = a['kind'] == 'exam';
    final allowRevise = !isExam && a['allow_revise'] == true;

    if (isExam) {
      final sub = run.submissions[uid];
      if (sub != null && sub['status'] != 'in_progress') return DemoWorld._refusal(409, 'live.errAlreadyAnswered');
    }

    var incoming = _asMaps(body['answers']);
    var fromDraft = false;
    var merged = false;
    final draft = run.drafts[uid];
    if (isExam && body['from_draft'] == true && draft != null) {
      incoming = draft.answers;
      fromDraft = true;
    } else if (isExam && body['changed'] is List && draft != null) {
      final changed = _asStrings(body['changed']).toSet();
      final byItem = <String, DemoJson>{
        for (final d in draft.answers)
          if (d['item_id'] is String) d['item_id'] as String: d,
      };
      for (final c in changed) {
        byItem.remove(c);
      }
      for (final x in incoming) {
        if (x['item_id'] is String && changed.contains(x['item_id'])) byItem[x['item_id'] as String] = x;
      }
      incoming = byItem.values.toList();
      merged = true;
    }
    if (!isExam && incoming.isEmpty) {
      return DemoWorld._refusal(400, 'common.errValidation', {'answers': 'live.validation.answersRequired'});
    }

    final t = w.now();
    final (subId, subRev, receiptAnswers, earlyScore) = _commitExamSubmission(a, run, uid, incoming, t);
    run.drafts.remove(uid);
    final cid = a['course_id'] as String;
    w.push(cid, 'submission.accepted', {'activity_id': id, 'rev': subRev});
    if (isExam) {
      final submitted = run.submissions.values.where((x) => x['status'] != 'in_progress').length;
      w.push(cid, 'exam.submitted', {'activity_id': id, 'run_no': runNo, 'submitted_count': submitted});
    }
    return (
      200,
      {
        'submission_id': subId,
        'rev': subRev,
        'accepted_at': t,
        'ends_at': a['ends_at'],
        'revise_allowed': allowRevise,
        'group_id': null,
        'answers': receiptAnswers,
        if (fromDraft) 'from_draft': true,
        if (merged) 'merged': true,
        'early_score': ?earlyScore,
      },
    );
  }

  (String, int, List<DemoJson>, DemoJson?) _commitExamSubmission(DemoJson a, _ActivityRun run, String uid, List<DemoJson> incoming, int t) {
    final id = a['id'] as String;
    final items = _asMaps(a['items']);
    final itemById = {for (final it in items) it['id'] as String: it};
    final isExam = a['kind'] == 'exam';
    final exam = isExam ? _normalizeExamSettings(a['exam']) : null;
    final multi = (exam?['multi_scoring'] as String?) ?? 'all_or_nothing';
    final displayName = uid == _meId
        ? w.me['display_name']
        : w.studentsOf(a['course_id'] as String).where((s) => s['user_id'] == uid).firstOrNull?['display_name'];
    final receiptAnswers = <DemoJson>[];
    for (final entry in incoming) {
      final iid = _asStr(entry['item_id']);
      final item = iid == null ? null : itemById[iid];
      if (item == null) continue;
      final rawAns = _copyJson(entry['answer']);
      final ans = rawAns is Map ? DemoJson.from(rawAns) : <String, dynamic>{};
      if (item['type'] == 'numeric' && item['numeric'] is Map && ans['vars'] == null) {
        ans['vars'] = _drawValues(_asMap(item['numeric'])!, '$id:${run.runNo}:u:$uid:$iid');
      }
      final at = run.answers.indexWhere((r) => r['user_id'] == uid && r['item_id'] == iid);
      final nextRev = at >= 0 ? (_asInt(run.answers[at]['rev']) ?? 1) + 1 : 1;
      final respId = at >= 0 ? run.answers[at]['response_id'] as String : w._id('resp');
      final row = <String, dynamic>{
        'response_id': respId,
        'item_id': iid,
        'answer': ans,
        'is_correct': _markAnswer(item, ans),
        'submitted_at': t,
        'rev': nextRev,
        'user_id': uid,
        'display_name': displayName,
        if (isExam) ...{'score': _scoreExamAnswer(item, ans, multi), 'graded_by': null, 'graded_at': null, 'grade_rev': 0},
      };
      if (at >= 0) {
        run.answers[at] = row;
      } else {
        run.answers.add(row);
      }
      receiptAnswers.add({'item_id': iid, 'response_id': respId, 'rev': nextRev});
    }
    final existing = run.submissions[uid];
    final subId = existing?['submission_id'] as String? ?? w._id('sub');
    final subRev = (_asInt(existing?['rev']) ?? 0) + 1;
    DemoJson? earlyScore;
    if (isExam) {
      var auto = 0.0;
      var maxPts = 0.0;
      var pending = 0;
      for (final item in items) {
        maxPts += _asDouble(item['points']) ?? 0;
        final ans = run.answers.where((r) => r['user_id'] == uid && r['item_id'] == item['id']).firstOrNull;
        if (ans == null) continue;
        final sc = _asDouble(ans['score']);
        if (sc == null && _isManualItem(item)) {
          pending++;
        } else {
          auto += sc ?? 0;
        }
      }
      final roundedAuto = _r2(auto);
      final hasManualItem = items.any((i) => _isManualItem(i) && _filled(i['correct_text']) == null);
      run.submissions[uid] = {
        'submission_id': subId,
        'rev': subRev,
        'status': hasManualItem ? 'submitted' : 'graded',
        'started_at': existing?['started_at'] ?? t,
        'submitted_at': t,
        'order_seed': existing?['order_seed'] ?? _orderSeed(id, run.runNo, uid),
        'auto_score': roundedAuto,
        'manual_score': hasManualItem ? null : 0.0,
        'total_score': roundedAuto,
      };
      if (exam!['score_on_submit'] == true) {
        earlyScore = {'score': roundedAuto, 'max': _r2(maxPts), 'pending_items': pending};
      }
    }
    return (subId, subRev, receiptAnswers, earlyScore);
  }

  DemoAnswer _putDraft(String id, DemoJson body) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    if (a['status'] != 'open') return DemoWorld._refusal(409, 'live.errClosed');
    final runNo = _asInt(a['run_no']) ?? 1;
    final run = _ensureRun(id, runNo);
    final uid = _meId;
    final seq = _asInt(body['seq']) ?? 1;
    final base = _asInt(body['base']);
    final prev = run.drafts[uid];
    if (prev != null && body.containsKey('base') && base != prev.seq) {
      return (
        200,
        {
          'saved_at': prev.savedAt,
          'seq': prev.seq,
          'saved': prev.answers.length,
          'rejected': <Object>[],
          'stale': true,
          'draft': prev.toJson(),
        },
      );
    }
    final answers = [
      for (final x in _asMaps(body['answers']))
        if (x['item_id'] is String) {'item_id': x['item_id'], 'answer': _copyJson(x['answer']) ?? <String, dynamic>{}},
    ];
    final t = w.now();
    final saved = _ExamDraft(answers: answers, savedAt: t, seq: prev == null ? seq : max(seq, prev.seq + 1));
    run.drafts[uid] = saved;
    return (200, {'saved_at': t, 'seq': saved.seq, 'saved': answers.length, 'rejected': <Object>[]});
  }

  DemoAnswer _getDraft(String id) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    if (a['status'] != 'open') return (200, {'draft': null});
    final run = _runOf(id);
    final draft = run?.drafts[_meId];
    return (200, {'draft': draft?.toJson()});
  }

  DemoAnswer _postMonitorEvents(String id, DemoJson body) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    if (a['kind'] != 'exam') return DemoWorld._refusal(409, 'exam.errNotExam');
    if (_asMap(a['exam'])?['monitor'] != true) return DemoWorld._refusal(409, 'exam.errMonitorOff');
    if (a['status'] != 'open') return DemoWorld._refusal(409, 'exam.errMonitorClosed');
    final runNo = _asInt(a['run_no']) ?? 1;
    if (body['run_no'] is num && _asInt(body['run_no']) != runNo) return DemoWorld._refusal(409, 'exam.errStaleRun');
    final run = _ensureRun(id, runNo);
    final cid = a['course_id'] as String;
    final uid = _meId;
    final who = w._who(w._person(0))
      ..['user_id'] = uid
      ..['display_name'] = w.me['display_name'];
    final t = w.now();
    var stored = 0;
    for (final ev in _asMaps(body['events'])) {
      final kind = _asStr(ev['kind']) ?? '';
      if (kind == 'beat' || kind == 'open') continue;
      if (kind == 'items') {
        run.keepItemActivity(uid, _asMaps(ev['items']));
        continue;
      }
      if (kind == 'away') {
        run.awaySince[uid] = t;
        w.push(cid, 'monitor.away', {'activity_id': id, 'run_no': runNo, ...who, 'away': true, 'at': t});
        continue;
      }
      if (kind == 'leave') {
        run.awaySince.remove(uid);
        final leftAt = _asInt(ev['left_at']);
        final returnedAt = _asInt(ev['returned_at']);
        final dur = _asInt(ev['duration_ms']) ?? (leftAt != null && returnedAt != null ? max(0, returnedAt - leftAt) : 0);
        final record = <String, dynamic>{
          'id': _asStr(ev['id']) ?? w._id('mon'),
          'kind': 'leave',
          ...who,
          'received_at': t,
          'left_at': leftAt,
          'returned_at': returnedAt,
          'duration_ms': dur,
          'suspicious': dur > 5000,
          'picker': ev['picker'] == true,
          'no_return': false,
          'after_submit': false,
          'internal': false,
        };
        run.monitorEvents.insert(0, record);
        stored++;
        w.push(cid, 'monitor.away', {'activity_id': id, 'run_no': runNo, ...who, 'away': false, 'at': t});
        w.push(cid, 'monitor.event', {'activity_id': id, 'run_no': runNo, 'event': record});
        continue;
      }
      final record = <String, dynamic>{
        'id': _asStr(ev['id']) ?? w._id('mon'),
        'kind': kind,
        ...who,
        'action': _asStr(ev['action']),
        'count': _asInt(ev['count']) ?? 1,
        'received_at': t,
        'duration_ms': _asInt(ev['duration_ms']),
        'suspicious':
            kind == 'fullscreen_exit' ||
            kind == 'print' ||
            (kind == 'clipboard' && (ev['action'] == 'paste' || ev['action'] == 'drop') && ev['internal'] != true),
        'internal': ev['internal'] == true,
        'after_submit': false,
        'picker': false,
        'no_return': false,
      };
      run.monitorEvents.insert(0, record);
      stored++;
    }
    return (200, {'stored': stored, 'suspicious_after_ms': 5000});
  }

  DemoAnswer _getMonitor(String id) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final runNo = _asInt(a['run_no']) ?? 1;
    if (id == DemoBackend.examId && runNo == 1 && a['status'] == 'closed' && _ensureRun(id, runNo).recorded) return (200, w._monitor(id));
    final cid = a['course_id'] as String;
    final run = _runOf(id, runNo);
    final exam = _normalizeExamSettings(a['exam']);
    final students = [...w.studentsOf(cid)]..sort(_seatCmp);
    var entered = 0, submitted = 0, suspicious = 0;
    final rows = <DemoJson>[];
    for (final s in students) {
      final uid = s['user_id'] as String;
      final sub = run?.submissions[uid];
      final state = sub == null ? 'not_entered' : (sub['status'] == 'in_progress' ? 'in_progress' : 'submitted');
      if (state != 'not_entered') entered++;
      if (state == 'submitted') submitted++;
      final evs = [
        for (final e in run?.monitorEvents ?? const <DemoJson>[])
          if (e['user_id'] == uid) e,
      ];
      final leaves = evs.where((e) => e['kind'] == 'leave').toList();
      final susp = evs.where((e) => e['suspicious'] == true).length;
      suspicious += susp;
      rows.add({
        ...w._who(s),
        'no_limits': w._examDesk.noLimits(id, uid),
        'state': state,
        'started_at': sub?['started_at'],
        'submitted_at': sub?['submitted_at'],
        'away_since': run?.awaySince[uid],
        'devices': state == 'not_entered'
            ? <Object>[]
            : [
                // Take a Test is a Windows program, built on Edge.
                if (id == DemoExam.tat.id)
                  {'client': 'web', 'os': 'windows', 'browser': 'edge'}
                else
                  {'client': 'web', 'os': 'macOS', 'browser': 'Chrome'},
              ],
        'leave_count': leaves.length,
        'suspicious_count': susp,
        // As the server counts: every row but these, or a browser without full screen.
        'signal_count': evs
            .where((e) => !const {'leave', 'multi_device', 'picker'}.contains(e['kind']) && e['action'] != 'unsupported')
            .length,
        'away_ms': leaves.fold<int>(0, (sum, e) => sum + (_asInt(e['duration_ms']) ?? 0)),
        'device_count': state == 'not_entered' ? 0 : 1,
        'last_event_at': evs.firstOrNull?['received_at'] ?? sub?['submitted_at'],
        'data': state == 'not_entered' ? 'none' : 'ok',
        'gap_ms': 0,
        'last_seen_at': sub?['submitted_at'] ?? sub?['started_at'],
        'blur_ms': 0,
        'no_fullscreen_ms': 0,
        'fullscreen_unsupported': false,
        'picker_ms': 0,
        'after_submit': {'leave_count': 0, 'away_ms': 0, 'signal_count': 0, 'no_fullscreen_ms': 0},
      });
    }
    return (
      200,
      {
        'status': a['status'],
        'enabled': exam['monitor'] == true,
        'suspicious_after_ms': 5000,
        'timing': exam['timing'],
        'duration_sec': a['duration_sec'],
        'latest_end_at': exam['latest_end_at'],
        'summary': {
          'roster': students.length,
          'not_entered': students.length - entered,
          'entered': entered,
          'submitted': submitted,
          'suspicious': suspicious,
          'windows': {'active': 0, 'pending': 0},
        },
        'students': rows,
        'events': run?.monitorEvents ?? <Object>[],
      },
    );
  }

  DemoAnswer _getExamEntry(String id) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    if (a['kind'] != 'exam') return (200, {'state': 'not_exam'});
    final runNo = _asInt(a['run_no']) ?? 1;
    final cid = a['course_id'] as String;
    final exam = _normalizeExamSettings(a['exam']);
    final personal = exam['timing'] == 'personal';
    final sub = (a['status'] == 'closed' ? _ensureRun(id, runNo) : _runOf(id, runNo))?.submissions[_meId];
    final state = sub != null
        ? (sub['status'] == 'in_progress' ? 'started' : 'submitted')
        : (a['status'] == 'open' ? 'ready' : 'unavailable');
    return (
      200,
      {
        'state': state,
        'run_no': runNo,
        'title': a['title'],
        'course_title': w.courses[cid]?['title'] ?? '',
        'display_name': w.me['display_name'] ?? '',
        'student_no': w.me['default_student_no'],
        'email': w.me['email'] ?? '',
        'question_count': _asInt(a['items_per_student']) ?? _asMaps(a['items']).length,
        'ends_at': personal && state == 'ready' ? null : _studentExamEndsAt(a, sub),
        'timing': exam['timing'],
        'duration_sec': a['duration_sec'],
        'latest_end_at': personal ? exam['latest_end_at'] : null,
        'monitor': exam['monitor'] == true,
        'monitor_fullscreen': exam['monitor'] == true && exam['monitor_fullscreen'] == true,
        'cover_on_blur': exam['monitor'] == true && exam['cover_on_blur'] == true,
        'watermark': exam['monitor'] == true && exam['watermark'] == true,
      },
    );
  }

  DemoAnswer _getExamStats(String id) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    if (a['kind'] != 'exam') return DemoWorld._refusal(409, 'exam.errNotExam');
    if (a['status'] == 'open') return DemoWorld._refusal(409, 'live.errStillOpen');
    final runNo = _asInt(a['run_no']) ?? 1;
    final cid = a['course_id'] as String;
    final run = a['status'] == 'closed' ? _ensureRun(id, runNo) : _runOf(id, runNo);
    final items = _asMaps(a['items']);
    final students = [...w.studentsOf(cid)]..sort(_seatCmp);
    final totalPts = _asDouble(a['total_points']) ?? items.fold<double>(0, (s, i) => s + (_asDouble(i['points']) ?? 0));
    final subs = run?.submissions ?? const <String, DemoJson>{};
    final totals = <double>[];
    var submittedCount = 0, gradedCount = 0, inProgressCount = 0;
    final studentRows = <DemoJson>[];
    for (final s in students) {
      final uid = s['user_id'] as String;
      final sub = subs[uid];
      final st = sub?['status'] as String?;
      if (st == 'in_progress') {
        inProgressCount++;
      } else if (st == 'submitted' || st == 'graded') {
        submittedCount++;
        if (st == 'graded') gradedCount++;
        final tot = _asDouble(sub?['total_score']);
        if (tot != null) totals.add(tot);
      }
      studentRows.add({
        ...w._who(s),
        'submission_id': sub?['submission_id'],
        'status': st,
        'started_at': sub?['started_at'],
        'submitted_at': sub?['submitted_at'],
        'auto_score': sub?['auto_score'],
        'manual_score': sub?['manual_score'],
        'total_score': sub?['total_score'],
        'assigned_item_ids': null,
        'makeup_pending': false,
      });
    }
    totals.sort();
    final avg = totals.isEmpty ? null : _r2(totals.reduce((x, y) => x + y) / totals.length);
    final median = totals.isEmpty
        ? null
        : (totals.length.isOdd ? totals[totals.length ~/ 2] : _r2((totals[totals.length ~/ 2 - 1] + totals[totals.length ~/ 2]) / 2));
    final variance = totals.isEmpty || avg == null ? null : totals.fold<double>(0, (s, v) => s + (v - avg) * (v - avg)) / totals.length;
    final stdev = variance == null ? null : _r2(sqrt(variance));
    final step = totalPts <= 0 ? 10.0 : totalPts / 10;
    final dist = [
      for (var b = 0; b < 10; b++)
        {
          'from': _r2(b * step),
          'to': _r2((b + 1) * step),
          'count': totals.where((v) => v >= b * step && (b == 9 ? v <= (b + 1) * step + 1e-6 : v < (b + 1) * step)).length,
        },
    ];
    final answers = run?.answers ?? const <DemoJson>[];
    final itemStats = <DemoJson>[];
    for (final (idx, it) in items.indexed) {
      final mine = answers.where((r) => r['item_id'] == it['id']).toList();
      final pts = _asDouble(it['points']);
      final manual = _isManualItem(it);
      final keyed = it['type'] == 'text' && _filled(it['correct_text']) != null;
      final correctCount = _itemHasKey(it) ? mine.where((r) => r['is_correct'] == true).length : null;
      final graded = mine.where((r) => r['score'] is num).toList();
      final avgSc = graded.isEmpty ? null : _r2(graded.fold<double>(0, (s, r) => s + (_asDouble(r['score']) ?? 0)) / graded.length);
      itemStats.add({
        'item_id': it['id'],
        'sort': idx,
        'type': it['type'],
        'prompt': it['prompt'],
        'points': pts,
        'answered_count': mine.length,
        'keyed': keyed,
        'correct_count': correctCount,
        'correct_rate': correctCount == null || submittedCount == 0 ? null : _r2(correctCount / submittedCount),
        'graded_count': manual ? graded.length : null,
        'ungraded_count': manual ? mine.length - graded.length : null,
        'manual_count': manual ? mine.where((r) => r['graded_at'] != null).length : null,
        'average_score': avgSc,
        'score_rate': avgSc == null || pts == null || pts == 0 ? null : _r2(avgSc / pts),
        'draw_group': it['draw_group'],
        'drawn_count': submittedCount,
        'assigned_submitted_count': submittedCount,
      });
    }
    return (
      200,
      {
        'activity_id': id,
        'run_no': runNo,
        'source': 'd1',
        'total_points': totalPts,
        'items_per_student': _asInt(a['items_per_student']) ?? items.length,
        'draw_groups': _asMaps(_asMap(a['exam'])?['draw_groups']),
        'pending_windows': {'user_ids': <Object>[], 'latest_end_at': null},
        'roster_count': students.length,
        'submitted_count': submittedCount,
        'graded_count': gradedCount,
        'in_progress_count': inProgressCount,
        'not_submitted_count': students.length - submittedCount - inProgressCount,
        'average': avg,
        'median': median,
        'max': totals.isEmpty ? null : totals.last,
        'min': totals.isEmpty ? null : totals.first,
        'stdev': stdev,
        'distribution': dist,
        'items': itemStats,
        'students': studentRows,
      },
    );
  }

  // ── stats, responses, my-response, review ─────────────────

  List<DemoJson> _answersFor(DemoJson a, [int? runNo]) {
    final id = a['id'] as String;
    final no = runNo ?? _asInt(a['run_no']) ?? 1;
    final run = _runOf(id, no);
    return (run ?? _ensureRun(id, no)).answers;
  }

  DemoJson _computeStats(DemoJson a, List<DemoJson> answers, {bool students = false, bool diagnose = false}) {
    final cid = a['course_id'] as String;
    final anon = a['anonymous'] == true;
    final rosterCount = w.studentsOf(cid).length;
    final respondents = {for (final r in answers) r['user_id']};
    final items = _asMaps(a['items']);
    final itemStats = <DemoJson>[];
    for (final it in items) {
      final iid = it['id'] as String;
      final type = it['type'] as String? ?? 'single';
      final mine = answers.where((r) => r['item_id'] == iid).toList();
      final counts = {for (final o in _asMaps(it['options'])) o['id'] as String: 0};
      var otherCount = 0;
      final points = <List<double>>[];
      for (final r in mine) {
        final ans = _asMap(r['answer']) ?? const {};
        for (final oid in _asStrings(ans['options'])) {
          if (counts.containsKey(oid)) counts[oid] = counts[oid]! + 1;
        }
        if (ans['other'] is String) otherCount++;
        final pt = _asMap(ans['point']);
        if (pt != null && pt['x'] is num && pt['y'] is num) {
          points.add([(pt['x'] as num).toDouble(), (pt['y'] as num).toDouble()]);
        }
      }
      if (type == 'hotspot') {
        points.sort((p, q) => p[0] != q[0] ? p[0].compareTo(q[0]) : p[1].compareTo(q[1]));
      }
      final hasKey = _itemHasKey(it);
      itemStats.add({
        'item_id': iid,
        'type': type,
        'answered_count': mine.length,
        'option_counts': counts,
        if (it['allow_other'] == true) 'other_count': otherCount,
        if (type == 'hotspot') 'points': points,
        if (type == 'ordering' && diagnose && it['ordering'] is Map) 'ordering': _diagnoseOrdering(_asMap(it['ordering'])!, mine),
        'correct_count': hasKey ? mine.where((r) => r['is_correct'] == true).length : null,
        if (!students && !anon) 'answered_user_ids': [for (final r in mine) r['user_id']],
      });
    }
    return {
      'activity_id': a['id'],
      'run_no': _asInt(a['run_no']) ?? 1,
      'answered_count': respondents.length,
      'roster_count': rosterCount,
      'items': itemStats,
      if (students) 'audience': 'students',
    };
  }

  static DemoJson _diagnoseOrdering(DemoJson spec, List<DemoJson> answers) {
    final steps = _asMaps(spec['steps']);
    final inter = [
      for (final n in (spec['interchangeable'] is List ? spec['interchangeable'] as List<dynamic> : const <dynamic>[]))
        if (n is num) n.toInt(),
    ];
    final ranks = _orderingRanks(steps.length, inter);
    final rankById = {for (var i = 0; i < steps.length; i++) steps[i]['id'] as String: ranks[i]};
    final groupSize = max(inter.length, 1);
    final pairsTotal = (steps.length * (steps.length - 1) - groupSize * (groupSize - 1)) ~/ 2;
    final size = <int, int>{};
    for (final r in ranks) {
      size[r] = (size[r] ?? 0) + 1;
    }
    final levels = size.keys.toList()..sort();
    List<String> atLevel(int lv) => [
      for (var i = 0; i < steps.length; i++)
        if (ranks[i] == lv) steps[i]['id'] as String,
    ];
    final pairs = <({String first, String second, int count})>[];
    for (var k = 1; k < levels.length; k++) {
      for (final f in atLevel(levels[k - 1])) {
        for (final s in atLevel(levels[k])) {
          pairs.add((first: f, second: s, count: 0));
        }
      }
    }
    final pairCounts = List<int>.filled(pairs.length, 0);
    final correctCounts = List<int>.filled(steps.length, 0);
    final unsureCounts = List<int>.filled(steps.length, 0);
    var zero = 0, oneTwo = 0, threePlus = 0;
    var share = 0.0;
    var count = 0;
    for (final r in answers) {
      final ans = _asMap(r['answer']) ?? const {};
      final order = _asStrings(ans['order']);
      if (order.isEmpty) continue;
      count++;
      final pos = {for (var p = 0; p < order.length; p++) order[p]: p};
      final unsure = _asStr(ans['unsure']);
      for (var i = 0; i < steps.length; i++) {
        final sid = steps[i]['id'] as String;
        final p = pos[sid] ?? -1;
        final from = ranks[i];
        if (p >= from && p < from + (size[from] ?? 1)) correctCounts[i]++;
        if (unsure == sid) unsureCounts[i]++;
      }
      for (var k = 0; k < pairs.length; k++) {
        if ((pos[pairs[k].second] ?? 0) < (pos[pairs[k].first] ?? 0)) pairCounts[k]++;
      }
      var d = 0;
      for (var i = 0; i < order.length; i++) {
        for (var j = i + 1; j < order.length; j++) {
          if ((rankById[order[i]] ?? 0) > (rankById[order[j]] ?? 0)) d++;
        }
      }
      if (d == 0) {
        zero++;
      } else if (d <= 2) {
        oneTwo++;
      } else {
        threePlus++;
      }
      if (pairsTotal > 0) share += 1 - d / pairsTotal;
    }
    final reversed = [
      for (var k = 0; k < pairs.length; k++)
        if (pairCounts[k] > 0) {'first_id': pairs[k].first, 'second_id': pairs[k].second, 'count': pairCounts[k]},
    ]..sort((a, b) => (b['count'] as int).compareTo(a['count'] as int));
    return {
      'count': count,
      'steps': [
        for (var i = 0; i < steps.length; i++) {'id': steps[i]['id'], 'correct_count': correctCounts[i], 'unsure_count': unsureCounts[i]},
      ],
      'reversed_pairs': reversed.take(3).toList(),
      'distance': {'zero': zero, 'one_two': oneTwo, 'three_plus': threePlus},
      'partial_credit_avg': count == 0 || pairsTotal == 0 ? null : ((share / count) * 1000).round() / 1000,
    };
  }

  void _pushStats(DemoJson a, _ActivityRun run, {bool diagnose = false}) {
    final cid = a['course_id'] as String;
    if (w.student) {
      if (_showKeyForStudent(a)) w.push(cid, 'stats.update', _computeStats(a, run.answers, students: true, diagnose: diagnose));
      return;
    }
    w.push(cid, 'stats.update', _computeStats(a, run.answers, diagnose: diagnose));
    if (a['revealed'] == true) {
      w.push(cid, 'stats.update', _computeStats(a, run.answers, students: true, diagnose: diagnose));
    }
  }

  DemoAnswer _getStats(String id) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final st = a['status'] as String?;
    if (w.student && !_showKeyForStudent(a)) return DemoWorld._refusal(403, 'live.errNotRevealed');
    if (st == 'draft' || st == 'ready' || st == 'scheduled') return (200, {'source': 'none', 'phase': st, 'stats': null});
    final answers = _answersFor(a);
    return (
      200,
      {
        'source': st == 'open' ? 'live' : 'd1',
        'phase': st,
        'stats': _computeStats(a, answers, students: w.student, diagnose: st == 'closed'),
      },
    );
  }

  DemoAnswer _getResponses(String id, Map<String, String> q) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final st = a['status'] as String?;
    final anon = a['anonymous'] == true;
    final hideNames = anon || (q['view'] == 'projector' && a['show_names'] != true);
    final itemFilter = q['item'];
    final userFilter = anon ? null : q['user'];
    final isExam = a['kind'] == 'exam';
    final timed = isExam && !anon && _asMap(a['exam'])?['monitor'] == true;
    final rows = <DemoJson>[];
    for (final r in _answersFor(a)) {
      if (itemFilter != null && r['item_id'] != itemFilter) continue;
      if (userFilter != null && r['user_id'] != userFilter) continue;
      rows.add({
        'response_id': r['response_id'],
        'item_id': r['item_id'],
        'answer': _copyJson(r['answer']),
        'is_correct': r['is_correct'],
        'submitted_at': r['submitted_at'],
        'rev': r['rev'] ?? 1,
        if (!anon) 'user_id': r['user_id'],
        if (!hideNames) 'display_name': r['display_name'],
        ...(timed ? _itemActivityOf(a, r) : const {'active_ms': null, 'changes': null}),
        if (isExam) ...{'score': r['score'], 'graded_by': r['graded_by'], 'graded_at': r['graded_at'], 'grade_rev': r['grade_rev'] ?? 0},
      });
    }
    return (
      200,
      {
        'source': st == 'open' ? 'live' : (st == 'closed' ? 'd1' : 'none'),
        'phase': st,
        'anonymous': anon,
        'answer_mode': a['answer_mode'] ?? 'individual',
        'results': rows,
        'next_cursor': null,
      },
    );
  }

  /// About how long an answer took and how often it changed: what the visitor's page reported, made up for a classmate.
  DemoJson _itemActivityOf(DemoJson a, DemoJson r) {
    final run = _ensureRun(a['id'] as String, _asInt(a['run_no']) ?? 1);
    final uid = r['user_id'];
    if (uid == _meId) {
      final own = run.itemActivity[uid]?[r['item_id']];
      return {'active_ms': own?.ms, 'changes': own?.changes};
    }
    // Within the time the paper took; the recorded one was handed in as it was opened.
    final sub = run.submissions[uid];
    final took = run.recorded ? 0 : (_asInt(sub?['submitted_at']) ?? 0) - (_asInt(sub?['started_at']) ?? 0);
    final each = took > 0 ? took ~/ _asMaps(a['items']).length : 180000;
    final h = _hash32('${a['id']}:$uid:${r['item_id']}:time');
    return {'active_ms': each * (30 + h % 60) ~/ 100, 'changes': 1 + h ~/ 60 % 4};
  }

  DemoAnswer _getMyResponse(String id) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final runNo = _asInt(a['run_no']) ?? 1;
    final st = a['status'] as String?;
    final uid = _meId;
    final showKey = _showKeyForStudent(a);
    final isExam = a['kind'] == 'exam';
    final exam = isExam ? _normalizeExamSettings(a['exam']) : null;
    final review = (exam?['review'] as String?) ?? 'full';

    final run = st == 'closed' ? _ensureRun(id, runNo) : _runOf(id, runNo);
    final rows = [
      for (final r in run?.answers ?? const <DemoJson>[])
        if (r['user_id'] == uid) r,
    ];
    final sub = run?.submissions[uid];
    DemoJson? earlyScore;
    if (isExam &&
        exam!['score_on_submit'] == true &&
        sub != null &&
        sub['status'] != 'in_progress' &&
        !(a['revealed'] == true && st == 'closed')) {
      final items = _asMaps(a['items']);
      final maxPts = items.fold<double>(0, (s, i) => s + (_asDouble(i['points']) ?? 0));
      final pending = items
          .where((i) => _isManualItem(i) && _filled(i['correct_text']) == null && rows.any((r) => r['item_id'] == i['id']))
          .length;
      earlyScore = {'score': _asDouble(sub['auto_score']) ?? 0.0, 'max': _r2(maxPts), 'pending_items': pending};
    }
    final shownRows = isExam && review == 'score' ? const <DemoJson>[] : rows;
    return (
      200,
      {
        'source': st == 'open' ? 'live' : (st == 'closed' ? 'd1' : 'none'),
        'phase': st,
        'run_no': runNo,
        'answer_mode': a['answer_mode'] ?? 'individual',
        if (isExam)
          'submission': sub == null ? null : _studentSubmissionJson(sub, revealed: a['revealed'] == true && st == 'closed', review: review),
        if (isExam) 'review': review,
        'early_score': ?earlyScore,
        'results': [
          for (final r in shownRows)
            {
              'response_id': r['response_id'],
              'item_id': r['item_id'],
              'answer': _copyJson(r['answer']),
              'rev': r['rev'] ?? 1,
              'submitted_at': r['submitted_at'],
              'submitted_by_me': true,
              if (r['confidence'] is String) 'confidence': r['confidence'],
              if (r['reason'] is String) 'reason': r['reason'],
              if (showKey) 'is_correct': r['is_correct'],
              if (isExam && showKey && st == 'closed') 'score': r['score'],
            },
        ],
      },
    );
  }

  DemoAnswer _getReview(String id, Map<String, String> q) {
    final a = w._activities[id];
    if (a == null) return DemoWorld._missing;
    final currentRun = _asInt(a['run_no']) ?? 1;
    final runNo = q['run_no'] == null ? currentRun : (int.tryParse(q['run_no']!) ?? currentRun);
    if (runNo < 1 || runNo > currentRun) return DemoWorld._missing;
    if (runNo == currentRun) {
      if (a['status'] == 'open') return DemoWorld._refusal(409, 'live.errStillOpen');
      if (a['status'] != 'closed') return DemoWorld._refusal(409, 'live.errNotClosed');
    }

    final cid = a['course_id'] as String;
    final students = [...w.studentsOf(cid)]..sort(_seatCmp);
    final items = _asMaps(a['items']);
    final answers = _answersFor(a, runNo);
    final anon = a['anonymous'] == true;
    final keyed = {
      for (final it in items)
        if (_itemHasKey(it)) it['id'] as String,
    };
    final perUser = <String, ({int answered, int correct})>{};
    if (a['kind'] == 'peer') {
      final reviewers = w._workDesk._peerReviewers(id) ?? {for (final s in students.take(25)) s['user_id'] as String};
      for (final uid in reviewers) {
        perUser[uid] = (answered: 1, correct: 0);
      }
    } else {
      for (final r in answers) {
        final uid = r['user_id'] as String;
        final prev = perUser[uid] ?? (answered: 0, correct: 0);
        perUser[uid] = (
          answered: prev.answered + 1,
          correct: prev.correct + (keyed.contains(r['item_id']) && r['is_correct'] == true ? 1 : 0),
        );
      }
    }
    final dist = [
      if (keyed.isNotEmpty)
        for (var c = 0; c <= keyed.length; c++) {'correct': c, 'count': perUser.values.where((v) => v.correct == c).length},
    ];
    return (
      200,
      {
        'activity': _staffActivityJson(a),
        'run_no': runNo,
        'current_run_no': currentRun,
        'source': 'd1',
        'answer_mode': a['answer_mode'] ?? 'individual',
        'item_count': items.length,
        'keyed_item_count': keyed.length,
        'respondent_count': perUser.length,
        'roster_count': students.length,
        'group_count': null,
        'stats': _computeStats(a, answers, diagnose: true),
        'score_distribution': dist,
        'students': anon
            ? null
            : [
                for (final s in students)
                  () {
                    final p = perUser[s['user_id']];
                    return {
                      ...w._who(s),
                      'group_id': null,
                      'answered': p != null,
                      'answered_items': p?.answered ?? 0,
                      'correct_items': keyed.isEmpty ? null : (p?.correct ?? 0),
                    };
                  }(),
              ],
      },
    );
  }

  // ── random draws ──────────────────────────────────────────

  DemoAnswer _postDraw(String cid, DemoJson body) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final scope = _asStr(body['scope']) ?? 'all';
    final count = (_asInt(body['count']) ?? 1).clamp(1, 10);
    final aid = _asStr(body['activity_id']);
    final optionId = _asStr(body['option_id']);
    final otherItemId = _asStr(body['other_item_id']);
    final t = w.now();
    final drawId = w._id('draw');

    if (scope == 'group') {
      final groups = [
        for (final g in _groupsOf(cid))
          if (_asMaps(g['members']).isNotEmpty)
            {
              'group_id': g['id'],
              'name': g['name'],
              'members': [
                for (final m in _asMaps(g['members']))
                  {'user_id': m['user_id'], 'display_name': m['display_name'], 'seat_no': m['seat_no']},
              ],
            },
      ];
      if (groups.isEmpty) return DemoWorld._refusal(409, 'draw.errEmptyPool');
      final pool = [...groups]..shuffle(w.random);
      final picked = pool.take(min(count, pool.length)).toList();
      final result = <String, dynamic>{
        'draw_id': drawId,
        'scope': scope,
        'activity_id': null,
        'option_id': null,
        'other_item_id': null,
        'requested': count,
        'pool_size': pool.length,
        'drawn_at': t,
        'users': <Object>[],
        'groups': picked,
      };
      final you = picked.any((g) => _asMaps(g['members']).any((m) => m['user_id'] == _meId));
      w.push(cid, 'draw.result', {...result, 'you': you});
      return (200, result);
    }

    var pool = [
      for (final s in w.studentsOf(cid)) {'user_id': s['user_id'], 'display_name': s['display_name'], 'seat_no': s['seat_no']},
    ];
    if (scope == 'answered' || scope == 'option') {
      final a = aid == null ? null : w._activities[aid];
      if (a == null || a['course_id'] != cid) return DemoWorld._missing;
      if (a['anonymous'] == true) return DemoWorld._refusal(409, 'draw.errAnonymous');
      final answers = _answersFor(a);
      final respondents = <String>{};
      for (final r in answers) {
        final ans = _asMap(r['answer']) ?? const {};
        if (scope == 'option') {
          if (optionId != null && !_asStrings(ans['options']).contains(optionId)) continue;
          if (otherItemId != null && (r['item_id'] != otherItemId || ans['other'] is! String)) continue;
        }
        if (r['user_id'] is String) respondents.add(r['user_id'] as String);
      }
      pool = pool.where((s) => respondents.contains(s['user_id'])).toList();
    }
    if (pool.isEmpty) return DemoWorld._refusal(409, 'draw.errEmptyPool');
    pool.shuffle(w.random);
    final picked = pool.take(min(count, pool.length)).toList();
    final result = <String, dynamic>{
      'draw_id': drawId,
      'scope': scope,
      'activity_id': scope == 'answered' || scope == 'option' ? aid : null,
      'option_id': scope == 'option' ? optionId : null,
      'other_item_id': scope == 'option' ? otherItemId : null,
      'requested': count,
      'pool_size': pool.length,
      'drawn_at': t,
      'users': picked,
      'groups': <Object>[],
    };
    final you = picked.any((u) => u['user_id'] == _meId);
    w.push(cid, 'draw.result', {...result, 'you': you});
    return (200, result);
  }

  // ── class feedback ────────────────────────────────────────

  static const _feedbackChoices = ['ok', 'lost', 'fast', 'slow'];
  static const _feedbackTtlMs = 10 * DemoWorld._min;

  _FeedbackState _fbOf(String cid) => _feedback[cid] ??= _FeedbackState();

  Map<String, int> _fbCounts(_FeedbackState f) {
    final t = w.now();
    f.votes.removeWhere((_, v) => v.at + _feedbackTtlMs <= t);
    final c = {'ok': 0, 'lost': 0, 'fast': 0, 'slow': 0};
    for (final v in f.votes.values) {
      c[v.choice] = (c[v.choice] ?? 0) + 1;
    }
    return c;
  }

  void _recordTrend(_FeedbackState f, int t) {
    final minute = (t ~/ DemoWorld._min) * DemoWorld._min;
    final counts = _fbCounts(f);
    f.trend.removeWhere((p) => p['at'] == minute);
    f.trend.add({'at': minute, 'counts': counts});
    if (f.trend.length > 120) f.trend.removeAt(0);
  }

  DemoJson _fbStaffView(_FeedbackState f) {
    final counts = _fbCounts(f);
    final total = counts.values.fold<int>(0, (a, b) => a + b);
    return {
      'open': f.open,
      'opened_at': f.open ? f.openedAt : null,
      'round': f.round,
      'counts': counts,
      'responders': total,
      'trend': [for (final p in f.trend) _copyJson(p)],
    };
  }

  DemoJson _fbStudentView(_FeedbackState f) {
    final t = w.now();
    final v = f.votes[_meId];
    final active = f.open && v != null && v.at + _feedbackTtlMs > t;
    return {
      'open': f.open,
      'opened_at': f.open ? f.openedAt : null,
      'round': f.round,
      'mine': active ? {'choice': v.choice, 'expires_at': v.at + _feedbackTtlMs} : null,
    };
  }

  DemoJson _feedbackView(String cid) {
    final f = _fbOf(cid);
    return w.student ? _fbStudentView(f) : _fbStaffView(f);
  }

  void _pushFeedbackUpdate(String cid, _FeedbackState f, int t) {
    final counts = _fbCounts(f);
    final total = counts.values.fold<int>(0, (a, b) => a + b);
    final minute = (t ~/ DemoWorld._min) * DemoWorld._min;
    w.push(cid, 'feedback.update', {
      'round': f.round,
      'counts': counts,
      'responders': total,
      'point': {'at': minute, 'counts': counts},
    });
  }

  void _simulateFeedback(String cid, _FeedbackState f) {
    f.sim?.cancel();
    if (w.student) return;
    final students = [...w.studentsOf(cid)]..shuffle(w.random);
    if (students.isEmpty) return;
    final reacting = students.take(min(8, students.length)).toList();
    final round = f.round;
    var i = 0;
    f.sim = Timer.periodic(const Duration(milliseconds: 1200), (timer) {
      if (!f.open || f.round != round || i >= reacting.length) return timer.cancel();
      final s = reacting[i++];
      final pick = w.random.nextInt(10);
      final choice = pick < 5 ? 'ok' : (pick < 7 ? 'fast' : (pick < 9 ? 'lost' : 'slow'));
      final t = w.now();
      f.votes[s['user_id'] as String] = (choice: choice, at: t);
      _recordTrend(f, t);
      _pushFeedbackUpdate(cid, f, t);
    });
  }

  DemoAnswer _setFeedback(String cid, DemoJson body) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final f = _fbOf(cid);
    final open = body['open'] == true;
    final t = w.now();
    if (open && !f.open) {
      f
        ..open = true
        ..openedAt = t
        ..round += 1
        ..votes.clear()
        ..trend.clear();
      w.push(cid, 'feedback.state', {'open': true, 'opened_at': t, 'round': f.round});
      _simulateFeedback(cid, f);
    } else if (!open && f.open) {
      f.sim?.cancel();
      f
        ..open = false
        ..openedAt = null
        ..votes.clear()
        ..trend.clear();
      w.push(cid, 'feedback.state', {'open': false, 'opened_at': null, 'round': f.round});
    }
    return (200, _fbStaffView(f));
  }

  DemoAnswer _resetFeedback(String cid) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final f = _fbOf(cid);
    if (!f.open) return DemoWorld._refusal(409, 'feedback.errClosed');
    final t = w.now();
    f.sim?.cancel();
    f
      ..round += 1
      ..votes.clear();
    _recordTrend(f, t);
    w.push(cid, 'feedback.state', {'open': true, 'opened_at': f.openedAt, 'round': f.round});
    _pushFeedbackUpdate(cid, f, t);
    _simulateFeedback(cid, f);
    return (200, _fbStaffView(f));
  }

  DemoAnswer _voteFeedback(String cid, DemoJson body) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final f = _fbOf(cid);
    if (!f.open) return DemoWorld._refusal(409, 'feedback.errClosed');
    final choice = _asStr(body['choice']);
    if (body['choice'] != null && (choice == null || !_feedbackChoices.contains(choice))) {
      return DemoWorld._refusal(400, 'common.errValidation', {'choice': 'feedback.validation.choice'});
    }
    final t = w.now();
    if (choice == null) {
      f.votes.remove(_meId);
    } else {
      f.votes[_meId] = (choice: choice, at: t);
    }
    _recordTrend(f, t);
    final view = _fbStudentView(f);
    w.push(cid, 'feedback.mine', {'round': f.round, 'mine': view['mine']});
    if (!w.student) _pushFeedbackUpdate(cid, f, t);
    return (200, view);
  }

  // ── 30-second pulse ───────────────────────────────────────

  _PulseState _pulseOf(String cid) => _pulse[cid] ??= _PulseState();

  DemoJson _pulseStaffView(_PulseState p) => {
    'round': p.round,
    'running': p.endsAt == null ? null : {'ends_at': p.endsAt, 'responders': p.answers.length},
    'results': [for (final r in p.results) _copyJson(r)],
  };

  DemoJson _pulseStudentView(_PulseState p) => {
    'round': p.round,
    'running': p.endsAt == null ? null : {'ends_at': p.endsAt, 'answered': p.answers.containsKey(_meId)},
  };

  DemoJson _pulseView(String cid) {
    final p = _pulseOf(cid);
    return w.student ? _pulseStudentView(p) : _pulseStaffView(p);
  }

  DemoAnswer _startPulse(String cid) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final p = _pulseOf(cid);
    final t = w.now();
    if (p.endsAt != null && t < p.endsAt!) return (200, _pulseStaffView(p));
    p.endTimer?.cancel();
    p.sim?.cancel();
    p
      ..round += 1
      ..endsAt = t + 30000
      ..answers.clear();
    w.push(cid, 'pulse.state', {'round': p.round, 'ends_at': p.endsAt});
    p.endTimer = Timer(const Duration(seconds: 30), () => _finishPulse(cid));
    if (!w.student) {
      final students = [...w.studentsOf(cid)]..shuffle(w.random);
      final responding = students.take(min(18, students.length)).toList();
      final round = p.round;
      var i = 0;
      if (responding.isNotEmpty) {
        p.sim = Timer.periodic(const Duration(milliseconds: 1000), (timer) {
          if (p.endsAt == null || p.round != round || i >= responding.length) return timer.cancel();
          for (var n = 0; n < 2 && i < responding.length; n++) {
            final s = responding[i++];
            p.answers[s['user_id'] as String] = {
              'understanding': ['clear', 'clear', 'partly', 'lost'][w.random.nextInt(4)],
              'pace': ['ok', 'ok', 'fast', 'slow'][w.random.nextInt(4)],
              'volume': ['ok', 'ok', 'ok', 'quiet'][w.random.nextInt(4)],
            };
          }
          w.push(cid, 'pulse.update', {'round': p.round, 'responders': p.answers.length});
        });
      }
    }
    return (200, _pulseStaffView(p));
  }

  DemoAnswer _endPulse(String cid) {
    if (_checkActiveCourse(cid) case final err?) return err;
    _finishPulse(cid);
    return (200, _pulseStaffView(_pulseOf(cid)));
  }

  void _finishPulse(String cid) {
    final p = _pulseOf(cid);
    if (p.endsAt == null) return;
    p.endTimer?.cancel();
    p.sim?.cancel();
    final n = p.answers.length;
    DemoJson? counts;
    final alerts = <String>[];
    if (n >= 5) {
      final u = {'clear': 0, 'partly': 0, 'lost': 0};
      final pace = {'slow': 0, 'ok': 0, 'fast': 0};
      final vol = {'quiet': 0, 'ok': 0, 'loud': 0};
      for (final a in p.answers.values) {
        final uv = a['understanding'] as String?;
        final pv = a['pace'] as String?;
        final vv = a['volume'] as String?;
        if (uv != null && u.containsKey(uv)) u[uv] = u[uv]! + 1;
        if (pv != null && pace.containsKey(pv)) pace[pv] = pace[pv]! + 1;
        if (vv != null && vol.containsKey(vv)) vol[vv] = vol[vv]! + 1;
      }
      counts = {'understanding': u, 'pace': pace, 'volume': vol};
      if (u['lost']! >= n * 0.3) alerts.add('reteach');
      if (pace['fast']! >= n * 0.4) {
        alerts.add('slow_down');
      } else if (pace['slow']! >= n * 0.4) {
        alerts.add('speed_up');
      }
      if (vol['quiet']! >= n * 0.3) {
        alerts.add('louder');
      } else if (vol['loud']! >= n * 0.3) {
        alerts.add('quieter');
      }
    }
    p.results.add({'round': p.round, 'at': w.now(), 'responders': n, 'counts': counts, 'alerts': alerts});
    if (p.results.length > 20) p.results.removeAt(0);
    p
      ..endsAt = null
      ..answers.clear();
    w.push(cid, 'pulse.state', {'round': p.round, 'ends_at': null});
    w.push(cid, 'pulse.result', _pulseStaffView(p));
  }

  DemoAnswer _answerPulse(String cid, DemoJson body) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final p = _pulseOf(cid);
    if (p.endsAt == null || w.now() > p.endsAt! + 1500) return DemoWorld._refusal(409, 'feedback.errPulseOver');
    p.answers.putIfAbsent(_meId, () => {'understanding': body['understanding'], 'pace': body['pace'], 'volume': body['volume']});
    if (!w.student) w.push(cid, 'pulse.update', {'round': p.round, 'responders': p.answers.length});
    return (200, _pulseStudentView(p));
  }

  // ── anonymous Q&A wall ────────────────────────────────────

  _QaState _qaOf(String cid) => _qa[cid] ??= _QaState();

  DemoJson _qaQuestionJson(_QaQuestion q, {required bool staff}) => {
    'id': q.id,
    'text': q.text,
    'created_at': q.createdAt,
    'votes': q.votes,
    'answered': q.answered,
    'pinned': q.pinned,
    if (staff) 'hidden': q.hidden else ...{'mine': q.userId == _meId, 'voted': q.voters.contains(_meId)},
  };

  DemoJson _qaView(String cid) {
    final qa = _qaOf(cid);
    final list =
        [
          for (final q in qa.questions)
            if (!w.student || !q.hidden) q,
        ]..sort((a, b) {
          if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
          if (a.votes != b.votes) return b.votes.compareTo(a.votes);
          return a.createdAt.compareTo(b.createdAt);
        });
    return {
      'open': qa.open,
      'opened_at': qa.open ? qa.openedAt : null,
      'questions': [for (final q in list) _qaQuestionJson(q, staff: !w.student)],
    };
  }

  void _simulateQa(String cid, _QaState qa) {
    qa.sim?.cancel();
    if (w.student || w.studentsOf(cid).isEmpty) return;
    final prompts = [
      w.t('這段重點期末考會考嗎？', 'Will this topic be on the final exam?'),
      w.t('可以再舉一個實際案例嗎？', 'Could you give one more real-world example?'),
    ];
    var step = 0;
    qa.sim = Timer.periodic(const Duration(milliseconds: 2500), (timer) {
      if (!qa.open || step >= 3) return timer.cancel();
      if (step < prompts.length) {
        final q = _QaQuestion(
          id: w._id('qa'),
          userId: 'demo-sim-$step',
          text: prompts[step],
          createdAt: w.now(),
          votes: 1 + w.random.nextInt(4),
        );
        qa.questions.add(q);
        w.push(cid, 'qa.question', _qaQuestionJson(q, staff: true));
      } else {
        final visible = qa.questions.where((q) => !q.hidden).toList();
        if (visible.isNotEmpty) {
          final target = visible.last;
          target.votes += 2;
          w.push(cid, 'qa.votes', {
            'votes': [
              {'id': target.id, 'votes': target.votes},
            ],
          });
        }
      }
      step++;
    });
  }

  DemoAnswer _setQa(String cid, DemoJson body) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final qa = _qaOf(cid);
    final open = body['open'] == true;
    final was = qa.open;
    qa.open = open;
    if (open && !was) {
      qa.openedAt = w.now();
      _simulateQa(cid, qa);
    } else if (!open) {
      qa.sim?.cancel();
    }
    if (was != open) w.push(cid, 'qa.state', {'open': open, 'opened_at': open ? qa.openedAt : null, 'cleared': false});
    return (200, _qaView(cid));
  }

  DemoAnswer _clearQa(String cid) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final qa = _qaOf(cid);
    qa.sim?.cancel();
    qa.teacherTimer?.cancel();
    qa
      ..open = false
      ..openedAt = null
      ..questions.clear();
    w.push(cid, 'qa.state', {'open': false, 'opened_at': null, 'cleared': true});
    return (200, _qaView(cid));
  }

  DemoAnswer _askQa(String cid, DemoJson body) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final qa = _qaOf(cid);
    if (!qa.open) return DemoWorld._refusal(409, 'qa.errClosed');
    final text = _filled(body['text']);
    if (text == null || text.runes.length > 200) {
      return DemoWorld._refusal(400, 'common.errValidation', {'text': 'qa.validation.text'});
    }
    final q = _QaQuestion(id: w._id('qa'), userId: _meId, text: text, createdAt: w.now());
    qa.questions.add(q);
    w.push(cid, 'qa.question', {
      'id': q.id,
      'text': q.text,
      'created_at': q.createdAt,
      'votes': q.votes,
      'answered': false,
      'pinned': false,
    });
    w.push(cid, 'qa.mine', {'id': q.id, 'mine': true});

    // In the student's view, the teacher marks one question answered after a beat.
    if (w.student) {
      qa.teacherTimer?.cancel();
      qa.teacherTimer = Timer(const Duration(seconds: 4), () {
        if (!qa.questions.contains(q) || q.answered) return;
        q.answered = true;
        w.push(cid, 'qa.question', _qaQuestionJson(q, staff: false));
      });
    }
    return (201, _qaQuestionJson(q, staff: false));
  }

  DemoAnswer _withdrawQa(String cid, String qid) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final qa = _qaOf(cid);
    final at = qa.questions.indexWhere((q) => q.id == qid && q.userId == _meId);
    if (at < 0) return DemoWorld._refusal(404, 'qa.errNotFound');
    qa.questions.removeAt(at);
    w.push(cid, 'qa.removed', {'id': qid});
    return DemoWorld._gone;
  }

  DemoAnswer _voteQa(String cid, String qid, DemoJson body) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final qa = _qaOf(cid);
    if (!qa.open) return DemoWorld._refusal(409, 'qa.errClosed');
    final q = qa.questions.where((x) => x.id == qid && !x.hidden).firstOrNull;
    if (q == null) return DemoWorld._refusal(404, 'qa.errNotFound');
    if (q.userId == _meId) return DemoWorld._refusal(409, 'qa.errOwnQuestion');
    final up = body['up'] == true;
    final changed = up ? q.voters.add(_meId) : q.voters.remove(_meId);
    if (changed) {
      q.votes = max(0, q.votes + (up ? 1 : -1));
      w.push(cid, 'qa.voted', {'id': q.id, 'voted': up});
      w.push(cid, 'qa.votes', {
        'votes': [
          {'id': q.id, 'votes': q.votes},
        ],
      });
    }
    return (200, _qaQuestionJson(q, staff: false));
  }

  DemoAnswer _moderateQa(String cid, String qid, DemoJson body) {
    if (_checkActiveCourse(cid) case final err?) return err;
    final qa = _qaOf(cid);
    final q = qa.questions.where((x) => x.id == qid).firstOrNull;
    if (q == null) return DemoWorld._refusal(404, 'qa.errNotFound');
    final wasHidden = q.hidden;
    if (body['answered'] is bool) q.answered = body['answered'] as bool;
    if (body['pinned'] is bool) q.pinned = body['pinned'] as bool;
    if (body['hidden'] is bool) q.hidden = body['hidden'] as bool;
    if (q.hidden && !wasHidden && w.student) {
      w.push(cid, 'qa.removed', {'id': q.id});
    } else {
      w.push(cid, 'qa.question', _qaQuestionJson(q, staff: !w.student));
    }
    return (200, _qaQuestionJson(q, staff: true));
  }

  // ── numeric parametric helpers ────────────────────────────

  static final _placeholderRe = RegExp(r'\{\{\s*([A-Za-z_]\w*)\s*\}\}');

  static int _hash32(String text) {
    var h = 0x811c9dc5;
    for (var i = 0; i < text.length; i++) {
      h = ((h ^ text.codeUnitAt(i)) * 0x01000193) & 0xffffffff;
    }
    h = ((h ^ (h >> 16)) * 0x85ebca6b) & 0xffffffff;
    h = ((h ^ (h >> 13)) * 0xc2b2ae35) & 0xffffffff;
    return (h ^ (h >> 16)) & 0xffffffff;
  }

  static Map<String, num> _drawValues(DemoJson spec, String seed) {
    final out = <String, num>{};
    for (final v in _asMaps(spec['variables'])) {
      final name = _asStr(v['name']);
      final lo = _asDouble(v['min']), hi = _asDouble(v['max']), step = _asDouble(v['step']);
      final dec = (_asInt(v['decimals']) ?? 0).clamp(0, 6);
      if (name == null || lo == null || hi == null || step == null || step <= 0 || hi < lo) continue;
      final count = max(1, ((hi - lo) / step + 1e-9).floor() + 1);
      final raw = lo + (_hash32('$seed:$name') % count) * step;
      final val = double.parse(raw.toStringAsFixed(dec));
      out[name] = dec == 0 ? val.round() : val;
    }
    return out;
  }

  static String _fillPrompt(String prompt, DemoJson spec, Map<String, num> values) {
    final decs = {
      for (final v in _asMaps(spec['variables']))
        if (v['name'] is String) v['name'] as String: (_asInt(v['decimals']) ?? 0).clamp(0, 6),
    };
    return prompt.replaceAllMapped(_placeholderRe, (m) {
      final name = m.group(1)!;
      final x = values[name];
      final d = decs[name];
      if (x == null || d == null) return m.group(0)!;
      return x.toDouble().toStringAsFixed(d);
    });
  }

  static double? _expectedAnswer(DemoJson spec, Map<String, num> values) {
    final formula = _asStr(spec['formula']);
    if (formula == null || formula.trim().isEmpty) return null;
    final val = _FormulaParser(formula, values).parse();
    if (val == null || !val.isFinite) return null;
    final rounded = double.parse(val.toStringAsPrecision(12));
    return rounded == 0 ? 0.0 : rounded;
  }

  static bool _isWithin(double answer, double expected, DemoJson tolerance) {
    final mode = _asStr(tolerance['mode']) ?? 'rel';
    final value = _asDouble(tolerance['value']) ?? 0.0;
    final size = expected.abs();
    final allowed = mode == 'abs' ? value : value * size;
    final slack = max(1e-9, 1e-9 * size);
    return (answer - expected).abs() <= allowed + slack;
  }
}

// ── internal state holders ────────────────────────────────

class _Sheet {
  _Sheet(this.data, this.records);
  final DemoJson data;
  final Map<String, DemoJson> records;
  Timer? checkIns;
  Timer? autoClose;
  Timer? settle;

  void cancelTimers() {
    checkIns?.cancel();
    autoClose?.cancel();
    settle?.cancel();
  }
}

class _ExamDraft {
  _ExamDraft({required this.answers, required this.savedAt, required this.seq});
  final List<DemoJson> answers;
  final int savedAt;
  final int seq;

  DemoJson toJson() => {'answers': answers, 'saved_at': savedAt, 'seq': seq};
}

class _ActivityRun {
  _ActivityRun(this.runNo);
  final int runNo;
  final answers = <DemoJson>[];
  final submissions = <String, DemoJson>{};
  final drafts = <String, _ExamDraft>{};
  final monitorEvents = <DemoJson>[];
  final awaySince = <String, int>{};

  /// By student, then question: about how long it was worked on, and how often its answer changed.
  final itemActivity = <String, Map<Object?, ({int ms, int changes})>>{};

  /// The totals of a report, unless lower than those before.
  void keepItemActivity(String uid, List<DemoJson> items) {
    final next = {for (final i in items) i['item_id']: (ms: LiveDesk._asInt(i['ms']) ?? 0, changes: LiveDesk._asInt(i['changes']) ?? 0)};
    (int, int) sum(Map<Object?, ({int ms, int changes})>? m) =>
        (m ?? const {}).values.fold((0, 0), (n, i) => (n.$1 + i.ms, n.$2 + i.changes));
    final (ms, changes) = sum(next);
    final (msBefore, changesBefore) = sum(itemActivity[uid]);
    if (ms > msBefore || (ms == msBefore && changes > changesBefore)) itemActivity[uid] = next;
  }

  /// Items everyone was given full marks for, those who left them blank too.
  final fullCredit = <String>{};

  /// The recorded exam as it was sat, not opened again by the visitor.
  bool recorded = false;
  int? discussionEndsAt;
  int? heldAt;
  Timer? revote;
  Timer? answering;
  Timer? autoClose;
  Timer? studentClose;
  Timer? settle;

  void cancelTimers() {
    answering?.cancel();
    autoClose?.cancel();
    studentClose?.cancel();
    revote?.cancel();
    settle?.cancel();
  }
}

class _FeedbackState {
  _FeedbackState({this.open = false, this.openedAt, this.round = 0, List<DemoJson>? trend}) : trend = trend ?? [];
  bool open;
  int? openedAt;
  int round;
  final votes = <String, ({String choice, int at})>{};
  final List<DemoJson> trend;
  Timer? sim;
}

class _PulseState {
  _PulseState({this.round = 0, List<DemoJson>? results}) : results = results ?? [];
  int round;
  int? endsAt;
  final answers = <String, DemoJson>{};
  final List<DemoJson> results;
  Timer? endTimer;
  Timer? sim;
}

class _QaQuestion {
  _QaQuestion({
    required this.id,
    required this.userId,
    required this.text,
    required this.createdAt,
    this.votes = 0,
    this.answered = false,
    this.pinned = false,
    this.hidden = false,
  });
  final String id;
  final String userId;
  final String text;
  final int createdAt;
  int votes;
  final voters = <String>{};
  bool answered;
  bool pinned;
  bool hidden;
}

class _QaState {
  _QaState({this.open = false, this.openedAt, List<_QaQuestion>? questions}) : questions = questions ?? [];
  bool open;
  int? openedAt;
  final List<_QaQuestion> questions;
  Timer? sim;
  Timer? teacherTimer;
}

/// Recursive-descent evaluator for parametric numeric formulas (`+ - * / ^`, functions, `pi`, `e`, variables).
class _FormulaParser {
  _FormulaParser(String text, this._vars) : _tokens = _tokenize(text);

  static final _tokenRe = RegExp(r'\s*(?:\d+(?:\.\d*)?(?:[eE][+-]?\d+)?|\.\d+|[A-Za-z_]\w*|\S)');
  static List<String> _tokenize(String text) => [for (final m in _tokenRe.allMatches(text)) m.group(0)!.trim()];

  final List<String> _tokens;
  final Map<String, num> _vars;
  int _at = 0;
  int _depth = 0;

  double? parse() {
    try {
      final value = _sum();
      return _at == _tokens.length && value.isFinite ? value : null;
    } on FormatException {
      return null;
    }
  }

  bool _eat(String t) {
    if (_at < _tokens.length && _tokens[_at] == t) {
      _at++;
      return true;
    }
    return false;
  }

  void _need(String t) {
    if (!_eat(t)) throw const FormatException('syntax');
  }

  double _sum() {
    if (++_depth > 30) throw const FormatException('depth');
    var v = _product();
    while (true) {
      if (_eat('+')) {
        v += _product();
      } else if (_eat('-')) {
        v -= _product();
      } else {
        break;
      }
    }
    _depth--;
    return v;
  }

  double _product() {
    var v = _signed();
    while (true) {
      if (_eat('*')) {
        v *= _signed();
      } else if (_eat('/')) {
        v /= _signed();
      } else {
        break;
      }
    }
    return v;
  }

  double _signed() {
    if (++_depth > 30) throw const FormatException('depth');
    final double v;
    if (_eat('-')) {
      v = -_signed();
    } else if (_eat('+')) {
      v = _signed();
    } else {
      v = _power();
    }
    _depth--;
    return v;
  }

  double _power() {
    final base = _atom();
    if (!_eat('^')) return base;
    return pow(base, _signed()).toDouble();
  }

  double _atom() {
    if (_at >= _tokens.length) throw const FormatException('eof');
    final tok = _tokens[_at++];
    if (tok == '(') {
      final inner = _sum();
      _need(')');
      return inner;
    }
    final numVal = double.tryParse(tok);
    if (numVal != null) return numVal;
    if (_vars.containsKey(tok)) return _vars[tok]!.toDouble();
    if (tok == 'pi') return pi;
    if (tok == 'e') return e;
    _need('(');
    final args = <double>[_sum()];
    while (_eat(',')) {
      args.add(_sum());
    }
    _need(')');
    return _apply(tok, args);
  }

  static double _apply(String fn, List<double> a) => switch ((fn, a.length)) {
    ('sqrt', 1) => sqrt(a[0]),
    ('abs', 1) => a[0].abs(),
    ('ln', 1) => log(a[0]),
    ('log', 1) => log(a[0]) / ln10,
    ('exp', 1) => exp(a[0]),
    ('sin', 1) => sin(a[0]),
    ('cos', 1) => cos(a[0]),
    ('tan', 1) => tan(a[0]),
    ('asin', 1) => asin(a[0]),
    ('acos', 1) => acos(a[0]),
    ('atan', 1) => atan(a[0]),
    ('round', 1) => a[0].roundToDouble(),
    ('floor', 1) => a[0].floorToDouble(),
    ('ceil', 1) => a[0].ceilToDouble(),
    ('min', 2) => min(a[0], a[1]),
    ('max', 2) => max(a[0], a[1]),
    _ => throw const FormatException('fn'),
  };
}
