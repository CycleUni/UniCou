part of '../demo_world.dart';

/// Courses and the people in them: made, joined, copied, archived; students, staff and groups.
class _CourseDesk {
  _CourseDesk(this.w);
  final DemoWorld w;

  // ── per-course & transient state ──────────────────────────

  static const _joinableCode = 'DEMO2026';
  static const _joinableId = 'demo-course-joinable';
  static const _codeAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  DemoJson? _joinableCourse;
  final _leftCourses = <String, DemoJson>{};
  final _withdrawn = <String, List<DemoJson>>{};
  final _staffMap = <String, List<DemoJson>>{};
  final _groupsMap = <String, List<DemoJson>>{};
  final _freezes = <String, List<DemoJson>>{};
  final _savedRosters = <String, ({List<DemoJson> rows, int savedAt})>{};
  final _diffs = <String, List<DemoJson>>{};
  final _imports = <String, DemoJson>{};

  // ── routes ────────────────────────────────────────────────

  late final Map<String, DemoHandler> routes = {
    // Courses.
    'POST /courses': _createCourse,
    'POST /courses/sample': _createSample,
    'DELETE /courses/:cid/sample': _deleteSample,
    'POST /courses/join': _joinCourse,
    'DELETE /courses/:cid': _deleteCourse,
    'PATCH /courses/:cid': _patchCourse,
    'POST /courses/:cid/leave': _leaveCourse,
    'POST /courses/:cid/archive': (r) => _setArchived(r.p[0], true),
    'POST /courses/:cid/unarchive': (r) => _setArchived(r.p[0], false),
    'POST /courses/:cid/copy': _copyCourse,
    'POST /courses/:cid/copy-activities': _copyActivities,
    'GET /courses/:cid/question-sources': _questionSources,
    'POST /courses/:cid/question-picks': _pickQuestions,
    'POST /courses/:cid/join-code': _resetJoinCode,
    'DELETE /courses/:cid/join-code': _disableJoinCode,
    'PUT /courses/:cid/meetings': _putMeetings,
    'PUT /courses/:cid/periods': _putPeriods,
    'DELETE /courses/:cid/periods': _deletePeriods,

    // People.
    'GET /courses/:cid/members': _listMembers,
    'POST /courses/:cid/members': _addMember,
    'PATCH /courses/:cid/members/:uid': _patchMember,
    'DELETE /courses/:cid/members/:uid': _removeMember,
    'POST /courses/:cid/members/reorder': _reorderMembers,
    'PATCH /courses/:cid/members/:uid/student-no': _setStudentNo,
    'POST /courses/:cid/invites/renew': (r) => _renewInvites(r.p[0]),
    'POST /courses/:cid/members/:uid/invite/renew': (r) => _renewInvites(r.p[0], uid: r.p[1]),
    'POST /courses/:cid/roster-imports': _previewImport,
    'POST /roster-imports/:id/commit': _commitImport,
    'POST /roster-imports/:id/confirm-numbers': _confirmNumbers,
    'GET /courses/:cid/roster-list': _getRosterList,
    'PUT /courses/:cid/roster-list': _putRosterList,
    'DELETE /courses/:cid/roster-list': _deleteRosterList,
    'GET /courses/:cid/roster-diffs': _getRosterDiffs,
    'GET /courses/:cid/roster-freeze': (r) => _getFreeze(r.p[0]),
    'POST /courses/:cid/roster-freeze': (r) => _freezeRoster(r.p[0]),
    'DELETE /courses/:cid/roster-freeze': (r) => _unfreezeRoster(r.p[0]),

    // Staff & groups.
    'GET /courses/:cid/staff': _listStaff,
    'GET /courses/:cid/tas': _listTas,
    'POST /courses/:cid/tas': _addTa,
    'DELETE /courses/:cid/tas/:uid': _removeTa,
    'POST /courses/:cid/teachers': _addTeacher,
    'DELETE /courses/:cid/teachers/:uid': _removeTeacher,
    'GET /courses/:cid/groups': _listGroups,
    'POST /courses/:cid/groups': _createGroup,
    'POST /courses/:cid/groups/auto': _autoGroups,
    'DELETE /courses/:cid/groups': _disbandGroups,
    'PATCH /groups/:id': _updateGroup,
    'DELETE /groups/:id': _deleteGroup,
    'PUT /groups/:id/members': _setGroupMembers,

    // Me & early warning.
    'POST /reports': _createReport,
    'POST /me/blocks': _blockUser,
    'POST /me/friends/requests': _requestFriend,
    'POST /courses/:cid/early-warning/handoff': _earlyWarningHandoff,
  };

  // ── terms & dates helpers ─────────────────────────────────

  static const _tzOffsets = {
    'tw': 8 * DemoWorld._hour,
    'hk': 8 * DemoWorld._hour,
    'cn': 8 * DemoWorld._hour,
    'jp': 9 * DemoWorld._hour,
    'kr': 9 * DemoWorld._hour,
    'us': -5 * DemoWorld._hour,
    'au': 10 * DemoWorld._hour,
    'uk': 0,
  };

  int _dayStart(String region, String isoDate, {int afterDays = 0}) {
    final parts = isoDate.split('-').map(int.tryParse).toList();
    final y = parts.isNotEmpty ? (parts[0] ?? 1970) : 1970;
    final m = parts.length > 1 ? (parts[1] ?? 1) : 1;
    final d = parts.length > 2 ? (parts[2] ?? 1) : 1;
    final off = _tzOffsets[region] ?? DemoWorld._taipei;
    return DateTime.utc(y, m, d + afterDays).millisecondsSinceEpoch - off;
  }

  DemoJson? _termFor(String region, String? code, int at) {
    final cur = DemoWorld.twTermAt(at, 0);
    final nxt = DemoWorld.twTermAt(at, 1);
    if (code == null || code == cur['code']) return cur;
    if (code == nxt['code']) return nxt;
    final m = RegExp(r'^(\d{2,3})-?([12])$').firstMatch(code.trim());
    if (m != null) {
      final y = int.parse(m.group(1)!) + 1911;
      final n = int.parse(m.group(2)!);
      return DemoWorld._twTerm(y, n);
    }
    return cur;
  }

  DemoAnswer? _computeDates(DemoJson body, {String? fallbackRegion, required int at, required DemoJson out}) {
    final region = (body['region'] as String?) ?? fallbackRegion ?? 'tw';
    final mode = (body['date_mode'] as String?) ?? (body['semester'] != null ? 'term' : 'term');
    if (mode == 'term') {
      final term = _termFor(region, body['semester'] as String?, at)!;
      out.addAll({
        'date_mode': 'term',
        'region': region,
        'semester': body['semester'] ?? term['code'],
        'starts_at': term['starts_at'],
        'ends_at': term['ends_at'],
      });
      return null;
    }
    if (mode == 'range') {
      final start = body['start_date'] as String?;
      final end = body['end_date'] as String?;
      if (start == null || end == null) {
        return DemoWorld._refusal(400, 'common.errValidation', {'start_date': 'courses.validation.dateRequired'});
      }
      if (end.compareTo(start) < 0) {
        return DemoWorld._refusal(400, 'common.errValidation', {'end_date': 'courses.validation.dateOrder'});
      }
      final sMs = _dayStart(region, start);
      final eMs = _dayStart(region, end, afterDays: 1);
      if (eMs <= at) {
        return DemoWorld._refusal(400, 'common.errValidation', {'end_date': 'courses.validation.dateEnded'});
      }
      out.addAll({'date_mode': 'range', 'region': region, 'semester': null, 'starts_at': sMs, 'ends_at': eMs});
      return null;
    }
    if (mode == 'open') {
      final start = body['start_date'] as String?;
      out.addAll({
        'date_mode': 'open',
        'region': region,
        'semester': null,
        'starts_at': start == null ? null : _dayStart(region, start),
        'ends_at': null,
      });
      return null;
    }
    return DemoWorld._refusal(400, 'common.errValidation', {'date_mode': 'courses.validation.dateModeInvalid'});
  }

  String _newJoinCode() {
    final buf = StringBuffer();
    for (var i = 0; i < 6; i++) {
      buf.write(_codeAlphabet[w.random.nextInt(_codeAlphabet.length)]);
    }
    return buf.toString();
  }

  DemoJson _copyPeriods(DemoJson p) => {
    'source': p['source'] ?? 'school',
    'periods': [for (final row in (p['periods'] as List)) DemoJson.from(row as Map)],
  };

  List<DemoJson> _deriveMeetings(List<dynamic> raw, DemoJson periodsTable) {
    final periods = (periodsTable['periods'] as List).cast<DemoJson>();
    final out = <DemoJson>[];
    for (final m in raw) {
      final mm = m as Map;
      final weekday = (mm['weekday'] as num).toInt();
      final from = (mm['period_from'] as num).toInt();
      final to = (mm['period_to'] as num).toInt();
      final loc = mm['location'] is String && (mm['location'] as String).trim().isNotEmpty ? (mm['location'] as String).trim() : null;
      out.add({
        'id': (mm['id'] is String && (mm['id'] as String).isNotEmpty) ? mm['id'] : w._id('m'),
        'weekday': weekday,
        'period_from': from,
        'period_to': to,
        'start_time': periods[from]['start_time'],
        'end_time': periods[to]['end_time'],
        'from_label': periods[from]['label'],
        'to_label': periods[to]['label'],
        'location': loc,
      });
    }
    out.sort((a, b) {
      final dw = (a['weekday'] as int).compareTo(b['weekday'] as int);
      return dw != 0 ? dw : (a['period_from'] as int).compareTo(b['period_from'] as int);
    });
    return out;
  }

  /// Courses the visitor made, waiting for their first students.
  final _waiting = <String>{};

  /// The class joins with the code, a few at a time, so that a new course can be taught at once.
  void _letIn(String cid) {
    if (w.student || !_waiting.remove(cid)) return;
    final class_ = w.roster.take(24).toList();
    Timer.periodic(const Duration(milliseconds: 1500), (timer) {
      final c = w.courses[cid];
      final open = c != null && c['archived_at'] == null && c['join_code_enabled'] == true && !_isFrozen(cid);
      if (!open || class_.isEmpty) return timer.cancel();
      final list = w.studentsOf(cid);
      for (final s in class_.take(4).toList()) {
        class_.remove(s);
        if (list.any((m) => m['user_id'] == s['user_id'])) continue;
        list.add({...s, 'seat_no': list.length + 1, 'joined_via': 'code', 'joined_at': w.now()});
      }
      _syncStudentCount(cid);
      w.push(cid, 'course.changed', {'course_id': cid, 'scope': 'roster'});
    });
  }

  void _syncStudentCount(String cid) {
    final c = w.courses[cid];
    if (c != null) c['student_count'] = w.studentsOf(cid).length;
  }

  // ── 1. Courses ────────────────────────────────────────────

  DemoAnswer _createCourse(DemoRequest r) {
    final title = (r.body['title'] as String? ?? '').trim();
    if (title.isEmpty) return DemoWorld._refusal(400, 'common.errValidation', {'title': 'courses.validation.titleRequired'});
    final t = w.now();
    final id = w._id('course');
    final course = <String, dynamic>{
      'id': id,
      'title': title,
      'school_managed': false,
      'created_at': t,
      'updated_at': t,
      'role': 'owner',
      'is_primary': true,
      'visible_to_students': true,
      'student_history_enabled': true,
      'archived_at': null,
      'is_sample': false,
      'owner_name': w.me['display_name'],
      'periods': _copyPeriods(w._periods),
      'meetings': <DemoJson>[],
      'description': r.body['description'],
      'rev': 0,
      'join_code': _newJoinCode(),
      'join_code_enabled': true,
      'student_count': 0,
    };
    if (_computeDates(r.body, at: t, out: course) case final err?) return err;
    w.courses[id] = course;
    w.members[id] = [];
    _waiting.add(id);
    _staffMap[id] = [
      {'user_id': w.me['id'], 'display_name': w.me['display_name'], 'email': w.me['email'], 'level': 'primary', 'added_at': t},
    ];
    return (201, w._detail(course));
  }

  DemoAnswer _createSample(DemoRequest _) {
    final existing = w.courses.values.where((c) => c['is_sample'] == true).firstOrNull;
    if (existing != null) return (200, w._detail(existing));
    final t = w.now();
    final id = w._id('sample');
    final term = DemoWorld.twTermAt(t, 0);
    final course = <String, dynamic>{
      'id': id,
      'title': w.t('範例課程', 'Sample course'),
      'semester': term['code'],
      'region': 'tw',
      'date_mode': 'term',
      'school_managed': false,
      'starts_at': term['starts_at'],
      'ends_at': term['ends_at'],
      'created_at': t,
      'updated_at': t,
      'role': 'owner',
      'is_primary': true,
      'visible_to_students': true,
      'student_history_enabled': true,
      'archived_at': null,
      'is_sample': true,
      'owner_name': w.me['display_name'],
      'periods': _copyPeriods(w._periods),
      'meetings': <DemoJson>[],
      'description': w.t(
        '這是系統建立的範例，裡面沒有任何學生。看完後可以在課程頁一鍵刪除。',
        'Made for you to look around in. Nobody is enrolled. Delete it from the course page when you are done.',
      ),
      'rev': 0,
      'join_code': null,
      'join_code_enabled': false,
      'student_count': 0,
    };
    w.courses[id] = course;
    w.members[id] = [];
    // Add sample activities so the bank is populated.
    final qId = w._id('activity');
    w._activities[qId] = {
      'id': qId,
      'course_id': id,
      'kind': 'question',
      'title': w.t('範例：單選題', 'Sample: single choice'),
      'status': 'ready',
      'answer_mode': 'individual',
      'folder_id': null,
      'item_type': 'single',
      'item_count': 1,
      'anonymous': false,
      'allow_revise': false,
      'revealed': false,
      'show_names': false,
      'opened_at': null,
      'closed_at': null,
      'run_no': 1,
      'rev': 0,
      'created_at': t,
      'response_count': null,
      'scheduled_open_at': null,
      'scheduled_close_at': null,
      'tags': <Object>[],
      'duration_sec': 60,
      'items': [
        w._item(qId, 'single', w.t('上課中想確認大家有沒有跟上，最適合用哪個功能？', 'You want to check that the class is following. Which fits best?'), [
          (w.t('出一題即時提問', 'Ask a live question'), true),
          (w.t('等期中考再說', 'Wait for the midterm'), false),
          (w.t('下課後寄信', 'Send an e-mail after class'), false),
        ]),
      ],
    };
    return (201, w._detail(course));
  }

  DemoAnswer _deleteSample(DemoRequest r) {
    final cid = r.p[0];
    final c = w.courses[cid];
    if (c == null) return DemoWorld._missing;
    if (c['is_sample'] != true) return DemoWorld._refusal(409, 'courses.errNotSample');
    if (w.studentsOf(cid).isNotEmpty) return DemoWorld._refusal(409, 'courses.errSampleHasMembers');
    _removeCourseState(cid);
    return DemoWorld._gone;
  }

  DemoJson _ensureJoinableCourse() {
    if (_joinableCourse != null) return _joinableCourse!;
    final t = w.now();
    final term = DemoWorld.twTermAt(t, 0);
    return _joinableCourse = {
      'id': _joinableId,
      'title': w.t('數位轉型專題', 'Digital transformation seminar'),
      'semester': term['code'],
      'region': 'tw',
      'date_mode': 'term',
      'school_managed': false,
      'starts_at': term['starts_at'],
      'ends_at': term['ends_at'],
      'created_at': t - 10 * DemoWorld._day,
      'updated_at': t - 2 * DemoWorld._day,
      'role': 'student',
      'is_primary': false,
      'visible_to_students': true,
      'student_history_enabled': true,
      'archived_at': null,
      'is_sample': false,
      'owner_name': w.t('林志明', 'Chih-Ming Lin'),
      'periods': _copyPeriods(w._periods),
      'meetings': [w._meeting('demo-m-join', 4, 5, 6, w.t('綜合大樓 202', 'General Bldg 202'))],
      'description': w.t('歡迎使用課程代碼 DEMO2026 加入體驗。', 'Join with code DEMO2026 to try out joining a course.'),
      'rev': 0,
      'join_code': _joinableCode,
      'join_code_enabled': true,
      'student_count': 15,
    };
  }

  DemoAnswer _joinCourse(DemoRequest r) {
    final raw = (r.body['code'] as String? ?? '').trim().toUpperCase();
    if (raw.isEmpty) return DemoWorld._refusal(400, 'common.errValidation', {'code': 'courses.validation.joinCodeFormat'});
    DemoJson? target;
    if (raw == _joinableCode) {
      target = w.courses[_joinableId] ?? _leftCourses[_joinableId] ?? _ensureJoinableCourse();
    } else {
      target =
          w.courses.values.where((c) => c['join_code_enabled'] == true && (c['join_code'] as String?)?.toUpperCase() == raw).firstOrNull ??
          _leftCourses.values.where((c) => c['join_code_enabled'] == true && (c['join_code'] as String?)?.toUpperCase() == raw).firstOrNull;
    }
    if (target == null) return DemoWorld._refusal(404, 'courses.errJoinCodeInvalid');
    final cid = target['id'] as String;
    final alreadyIn =
        w.courses.containsKey(cid) &&
        (cid != _joinableId ? (!w.student || w.studentsOf(cid).any((m) => m['user_id'] == w.me['id'])) : true);
    if (alreadyIn) return (200, {'course_id': cid, 'already_member': true});
    if (target['archived_at'] != null) return DemoWorld._refusal(409, 'courses.errArchived');

    _leftCourses.remove(cid);
    w.courses[cid] = target;
    w.members[cid] ??= [for (final s in w.roster.take((target['student_count'] as num?)?.toInt() ?? 0)) DemoJson.from(s)];
    final list = w.studentsOf(cid);
    if (!list.any((m) => m['user_id'] == w.me['id'])) {
      var studentNo = (r.body['student_no'] as String?)?.trim();
      var fallback = w.me['default_student_no'] as String?;
      // Somebody holds it already: they join without one (SDD §22.69).
      if (studentNo != null && studentNo.isNotEmpty && _holds(list, studentNo)) studentNo = fallback = null;
      if (fallback != null && _holds(list, fallback)) fallback = null;
      list.add({
        'user_id': w.me['id'],
        'display_name': w.me['display_name'],
        'email': w.me['email'],
        'student_no': (studentNo != null && studentNo.isNotEmpty) ? studentNo : fallback,
        'student_no_state': (studentNo != null && studentNo.isNotEmpty)
            ? 'claimed'
            : fallback != null
            ? 'confirmed'
            : null,
        'seat_no': list.length + 1,
        'course_role': 'student',
        'joined_via': 'join_code',
        'auditing': false,
        'activated': true,
        'invite_expires_at': null,
        'joined_at': w.now(),
      });
    }
    _syncStudentCount(cid);
    return (201, {'course_id': cid, 'already_member': false});
  }

  DemoAnswer _deleteCourse(DemoRequest r) {
    final cid = r.p[0];
    if (cid == DemoWorld.cid) return DemoWorld._refusal(403, 'client.errDemoReadOnly');
    final c = w.courses[cid];
    if (c == null) return DemoWorld._missing;
    if (c['role'] != 'owner' || c['is_primary'] != true) return DemoWorld._refusal(403, 'courses.errPrimaryOnly');
    _removeCourseState(cid);
    return DemoWorld._gone;
  }

  void _removeCourseState(String cid) {
    w.courses.remove(cid);
    w.members.remove(cid);
    w._activities.removeWhere((_, a) => a['course_id'] == cid);
    w._folders.removeWhere((f) => f['course_id'] == cid);
    w._announcements.removeWhere((a) => a['course_id'] == cid);
    w._topics.removeWhere((t) => t['course_id'] == cid);
    w._reports.removeWhere((x) => x['course_id'] == cid);
    _staffMap.remove(cid);
    _groupsMap.remove(cid);
    _freezes.remove(cid);
    _savedRosters.remove(cid);
    _diffs.remove(cid);
  }

  DemoAnswer _patchCourse(DemoRequest r) {
    final cid = r.p[0];
    final c = w.courses[cid];
    if (c == null) return DemoWorld._missing;
    if (r.body['rev'] != null && r.body['rev'] != c['rev']) return DemoWorld._conflict;
    if (r.body['title'] is String) c['title'] = (r.body['title'] as String).trim();
    if (r.body.containsKey('description')) c['description'] = r.body['description'];
    if (r.body['visible_to_students'] is bool) c['visible_to_students'] = r.body['visible_to_students'];
    if (r.body['student_history_enabled'] is bool) c['student_history_enabled'] = r.body['student_history_enabled'];
    if (r.body['date_mode'] != null || r.body['semester'] != null || r.body['region'] != null) {
      if (_computeDates(r.body, fallbackRegion: c['region'] as String?, at: w.now(), out: c) case final err?) return err;
    }
    c['rev'] = (c['rev'] as int? ?? 0) + 1;
    c['updated_at'] = w.now();
    return (200, w._detail(c));
  }

  DemoAnswer _leaveCourse(DemoRequest r) {
    final cid = r.p[0];
    final c = w.courses[cid];
    if (c == null) return DemoWorld._missing;
    if (_isFrozen(cid)) return DemoWorld._refusal(409, 'roster.errFrozen');
    final uid = w.me['id'] as String;
    w.studentsOf(cid).removeWhere((m) => m['user_id'] == uid);
    _settleConflicts(cid);
    for (final g in _groupsOf(cid)) {
      (g['members'] as List).removeWhere((m) => (m as Map)['user_id'] == uid);
    }
    _syncStudentCount(cid);
    _leftCourses[cid] = c;
    w.courses.remove(cid);
    return DemoWorld._gone;
  }

  DemoAnswer _setArchived(String cid, bool archived) {
    final c = w.courses[cid];
    if (c == null) return DemoWorld._missing;
    c['archived_at'] = archived ? (c['archived_at'] ?? w.now()) : null;
    c['updated_at'] = w.now();
    return (200, w._detail(c));
  }

  DemoAnswer _copyCourse(DemoRequest r) {
    final srcId = r.p[0];
    final src = w.courses[srcId];
    if (src == null) return DemoWorld._missing;
    final title = (r.body['title'] as String? ?? '').trim();
    if (title.isEmpty) return DemoWorld._refusal(400, 'common.errValidation', {'title': 'courses.validation.titleRequired'});
    final t = w.now();
    final newId = w._id('course');
    final course = <String, dynamic>{
      'id': newId,
      'title': title,
      'school_managed': false,
      'created_at': t,
      'updated_at': t,
      'role': 'owner',
      'is_primary': true,
      'visible_to_students': src['visible_to_students'] ?? true,
      'student_history_enabled': src['student_history_enabled'] ?? true,
      'archived_at': null,
      'is_sample': false,
      'owner_name': w.me['display_name'],
      'periods': _copyPeriods(src['periods'] as DemoJson),
      'meetings': <DemoJson>[],
      'description': r.body['description'] ?? src['description'],
      'rev': 0,
      'join_code': _newJoinCode(),
      'join_code_enabled': true,
      'student_count': 0,
    };
    if (_computeDates(r.body, fallbackRegion: src['region'] as String?, at: t, out: course) case final err?) return err;
    w.courses[newId] = course;
    w.members[newId] = [];
    _waiting.add(newId);

    // Copy non-auto-dated folders.
    final folderMap = <String, String>{};
    var copiedFolders = 0;
    for (final f in w._folders.where((x) => x['course_id'] == srcId && x['auto_date'] == null).toList()) {
      final fid = w._id('folder');
      folderMap[f['id'] as String] = fid;
      w._folders.add({...f, 'id': fid, 'course_id': newId, 'created_at': t});
      copiedFolders++;
    }

    // Copy activities.
    var copiedActivities = 0;
    final srcActivities = w._activities.values.where((a) => a['course_id'] == srcId).toList();
    for (final a in srcActivities) {
      final aid = w._id('activity');
      w._activities[aid] = _clonedActivity(a, aid, newId, a['folder_id'] == null ? null : folderMap[a['folder_id']], t);
      copiedActivities++;
    }
    w._alertSettings[newId] = DemoJson.from(w._alertSettingsOf(srcId))..['rev'] = 0;
    w._schemes[newId] = DemoJson.from(w._schemeOf(srcId))..['rev'] = 1;

    return (
      201,
      {
        'status': 'done',
        'course': w._detail(course),
        'copied': {'folders': copiedFolders, 'activities': copiedActivities, 'assignments': 0, 'files': 0, 'files_missing': 0},
        'seb_not_copied': srcActivities.where((a) => DemoExam.byId(a['id'] as String)?.locked ?? false).length,
      },
    );
  }

  DemoJson _clonedActivity(DemoJson a, String newId, String targetCid, Object? folderId, int t) => {
    ...a,
    'id': newId,
    'course_id': targetCid,
    'folder_id': folderId,
    'status': a['status'] == 'draft' ? 'draft' : 'ready',
    'opened_at': null,
    'closed_at': null,
    'ends_at': null,
    'response_count': null,
    'submission_count': null,
    'run_no': 1,
    'rev': 0,
    'created_at': t,
    'items': [
      for (final it in DemoWorld._rows(a, 'items'))
        {
          ...it,
          'id': w._id('item'),
          'options': [
            for (final o in DemoWorld._rows(it, 'options')) {...o, 'id': w._id('option')},
          ],
        },
    ],
  };

  DemoAnswer _copyActivities(DemoRequest r) {
    final targetCid = r.p[0];
    if (w.courses[targetCid] == null) return DemoWorld._missing;
    final srcCid = r.body['source_course_id'] as String?;
    if (srcCid == null || w.courses[srcCid] == null) return DemoWorld._missing;
    final ids = [for (final x in (r.body['activity_ids'] as List? ?? const [])) '$x'];
    if (ids.isEmpty) {
      return DemoWorld._refusal(400, 'common.errValidation', {'activity_ids': 'courses.validation.copyNothingSelected'});
    }
    final folderId = r.body['folder_id'];
    final t = w.now();
    final created = <DemoJson>[];
    for (final id in ids) {
      final src = w._activities[id];
      if (src == null || src['course_id'] != srcCid) {
        return DemoWorld._refusal(400, 'common.errValidation', {'activity_ids': 'courses.validation.copyActivityNotFound'});
      }
      final newId = w._id('activity');
      w._activities[newId] = _clonedActivity(src, newId, targetCid, folderId, t);
      created.add({'id': newId});
    }
    return (201, {'results': created});
  }

  DemoAnswer _questionSources(DemoRequest r) {
    final targetCid = r.p[0];
    if (w.courses[targetCid] == null) return DemoWorld._missing;
    return (
      200,
      {
        'results': [
          for (final c in w.courses.values)
            if (c['id'] != targetCid && (c['role'] == 'owner' || c['role'] == 'ta'))
              {'id': c['id'], 'title': c['title'], 'semester': c['semester'], 'archived': c['archived_at'] != null},
        ],
      },
    );
  }

  DemoAnswer _pickQuestions(DemoRequest r) {
    final targetCid = r.p[0];
    if (w.courses[targetCid] == null) return DemoWorld._missing;
    final srcCid = r.body['source_course_id'] as String?;
    if (srcCid == null || w.courses[srcCid] == null) return DemoWorld._missing;
    if (srcCid == targetCid) {
      return DemoWorld._refusal(400, 'common.errValidation', {'source_course_id': 'courses.validation.pickSameCourse'});
    }
    final itemIds = [for (final x in (r.body['item_ids'] as List? ?? const [])) '$x'];
    if (itemIds.isEmpty) {
      return DemoWorld._refusal(400, 'common.errValidation', {'item_ids': 'courses.validation.copyNothingSelected'});
    }
    final byItemId = <String, ({DemoJson activity, DemoJson item})>{};
    for (final a in w._activities.values) {
      if (a['course_id'] != srcCid) continue;
      for (final it in DemoWorld._rows(a, 'items')) {
        byItemId[it['id'] as String] = (activity: a, item: it);
      }
    }
    final picked = <DemoJson>[];
    for (final id in itemIds) {
      final hit = byItemId[id];
      if (hit == null) {
        return DemoWorld._refusal(400, 'common.errValidation', {'item_ids': 'courses.validation.pickItemNotFound'});
      }
      final a = hit.activity;
      final it = hit.item;
      picked.add({
        'type': it['type'],
        'prompt': it['prompt'],
        'max_chars': it['max_chars'] ?? 1000,
        'require_image': it['require_image'] ?? false,
        'allow_other': it['allow_other'] ?? false,
        'media_file_id': it['media_file_id'],
        'points': a['kind'] == 'exam' ? it['points'] : null,
        'explanation_file_id': it['explanation_file_id'],
        'correct_text': it['type'] == 'text' && it['require_image'] != true ? it['correct_text'] : null,
        if (it['numeric'] != null) 'numeric': it['numeric'],
        if (it['teacher_note'] != null) 'teacher_note': it['teacher_note'],
        'options': [
          for (final o in DemoWorld._rows(it, 'options'))
            {
              'label': o['label'],
              'is_correct': o['is_correct'] == true,
              'media_file_id': o['media_file_id'],
              'misconception': o['misconception'],
            },
        ],
        'source': {'course_id': srcCid, 'activity_id': a['id'], 'activity_title': a['title'], 'item_id': it['id']},
      });
    }
    return (200, {'items': picked, 'files_copied': 0});
  }

  DemoAnswer _resetJoinCode(DemoRequest r) {
    final c = w.courses[r.p[0]];
    if (c == null) return DemoWorld._missing;
    final code = _newJoinCode();
    c
      ..['join_code'] = code
      ..['join_code_enabled'] = true
      ..['updated_at'] = w.now();
    return (200, {'join_code': code});
  }

  DemoAnswer _disableJoinCode(DemoRequest r) {
    final c = w.courses[r.p[0]];
    if (c == null) return DemoWorld._missing;
    c
      ..['join_code'] = null
      ..['join_code_enabled'] = false
      ..['updated_at'] = w.now();
    return DemoWorld._gone;
  }

  DemoAnswer _putMeetings(DemoRequest r) {
    final c = w.courses[r.p[0]];
    if (c == null) return DemoWorld._missing;
    final raw = r.body['meetings'] as List? ?? const [];
    final periodsTable = c['periods'] as DemoJson;
    final len = (periodsTable['periods'] as List).length;
    for (var i = 0; i < raw.length; i++) {
      final m = raw[i] as Map;
      final from = (m['period_from'] as num?)?.toInt() ?? -1;
      final to = (m['period_to'] as num?)?.toInt() ?? -1;
      if (from < 0 || from >= len) {
        return DemoWorld._refusal(400, 'common.errValidation', {'meetings.$i.period_from': 'courses.validation.meetingPeriodRange'});
      }
      if (to < from || to >= len) {
        return DemoWorld._refusal(400, 'common.errValidation', {'meetings.$i.period_to': 'courses.validation.meetingPeriodRange'});
      }
    }
    final derived = _deriveMeetings(raw, periodsTable);
    c['meetings'] = derived;
    c['updated_at'] = w.now();
    return (200, {'periods': periodsTable, 'meetings': derived});
  }

  DemoAnswer _putPeriods(DemoRequest r) {
    final c = w.courses[r.p[0]];
    if (c == null) return DemoWorld._missing;
    final rawPeriods = r.body['periods'] as List? ?? const [];
    final newPeriods = {
      'periods': [for (final p in rawPeriods) DemoJson.from(p as Map)],
      'source': 'course',
    };
    final rawMeetings = r.body['meetings'] as List?;
    final targetMeetings = rawMeetings ?? (c['meetings'] as List);
    for (final m in targetMeetings) {
      if (((m as Map)['period_to'] as num).toInt() >= rawPeriods.length) {
        return DemoWorld._refusal(400, 'common.errValidation', {'periods': 'courses.validation.periodsMeetingOutOfRange'});
      }
    }
    final derived = _deriveMeetings(targetMeetings, newPeriods);
    c['periods'] = newPeriods;
    c['meetings'] = derived;
    c['updated_at'] = w.now();
    return (200, {'periods': newPeriods, 'meetings': derived});
  }

  DemoAnswer _deletePeriods(DemoRequest r) {
    final c = w.courses[r.p[0]];
    if (c == null) return DemoWorld._missing;
    final base = _copyPeriods(w._periods);
    final len = (base['periods'] as List).length;
    final existing = c['meetings'] as List;
    for (final m in existing) {
      if (((m as Map)['period_to'] as num).toInt() >= len) {
        return DemoWorld._refusal(400, 'common.errValidation', {'periods': 'courses.validation.periodsMeetingOutOfRange'});
      }
    }
    final derived = _deriveMeetings(existing, base);
    c['periods'] = base;
    c['meetings'] = derived;
    c['updated_at'] = w.now();
    return (200, {'periods': base, 'meetings': derived});
  }

  // ── 2. People ─────────────────────────────────────────────

  DemoJson _inviteSummary(String cid) {
    final now = w.now();
    final pending = <DemoJson>[
      for (final m in w.studentsOf(cid))
        if (m['activated'] == false && m['invite_expires_at'] != null) m,
      for (final s in _staffOf(cid))
        if (s['activated'] == false && s['invite_expires_at'] != null) s,
    ];
    final expTimes = [for (final p in pending) (p['invite_expires_at'] as num).toInt()];
    final soon = expTimes.where((t) => t < now + 14 * DemoWorld._day).length;
    return {
      'pending': pending.length,
      'expiring_soon': soon,
      'earliest_expires_at': expTimes.isEmpty ? null : expTimes.reduce(min),
      'warning_days': 14,
    };
  }

  DemoAnswer _listMembers(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final role = r.q['role'] ?? 'student';
    final stateFilter = r.q['student_no_state'];
    final search = (r.q['search'] ?? r.q['q'] ?? '').trim().toLowerCase();
    final sort = r.q['sort'];
    final limit = int.tryParse(r.q['limit'] ?? '') ?? 50;
    final offset = int.tryParse(r.q['cursor'] ?? '') ?? 0;

    List<DemoJson> rows;
    if (role == 'staff') {
      rows = [
        for (final s in _staffOf(cid))
          {
            'user_id': s['user_id'],
            'display_name': s['display_name'],
            'email': s['email'],
            'student_no': null,
            'student_no_state': null,
            'seat_no': null,
            'course_role': s['level'] == 'ta' ? 'ta' : 'owner',
            'joined_via': 'invite',
            'auditing': false,
            'activated': s['activated'] ?? true,
            'invite_expires_at': s['activated'] == false ? s['invite_expires_at'] : null,
            'joined_at': s['added_at'] ?? w._t0,
          },
      ];
    } else if (role == 'withdrawn') {
      rows = [...(_withdrawn[cid] ?? const <DemoJson>[])];
    } else {
      rows = [
        for (final m in w.studentsOf(cid))
          if (stateFilter == null || m['student_no_state'] == stateFilter) m,
      ];
    }
    if (search.isNotEmpty) {
      rows = [
        for (final m in rows)
          if ('${m['display_name'] ?? ''}'.toLowerCase().contains(search) ||
              '${m['email'] ?? ''}'.toLowerCase().contains(search) ||
              '${m['student_no'] ?? ''}'.toLowerCase().contains(search))
            m,
      ];
    }
    if (sort == 'name') {
      rows.sort((a, b) => '${a['display_name']}'.compareTo('${b['display_name']}'));
    } else if (sort == 'student_no') {
      rows.sort((a, b) => '${a['student_no'] ?? ''}'.compareTo('${b['student_no'] ?? ''}'));
    } else if (sort == 'joined_at') {
      rows.sort((a, b) => ((a['joined_at'] as num?)?.toInt() ?? 0).compareTo((b['joined_at'] as num?)?.toInt() ?? 0));
    } else if (role != 'staff') {
      rows.sort((a, b) => ((a['seat_no'] as num?)?.toInt() ?? 1 << 30).compareTo((b['seat_no'] as num?)?.toInt() ?? 1 << 30));
    }
    final slice = rows.skip(offset).take(limit).toList();
    final nextCursor = offset + slice.length < rows.length ? '${offset + slice.length}' : null;
    final conflicts = w.studentsOf(cid).where((m) => m['student_no_state'] == 'conflict').length;
    return (200, {'results': slice, 'next_cursor': nextCursor, 'invites': _inviteSummary(cid), 'student_no_conflicts': conflicts});
  }

  DemoAnswer _addMember(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final email = (r.body['email'] as String? ?? '').trim().toLowerCase();
    if (!email.contains('@')) return DemoWorld._refusal(400, 'common.errValidation', {'email': 'roster.validation.invalidEmail'});
    final list = w.studentsOf(cid);
    final existing = list.where((m) => '${m['email']}'.toLowerCase() == email).firstOrNull;
    if (existing != null) return (200, {'user_id': existing['user_id'], 'created_account': false, 'already_member': true});
    final auditing = r.body['auditing'] == true;
    if (_isFrozen(cid) && !auditing) return DemoWorld._refusal(409, 'roster.errFrozen');
    final studentNo = (r.body['student_no'] as String?)?.trim();
    if (studentNo != null && studentNo.isNotEmpty && _holds(list, studentNo)) {
      return DemoWorld._refusal(400, 'common.errValidation', {'student_no': 'roster.validation.studentNoTaken'});
    }
    final uid = w._id('user');
    final maxSeat = list.fold<int>(0, (mx, m) => max(mx, (m['seat_no'] as num?)?.toInt() ?? 0));
    final t = w.now();
    list.add({
      'user_id': uid,
      'display_name': (r.body['display_name'] as String?)?.trim().isNotEmpty == true
          ? (r.body['display_name'] as String).trim()
          : email.split('@').first,
      'email': email,
      'student_no': (studentNo != null && studentNo.isNotEmpty) ? studentNo : null,
      'student_no_state': (studentNo != null && studentNo.isNotEmpty) ? 'confirmed' : null,
      'seat_no': maxSeat + 1,
      'course_role': 'student',
      'joined_via': 'manual',
      'auditing': auditing,
      'activated': false,
      'invite_expires_at': t + 30 * DemoWorld._day,
      'joined_at': t,
    });
    _syncStudentCount(cid);
    return (201, {'user_id': uid, 'created_account': true, 'already_member': false});
  }

  DemoAnswer _patchMember(DemoRequest r) {
    final cid = r.p[0];
    final uid = r.p[1];
    if (w.courses[cid] == null) return DemoWorld._missing;
    if (_isFrozen(cid)) return DemoWorld._refusal(409, 'roster.errFrozen');
    final m = w.studentsOf(cid).where((x) => x['user_id'] == uid).firstOrNull;
    if (m == null) return DemoWorld._missing;
    final auditing = r.body['auditing'] == true;
    m['auditing'] = auditing;
    return (200, {'user_id': uid, 'auditing': auditing});
  }

  DemoAnswer _removeMember(DemoRequest r) {
    final cid = r.p[0];
    final uid = r.p[1];
    if (w.courses[cid] == null) return DemoWorld._missing;
    if (_staffOf(cid).any((s) => s['user_id'] == uid)) return DemoWorld._refusal(409, 'roster.errCannotRemoveStaff');
    final list = w.studentsOf(cid);
    final m = list.where((x) => x['user_id'] == uid).firstOrNull;
    if (m == null) return DemoWorld._gone;
    if (_isFrozen(cid) && m['auditing'] != true) return DemoWorld._refusal(409, 'roster.errFrozen');
    list.remove(m);
    (_withdrawn[cid] ??= []).add(m);
    _settleConflicts(cid);
    for (final g in _groupsOf(cid)) {
      (g['members'] as List).removeWhere((x) => (x as Map)['user_id'] == uid);
    }
    _syncStudentCount(cid);
    return DemoWorld._gone;
  }

  DemoAnswer _reorderMembers(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final list = w.studentsOf(cid);
    final order = [for (final m in list) m['user_id'] as String];
    if (r.body['user_ids'] is List) {
      final req = [for (final id in r.body['user_ids'] as List) '$id'];
      if (req.length != order.length || !req.every(order.contains)) {
        return DemoWorld._refusal(400, 'common.errValidation', {'user_ids': 'roster.validation.reorderMismatch'});
      }
      order
        ..clear()
        ..addAll(req);
    } else {
      final uid = r.body['user_id'] as String?;
      final after = r.body['after_user_id'] as String?;
      if (uid == null || !order.contains(uid)) {
        return DemoWorld._refusal(400, 'common.errValidation', {'user_id': 'roster.validation.notMember'});
      }
      order.remove(uid);
      final idx = after == null ? 0 : order.indexOf(after) + 1;
      order.insert(idx < 0 ? order.length : idx, uid);
    }
    final byId = {for (final m in list) m['user_id'] as String: m};
    list.clear();
    final out = <DemoJson>[];
    for (var i = 0; i < order.length; i++) {
      final m = byId[order[i]]!;
      m['seat_no'] = i + 1;
      list.add(m);
      out.add({'user_id': m['user_id'], 'seat_no': i + 1});
    }
    return (200, {'students': out});
  }

  // ── student numbers (SDD §22.69), by the server's rules ───

  /// Spaces around it and letter case do not make another number.
  static String _noKey(Object? no) => '$no'.trim().toUpperCase();

  static bool _holds(List<DemoJson> list, String no, {String? except}) =>
      list.any((m) => m['user_id'] != except && m['student_no'] != null && _noKey(m['student_no']) == _noKey(no));

  /// A conflict with one holder left ends: confirmed when the roster gave them the number, else still to be confirmed.
  void _settleConflicts(String cid) {
    final list = w.studentsOf(cid);
    for (final m in list) {
      if (m['student_no_state'] != 'conflict') continue;
      if (_holds(list, '${m['student_no']}', except: '${m['user_id']}')) continue;
      m['student_no_state'] = m['joined_via'] == 'import' ? 'confirmed' : 'claimed';
    }
  }

  DemoAnswer _setStudentNo(DemoRequest r) {
    final cid = r.p[0];
    final uid = r.p[1];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final list = w.studentsOf(cid);
    final m = list.where((x) => x['user_id'] == uid).firstOrNull;
    if (m == null) return DemoWorld._missing;
    final hasKey = r.body.containsKey('student_no');
    final target = hasKey ? (r.body['student_no'] as String?)?.trim() : m['student_no'] as String?;
    if (!hasKey && (target == null || target.isEmpty)) {
      return DemoWorld._refusal(400, 'common.errValidation', {'student_no': 'roster.validation.studentNoInvalid'});
    }
    if (target == null || target.isEmpty) {
      m['student_no'] = null;
      m['student_no_state'] = null;
      _settleConflicts(cid);
      return (200, {'user_id': uid, 'student_no': null, 'student_no_state': null});
    }
    final keeps = m['student_no'] != null && _noKey(target) == _noKey(m['student_no']);
    if (!keeps && _holds(list, target, except: uid)) {
      return DemoWorld._refusal(400, 'common.errValidation', {'student_no': 'roster.validation.studentNoTaken'});
    }
    // Confirming the number held: the others who typed it in, or are in conflict over it, lose it.
    if (keeps) {
      for (final x in list) {
        if (x['user_id'] != uid &&
            x['student_no'] != null &&
            _noKey(x['student_no']) == _noKey(target) &&
            (x['student_no_state'] == 'claimed' || x['student_no_state'] == 'conflict')) {
          x['student_no'] = null;
          x['student_no_state'] = null;
        }
      }
    }
    m['student_no'] = target;
    m['student_no_state'] = 'confirmed';
    _settleConflicts(cid);
    return (200, {'user_id': uid, 'student_no': target, 'student_no_state': 'confirmed'});
  }

  DemoAnswer _renewInvites(String cid, {String? uid}) {
    if (w.courses[cid] == null) return DemoWorld._missing;
    final exp = w.now() + 30 * DemoWorld._day;
    final targets = <DemoJson>[...w.studentsOf(cid), ..._staffOf(cid)];
    if (uid != null) {
      final m = targets.where((x) => x['user_id'] == uid).firstOrNull;
      if (m == null) return DemoWorld._missing;
      if (m['activated'] != false) return DemoWorld._refusal(409, 'roster.errInviteNotPending');
      m['invite_expires_at'] = exp;
      return (200, {'renewed': 1, 'activated': 0, 'not_renewed': 0, 'invite_expires_at': exp});
    }
    var count = 0;
    for (final m in targets) {
      if (m['activated'] == false) {
        m['invite_expires_at'] = exp;
        count++;
      }
    }
    return (200, {'renewed': count, 'activated': 0, 'not_renewed': 0, 'invite_expires_at': count > 0 ? exp : null});
  }

  // ── roster imports ────────────────────────────────────────

  /// What any file picked in the demo holds. In the main course the last row has the number a student typed in by themself.
  List<DemoJson> _fixedFileImportRows(String cid) => [
    {'line': 2, 'name': w.t('林佳穎', 'Chia-Ying Lin'), 'student_no': '11314091', 'account': '11314091@stu.demo.edu.tw', 'group': null},
    {'line': 3, 'name': w.t('陳冠宇', 'Kuan-Yu Chen'), 'student_no': '11314092', 'account': '11314092@stu.demo.edu.tw', 'group': null},
    {'line': 4, 'name': w.t('張雅筑', 'Ya-Chu Chang'), 'student_no': '11314093', 'account': '11314093@stu.demo.edu.tw', 'group': null},
    if (cid == DemoWorld.cid)
      {'line': 5, 'name': w.t('王品妍', 'Pin-Yen Wang'), 'student_no': '11314031', 'account': '11314031@stu.demo.edu.tw', 'group': null},
  ];

  List<DemoJson> _parsePasteRows(String paste) {
    final rows = <DemoJson>[];
    final lines = paste.split(RegExp(r'\r?\n'));
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      final parts = line.split(RegExp(r'[\t,]+')).map((s) => s.trim()).toList();
      final first = parts[0];
      final isEmail = first.contains('@');
      rows.add({
        'line': i + 1,
        'name': parts.length > 1 ? parts[1] : '',
        'student_no': isEmail ? null : first,
        'account': isEmail ? first : '',
        'group': parts.length > 2 && parts[2].isNotEmpty ? parts[2] : null,
      });
    }
    return rows;
  }

  DemoAnswer _previewImport(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final List<DemoJson> rawRows;
    if (r.body['rows'] is List) {
      rawRows = [for (final x in r.body['rows'] as List) DemoJson.from(x as Map)];
    } else if (r.body['paste'] is String) {
      rawRows = _parsePasteRows(r.body['paste'] as String);
    } else if (r.body['saved'] == true) {
      final saved = _savedRosters[cid];
      if (saved == null) return DemoWorld._missing;
      rawRows = [
        for (var i = 0; i < saved.rows.length; i++)
          {
            'line': i + 1,
            'name': saved.rows[i]['name'],
            'student_no': saved.rows[i]['student_no'],
            'account': '',
            'group': saved.rows[i]['group'],
          },
      ];
    } else {
      rawRows = _fixedFileImportRows(cid);
    }
    if (rawRows.isEmpty) return DemoWorld._refusal(400, 'common.errValidation', {'csv': 'roster.validation.csvEmpty'});

    final hasEmail = rawRows.any((x) => '${x['account'] ?? ''}'.contains('@'));
    final isMatch = !hasEmail;
    final t = w.now();
    final importId = w._id('import');
    final students = w.studentsOf(cid);
    final existingGroups = {for (final g in _groupsOf(cid)) g['name'] as String};

    if (isMatch) {
      final byNo = <String, DemoJson>{
        for (final s in students)
          if (s['student_no'] != null) '${s['student_no']}'.trim().toUpperCase(): s,
      };
      final outRows = <DemoJson>[];
      final seen = <String>{};
      for (final x in rawRows) {
        final no = (x['student_no'] as String?)?.trim();
        final name = '${x['name'] ?? ''}'.trim();
        final group = (x['group'] as String?)?.trim();
        final base = {'line': x['line'] ?? 1, 'name': name, 'student_no': no, 'group': group?.isEmpty == true ? null : group};
        if (no == null || no.isEmpty) {
          outRows.add({...base, 'status': 'error', 'error': 'roster.validation.studentNoInvalid'});
          continue;
        }
        final key = no.toUpperCase();
        if (!seen.add(key)) {
          outRows.add({...base, 'status': 'error', 'error': 'roster.validation.duplicateStudentNo'});
          continue;
        }
        final m = byNo[key];
        if (m == null) {
          outRows.add({...base, 'status': 'not_joined'});
          continue;
        }
        final who = {'user_id': m['user_id'], 'display_name': m['display_name'], 'email': m['email']};
        if (m['student_no_state'] == 'confirmed') {
          outRows.add({...base, ...who, 'status': 'matched'});
        } else if (m['student_no_state'] == 'conflict') {
          outRows.add({...base, ...who, 'status': 'conflict'});
        } else if (name.isEmpty) {
          outRows.add({...base, ...who, 'status': 'name_differs', 'no_name': true});
        } else {
          final same = name.toLowerCase() == '${m['display_name']}'.trim().toLowerCase();
          outRows.add({...base, ...who, 'status': same ? 'confirm' : 'name_differs'});
        }
      }
      final summary = {
        'mode': 'match',
        'total': outRows.length,
        'matched': outRows.where((x) => x['status'] == 'matched').length,
        'confirm': outRows.where((x) => x['status'] == 'confirm').length,
        'name_differs': outRows.where((x) => x['status'] == 'name_differs' && x['no_name'] != true).length,
        'no_name': outRows.where((x) => x['no_name'] == true).length,
        'conflicts': outRows.where((x) => x['status'] == 'conflict').length,
        'not_joined': outRows.where((x) => x['status'] == 'not_joined').length,
        'errors': outRows.where((x) => x['status'] == 'error').length,
      };
      final groups = _importGroups(existingGroups, outRows);
      _imports[importId] = {'course_id': cid, 'mode': 'match', 'status': 'preview', 'rows': outRows, 'expires_at': t + 3600000};
      return (
        201,
        {
          'import_id': importId,
          'expires_at': t + 3600000,
          'mode': 'match',
          'source': r.body['source'] ?? 'table',
          'summary': summary,
          'groups': groups,
          'rows': outRows,
          'missing': [
            for (final s in students)
              if (s['auditing'] != true && (s['student_no'] == null || !seen.contains('${s['student_no']}'.trim().toUpperCase())))
                {'user_id': s['user_id'], 'display_name': s['display_name'], 'email': s['email'], 'student_no': s['student_no']},
          ],
        },
      );
    }

    final byEmail = {for (final s in students) '${s['email']}'.toLowerCase(): s};
    final outRows = <DemoJson>[];
    final seenEmails = <String>{};
    // A number staff confirmed fails the row; one typed in (or in conflict) imports and is marked (SDD §22.69).
    bool claim(DemoJson s) => s['student_no_state'] == 'claimed' || s['student_no_state'] == 'conflict';
    final taken = {
      for (final s in students)
        if (s['student_no'] != null && !claim(s)) _noKey(s['student_no']),
    };
    final claims = {
      for (final s in students)
        if (s['student_no'] != null && claim(s)) _noKey(s['student_no']): s,
    };
    final seenNos = <String>{};
    // A number on a member's own row of the file is not free for somebody new in it.
    final memberRowNos = {
      for (final x in rawRows)
        if (byEmail.containsKey('${x['account'] ?? ''}'.trim().toLowerCase()) && '${x['student_no'] ?? ''}'.trim().isNotEmpty)
          _noKey(x['student_no']),
    };
    for (final x in rawRows) {
      final email = '${x['account'] ?? ''}'.trim().toLowerCase();
      final name = '${x['name'] ?? ''}'.trim();
      final no = (x['student_no'] as String?)?.trim();
      final group = (x['group'] as String?)?.trim();
      final base = {
        'line': x['line'] ?? 1,
        'email': email,
        'name': name,
        'student_no': no?.isEmpty == true ? null : no,
        'group': group?.isEmpty == true ? null : group,
      };
      if (!email.contains('@')) {
        outRows.add({...base, 'status': 'error', 'error': 'roster.validation.invalidEmail'});
        continue;
      }
      if (!seenEmails.add(email)) {
        outRows.add({...base, 'status': 'error', 'error': 'roster.validation.duplicateEmail'});
        continue;
      }
      final existing = byEmail[email];
      if (existing != null) {
        outRows.add({...base, 'status': 'already_member', if (existing['auditing'] == true) 'auditing': true});
      } else if (no != null &&
          no.isNotEmpty &&
          (taken.contains(_noKey(no)) || memberRowNos.contains(_noKey(no)) || !seenNos.add(_noKey(no)))) {
        outRows.add({...base, 'status': 'error', 'error': 'roster.validation.duplicateStudentNo'});
      } else {
        final claimant = no == null || no.isEmpty ? null : claims[_noKey(no)];
        outRows.add({
          ...base,
          'status': 'new_account',
          if (claimant != null) 'claim_conflict': {'user_id': claimant['user_id'], 'display_name': claimant['display_name']},
        });
      }
    }
    final summary = {
      'total': outRows.length,
      'new_accounts': outRows.where((x) => x['status'] == 'new_account').length,
      'existing_accounts': 0,
      'already_members': outRows.where((x) => x['status'] == 'already_member').length,
      'errors': outRows.where((x) => x['status'] == 'error').length,
      'claim_conflicts': outRows.where((x) => x['claim_conflict'] != null).length,
    };
    final groups = _importGroups(existingGroups, outRows);
    _imports[importId] = {'course_id': cid, 'mode': 'accounts', 'status': 'preview', 'rows': outRows, 'expires_at': t + 3600000};
    return (
      201,
      {
        'import_id': importId,
        'expires_at': t + 3600000,
        'source': r.body['source'] ?? 'table',
        'summary': summary,
        'groups': groups,
        'rows': outRows,
        'missing': [
          for (final s in students)
            if (s['auditing'] != true && !seenEmails.contains('${s['email']}'.toLowerCase()))
              {'user_id': s['user_id'], 'display_name': s['display_name'], 'email': s['email'], 'student_no': s['student_no']},
        ],
        'frozen': _isFrozen(cid),
      },
    );
  }

  List<DemoJson> _importGroups(Set<String> existing, List<DemoJson> rows) {
    final counts = <String, int>{};
    for (final r in rows) {
      if (r['status'] != 'error' && r['group'] is String) {
        counts[r['group'] as String] = (counts[r['group'] as String] ?? 0) + 1;
      }
    }
    return [
      for (final e in counts.entries) {'name': e.key, 'rows': e.value, 'exists': existing.contains(e.key)},
    ];
  }

  void _assignGroupByName(String cid, DemoJson student, String groupName) {
    final list = _groupsOf(cid);
    for (final g in list) {
      (g['members'] as List).removeWhere((m) => (m as Map)['user_id'] == student['user_id']);
    }
    var g = list.where((x) => x['name'] == groupName).firstOrNull;
    if (g == null) {
      g = {'id': w._id('group'), 'name': groupName, 'sort': list.length, 'created_at': w.now(), 'members': <DemoJson>[]};
      list.add(g);
    }
    (g['members'] as List).add(w._who(student));
  }

  DemoAnswer _commitImport(DemoRequest r) {
    final imp = _imports[r.p[0]];
    if (imp == null) return DemoWorld._missing;
    if (imp['status'] != 'preview' || imp['mode'] == 'match') return DemoWorld._refusal(409, 'roster.errImportNotPending');
    final cid = imp['course_id'] as String;
    final rows = (imp['rows'] as List).cast<DemoJson>();
    final toAdd = rows.where((x) => x['status'] == 'new_account' || x['status'] == 'existing_account').toList();
    if (_isFrozen(cid) && toAdd.isNotEmpty) return DemoWorld._refusal(409, 'roster.errFrozen');

    final students = w.studentsOf(cid);
    var maxSeat = students.fold<int>(0, (mx, m) => max(mx, (m['seat_no'] as num?)?.toInt() ?? 0));
    final t = w.now();
    final addedPeople = <DemoJson>[];
    // A typed-in number the file has: the same person's is confirmed (spelled as in the file), somebody else's is a conflict.
    final fileNos = {
      for (final row in toAdd)
        if (row['student_no'] != null) _noKey(row['student_no']),
    };
    for (final s in students) {
      if (s['student_no'] == null || s['student_no_state'] != 'claimed') continue;
      final own = rows
          .where((x) => x['status'] == 'already_member' && x['student_no'] != null)
          .where((x) => x['email'] == '${s['email']}'.toLowerCase() && _noKey(x['student_no']) == _noKey(s['student_no']))
          .firstOrNull;
      if (own != null) {
        s['student_no'] = own['student_no'];
        s['student_no_state'] = 'confirmed';
      } else if (fileNos.contains(_noKey(s['student_no']))) {
        s['student_no_state'] = 'conflict';
      }
    }
    for (final row in toAdd) {
      final uid = w._id('user');
      final email = row['email'] as String;
      final name = '${row['name'] ?? ''}'.isNotEmpty ? row['name'] as String : email.split('@').first;
      final m = <String, dynamic>{
        'user_id': uid,
        'display_name': name,
        'email': email,
        'student_no': row['student_no'],
        'student_no_state': row['student_no'] == null
            ? null
            : students.any((s) => s['student_no_state'] == 'conflict' && _noKey(s['student_no']) == _noKey(row['student_no']))
            ? 'conflict'
            : 'confirmed',
        'seat_no': ++maxSeat,
        'course_role': 'student',
        'joined_via': 'import',
        'auditing': false,
        'activated': false,
        'invite_expires_at': t + 30 * DemoWorld._day,
        'joined_at': t,
      };
      students.add(m);
      addedPeople.add(m);
      if (row['group'] is String) _assignGroupByName(cid, m, row['group'] as String);
    }
    var grouped = toAdd.where((x) => x['group'] is String).length;
    for (final row in rows.where((x) => x['status'] == 'already_member' && x['group'] is String)) {
      final m = students.where((s) => '${s['email']}'.toLowerCase() == row['email']).firstOrNull;
      if (m != null) {
        _assignGroupByName(cid, m, row['group'] as String);
        grouped++;
      }
    }
    imp['status'] = 'committed';
    _syncStudentCount(cid);
    _diffsList(cid).insert(0, {
      'id': w._id('diff'),
      'source': 'import',
      'applied': true,
      'created_at': t,
      'created_by_name': w.me['display_name'],
      'added': [
        for (final m in addedPeople) {...w._who(m), 'email': m['email'], 'active': true},
      ],
      'removed': <Object>[],
      'missing': <Object>[],
    });
    return (
      200,
      {'created_accounts': toAdd.length, 'added': toAdd.length, 'pending_invitations': toAdd.length, 'grouped': grouped, 'promoted': 0},
    );
  }

  DemoAnswer _confirmNumbers(DemoRequest r) {
    final imp = _imports[r.p[0]];
    if (imp == null) return DemoWorld._missing;
    if (imp['status'] != 'preview' || imp['mode'] != 'match') return DemoWorld._refusal(409, 'roster.errImportNotPending');
    final cid = imp['course_id'] as String;
    final ids = {for (final id in (r.body['user_ids'] as List? ?? const [])) '$id'};
    final students = {for (final s in w.studentsOf(cid)) s['user_id'] as String: s};
    var confirmed = 0;
    var grouped = 0;
    for (final row in (imp['rows'] as List).cast<DemoJson>()) {
      final uid = row['user_id'] as String?;
      if (uid == null) continue;
      final s = students[uid];
      if (s == null) continue;
      if (ids.contains(uid) && (row['status'] == 'confirm' || row['status'] == 'name_differs')) {
        s['student_no_state'] = 'confirmed';
        confirmed++;
        if (row['group'] is String) {
          _assignGroupByName(cid, s, row['group'] as String);
          grouped++;
        }
      } else if (row['status'] == 'matched' && row['group'] is String) {
        _assignGroupByName(cid, s, row['group'] as String);
        grouped++;
      }
    }
    imp['status'] = 'committed';
    return (200, {'confirmed': confirmed, 'changed': 0, 'grouped': grouped});
  }

  DemoAnswer _getRosterList(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final saved = _savedRosters[cid];
    if (saved == null) return (200, {'saved': false});
    final byNo = {
      for (final s in w.studentsOf(cid))
        if (s['student_no'] != null) '${s['student_no']}'.trim().toUpperCase(): s,
    };
    final toConfirm = saved.rows.where((row) {
      final m = byNo['${row['student_no']}'.trim().toUpperCase()];
      return m != null && m['student_no_state'] == 'claimed';
    }).length;
    return (200, {'saved': true, 'rows': saved.rows.length, 'saved_at': saved.savedAt, 'to_confirm': toConfirm});
  }

  DemoAnswer _putRosterList(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final rows = [for (final x in (r.body['rows'] as List? ?? const [])) DemoJson.from(x as Map)];
    _savedRosters[cid] = (rows: rows, savedAt: w.now());
    return DemoWorld._gone;
  }

  DemoAnswer _deleteRosterList(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    _savedRosters.remove(cid);
    return DemoWorld._gone;
  }

  List<DemoJson> _diffsList(String cid) => _diffs[cid] ??= [
    if (cid == DemoWorld.cid)
      {
        'id': 'demo-diff',
        'source': 'import',
        'applied': true,
        'created_at': w._t0 - 20 * DemoWorld._day,
        'created_by_name': w.me['display_name'],
        'added': [
          for (var i = 0; i < 2; i++) {...w._who(w._person(i + 25)), 'email': null, 'active': true},
        ],
        'removed': <Object>[],
        'missing': <Object>[],
      },
  ];

  DemoAnswer _getRosterDiffs(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    return (200, {'results': _diffsList(cid)});
  }

  List<DemoJson> _freezeHistory(String cid) => _freezes[cid] ??= [];
  bool _isFrozen(String cid) => _freezeHistory(cid).any((f) => f['unfrozen_at'] == null);

  DemoAnswer _getFreeze(String cid) {
    if (w.courses[cid] == null) return DemoWorld._missing;
    final history = _freezeHistory(cid);
    final open = history.where((f) => f['unfrozen_at'] == null).firstOrNull;
    return (200, {'frozen': open, 'history': history, 'truncated': false});
  }

  DemoAnswer _freezeRoster(String cid) {
    if (w.courses[cid] == null) return DemoWorld._missing;
    final history = _freezeHistory(cid);
    if (!history.any((f) => f['unfrozen_at'] == null)) {
      final counted = w.studentsOf(cid).where((m) => m['auditing'] != true).length;
      history.insert(0, {
        'id': w._id('freeze'),
        'frozen_at': w.now(),
        'frozen_by': w.me['id'],
        'frozen_by_name': w.me['display_name'],
        'student_count': counted,
        'unfrozen_at': null,
        'unfrozen_by': null,
        'unfrozen_by_name': null,
      });
    }
    return _getFreeze(cid);
  }

  DemoAnswer _unfreezeRoster(String cid) {
    if (w.courses[cid] == null) return DemoWorld._missing;
    final open = _freezeHistory(cid).where((f) => f['unfrozen_at'] == null).firstOrNull;
    if (open != null) {
      open['unfrozen_at'] = w.now();
      open['unfrozen_by'] = w.me['id'];
      open['unfrozen_by_name'] = w.me['display_name'];
    }
    return _getFreeze(cid);
  }

  // ── 3. Staff & groups ─────────────────────────────────────

  List<DemoJson> _staffOf(String cid) => _staffMap[cid] ??= [
    {
      'user_id': 'demo-teacher',
      'display_name': w.courses[cid]?['owner_name'] ?? w.t('陳雅婷', 'Ya-Ting Chen'),
      'email': 'teacher@unicou.test',
      'global_role': 'teacher',
      'activated': true,
      'added_at': w._t0 - 30 * DemoWorld._day,
      'level': 'primary',
    },
    if (cid == DemoWorld.cid) ...w._tas(level: 'ta'),
  ];

  DemoAnswer _listStaff(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    const rank = {'primary': 0, 'teacher': 1, 'ta': 2};
    final list = [..._staffOf(cid)]..sort((a, b) => (rank[a['level']] ?? 9).compareTo(rank[b['level']] ?? 9));
    return (
      200,
      {
        'results': [
          for (final s in list)
            {
              'user_id': s['user_id'],
              'display_name': s['display_name'],
              'email': s['email'],
              'level': s['level'],
              'added_at': s['added_at'],
            },
        ],
      },
    );
  }

  DemoAnswer _listTas(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    return (
      200,
      {
        'results': [
          for (final s in _staffOf(cid))
            if (s['level'] == 'ta')
              {
                'user_id': s['user_id'],
                'email': s['email'],
                'display_name': s['display_name'],
                'global_role': s['global_role'] ?? 'ta',
                'activated': s['activated'] ?? true,
                'added_at': s['added_at'],
              },
        ],
      },
    );
  }

  DemoAnswer _addTa(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final email = (r.body['email'] as String? ?? '').trim().toLowerCase();
    final staff = _staffOf(cid);
    final existing = staff.where((s) => '${s['email']}'.toLowerCase() == email).firstOrNull;
    if (existing != null) {
      if (existing['level'] != 'ta') return DemoWorld._refusal(409, 'tas.errIsOwner');
      return (200, {'ta': _taJson(existing), 'created_account': false, 'already_member': true});
    }
    if (w.studentsOf(cid).any((m) => '${m['email']}'.toLowerCase() == email)) {
      return DemoWorld._refusal(409, 'tas.errNotEligible');
    }
    final t = w.now();
    final ta = <String, dynamic>{
      'user_id': w._id('ta'),
      'email': email,
      'display_name': (r.body['display_name'] as String?)?.trim().isNotEmpty == true
          ? (r.body['display_name'] as String).trim()
          : email.split('@').first,
      'global_role': 'ta',
      'activated': false,
      'invite_expires_at': t + 30 * DemoWorld._day,
      'added_at': t,
      'level': 'ta',
    };
    staff.add(ta);
    return (201, {'ta': _taJson(ta), 'created_account': true, 'already_member': false});
  }

  DemoJson _taJson(DemoJson s) => {
    'user_id': s['user_id'],
    'email': s['email'],
    'display_name': s['display_name'],
    'global_role': s['global_role'] ?? 'ta',
    'activated': s['activated'] ?? false,
    'added_at': s['added_at'],
  };

  DemoAnswer _removeTa(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final staff = _staffOf(cid);
    final before = staff.length;
    staff.removeWhere((s) => s['user_id'] == r.p[1] && s['level'] == 'ta');
    return staff.length == before ? DemoWorld._missing : DemoWorld._gone;
  }

  DemoAnswer _addTeacher(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final email = (r.body['email'] as String? ?? '').trim().toLowerCase();
    final staff = _staffOf(cid);
    final existing = staff.where((s) => '${s['email']}'.toLowerCase() == email).firstOrNull;
    if (existing != null) {
      if (existing['level'] == 'ta') {
        existing['level'] = 'teacher';
        existing['global_role'] = 'teacher';
        existing['activated'] = true;
        return (201, {'teacher': _staffJson(existing), 'already_member': false, 'promoted': true});
      }
      return (200, {'teacher': _staffJson(existing), 'already_member': true, 'promoted': false});
    }
    if (w.studentsOf(cid).any((m) => '${m['email']}'.toLowerCase() == email)) {
      return DemoWorld._refusal(409, 'tas.errNotEligible');
    }
    final teacher = <String, dynamic>{
      'user_id': w._id('teacher'),
      'email': email,
      'display_name': email.split('@').first,
      'global_role': 'teacher',
      'activated': true,
      'added_at': w.now(),
      'level': 'teacher',
    };
    staff.add(teacher);
    return (201, {'teacher': _staffJson(teacher), 'already_member': false, 'promoted': false});
  }

  DemoJson _staffJson(DemoJson s) => {
    'user_id': s['user_id'],
    'display_name': s['display_name'],
    'email': s['email'],
    'level': s['level'],
    'added_at': s['added_at'],
  };

  DemoAnswer _removeTeacher(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final staff = _staffOf(cid);
    final target = staff.where((s) => s['user_id'] == r.p[1]).firstOrNull;
    if (target == null) return DemoWorld._missing;
    if (target['level'] == 'primary') return DemoWorld._refusal(409, 'teachers.errPrimary');
    if (target['level'] != 'teacher') return DemoWorld._missing;
    staff.remove(target);
    return DemoWorld._gone;
  }

  List<DemoJson> _groupsOf(String cid) => cid == DemoWorld.cid ? w._groups : (_groupsMap[cid] ??= []);

  List<DemoJson> _ungroupedOf(String cid) {
    final grouped = {
      for (final g in _groupsOf(cid))
        for (final m in (g['members'] as List)) (m as Map)['user_id'] as String,
    };
    return [
      for (final s in w.studentsOf(cid))
        if (!grouped.contains(s['user_id'])) w._who(s),
    ];
  }

  DemoAnswer _listGroups(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final groups = _groupsOf(cid);
    if (w.student) {
      final meId = w.me['id'];
      final mine = [
        for (final g in groups)
          if ((g['members'] as List).any((m) => (m as Map)['user_id'] == meId))
            {
              ...g,
              'members': [
                for (final m in (g['members'] as List)) {...(m as Map), 'student_no': null},
              ],
            },
      ];
      return (200, {'groups': mine, 'ungrouped': null});
    }
    return (200, {'groups': groups, 'ungrouped': _ungroupedOf(cid)});
  }

  String _nextGroupName(List<DemoJson> groups) {
    final used = {for (final g in groups) g['name'] as String};
    var n = groups.length + 1;
    while (used.contains(w.t('第 $n 組', 'Group $n'))) {
      n++;
    }
    return w.t('第 $n 組', 'Group $n');
  }

  DemoAnswer _createGroup(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final groups = _groupsOf(cid);
    final rawName = (r.body['name'] as String?)?.trim();
    if (rawName != null && rawName.isNotEmpty && groups.any((g) => g['name'] == rawName)) {
      return DemoWorld._refusal(409, 'group.errNameTaken');
    }
    final name = (rawName != null && rawName.isNotEmpty) ? rawName : _nextGroupName(groups);
    final userIds = [for (final id in (r.body['user_ids'] as List? ?? const [])) '$id'];
    final byId = {for (final s in w.studentsOf(cid)) s['user_id'] as String: s};
    for (final uid in userIds) {
      if (!byId.containsKey(uid)) return DemoWorld._refusal(400, 'common.errValidation', {'user_ids': 'group.validation.notStudent'});
    }
    for (final g in groups) {
      (g['members'] as List).removeWhere((m) => userIds.contains((m as Map)['user_id']));
    }
    final maxSort = groups.fold<int>(-1, (mx, g) => max(mx, (g['sort'] as num?)?.toInt() ?? 0));
    final g = <String, dynamic>{
      'id': w._id('group'),
      'name': name,
      'sort': maxSort + 1,
      'created_at': w.now(),
      'members': [for (final uid in userIds) w._who(byId[uid]!)],
    };
    groups.add(g);
    return (201, g);
  }

  DemoAnswer _autoGroups(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    final count = (r.body['group_count'] as num?)?.toInt() ?? 0;
    final students = [...w.studentsOf(cid)];
    if (count < 1 || count > students.length) {
      return DemoWorld._refusal(400, 'common.errValidation', {'group_count': 'group.validation.countTooLarge'});
    }
    students.shuffle(w.random);
    final t = w.now();
    final created = [
      for (var i = 0; i < count; i++)
        <String, dynamic>{
          'id': w._id('group'),
          'name': w.t('第 ${i + 1} 組', 'Group ${i + 1}'),
          'sort': i,
          'created_at': t,
          'members': <DemoJson>[],
        },
    ];
    for (var i = 0; i < students.length; i++) {
      (created[i % count]['members'] as List).add(w._who(students[i]));
    }
    final groups = _groupsOf(cid);
    groups
      ..clear()
      ..addAll(created);
    return (200, {'groups': groups, 'ungrouped': <Object>[]});
  }

  DemoAnswer _disbandGroups(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    _groupsOf(cid).clear();
    return DemoWorld._gone;
  }

  (String, DemoJson)? _findGroup(String gid) {
    for (final cid in {DemoWorld.cid, ..._groupsMap.keys}) {
      for (final g in _groupsOf(cid)) {
        if (g['id'] == gid) return (cid, g);
      }
    }
    return null;
  }

  DemoAnswer _updateGroup(DemoRequest r) {
    final hit = _findGroup(r.p[0]);
    if (hit == null) return DemoWorld._missing;
    final (cid, g) = hit;
    final name = (r.body['name'] as String?)?.trim();
    if (name != null && name.isNotEmpty) {
      if (_groupsOf(cid).any((o) => o['id'] != g['id'] && o['name'] == name)) return DemoWorld._refusal(409, 'group.errNameTaken');
      g['name'] = name;
    }
    if (r.body['sort'] is num) g['sort'] = (r.body['sort'] as num).toInt();
    return (200, g);
  }

  DemoAnswer _deleteGroup(DemoRequest r) {
    final hit = _findGroup(r.p[0]);
    if (hit == null) return DemoWorld._missing;
    _groupsOf(hit.$1).remove(hit.$2);
    return DemoWorld._gone;
  }

  DemoAnswer _setGroupMembers(DemoRequest r) {
    final hit = _findGroup(r.p[0]);
    if (hit == null) return DemoWorld._missing;
    final (cid, g) = hit;
    final userIds = [for (final id in (r.body['user_ids'] as List? ?? const [])) '$id'];
    final byId = {for (final s in w.studentsOf(cid)) s['user_id'] as String: s};
    for (final uid in userIds) {
      if (!byId.containsKey(uid)) return DemoWorld._refusal(400, 'common.errValidation', {'user_ids': 'group.validation.notStudent'});
    }
    for (final other in _groupsOf(cid)) {
      if (other['id'] != g['id']) (other['members'] as List).removeWhere((m) => userIds.contains((m as Map)['user_id']));
    }
    g['members'] = [for (final uid in userIds) w._who(byId[uid]!)];
    return (200, g);
  }

  // ── 5. Me & early warning ─────────────────────────────────

  DemoAnswer _createReport(DemoRequest r) {
    w._reports.insert(0, {
      'id': w._id('report'),
      'course_id': r.body['course_id'],
      'kind': r.body['kind'],
      'reason': r.body['reason'],
      'note': r.body['note'],
      'created_at': w.now(),
      'target': {'id': r.body['target_id'], 'removed': false},
    });
    return DemoWorld._gone;
  }

  DemoAnswer _blockUser(DemoRequest r) {
    final uid = r.body['user_id'] as String?;
    if (uid == null || uid.isEmpty) return DemoWorld._missing;
    if (uid == w.me['id']) return DemoWorld._refusal(409, 'friends.errSelf');
    final fromLists = [...w._friends, ...w._incoming, ...w._outgoing].where((x) => x['user_id'] == uid).firstOrNull;
    w._friends.removeWhere((x) => x['user_id'] == uid);
    w._incoming.removeWhere((x) => x['user_id'] == uid);
    w._outgoing.removeWhere((x) => x['user_id'] == uid);
    if (w._blocks.every((x) => x['user_id'] != uid)) {
      w._blocks.insert(0, {
        'user_id': uid,
        'display_name': fromLists?['display_name'] ?? w.t('示範使用者', 'Demo user'),
        'username': fromLists?['username'] ?? uid,
      });
    }
    return DemoWorld._gone;
  }

  DemoAnswer _requestFriend(DemoRequest r) {
    final rawName = (r.body['username'] as String?)?.trim().replaceFirst(RegExp(r'^@'), '');
    final pass = (r.body['pass'] as String?)?.trim();
    DemoJson? target;
    if (rawName != null && rawName.isNotEmpty) {
      if (rawName == w.me['username']) return DemoWorld._refusal(409, 'friends.errSelf');
      if (w._blocks.any((x) => x['username'] == rawName)) return DemoWorld._refusal(404, 'friends.errUserNotFound');
      target =
          w._friends.where((x) => x['username'] == rawName).firstOrNull ??
          w._incoming.where((x) => x['username'] == rawName).firstOrNull ??
          w._outgoing.where((x) => x['username'] == rawName).firstOrNull ??
          (rawName == 'demo.friend4' ? w._friend4() : null);
      if (target == null) return DemoWorld._refusal(404, 'friends.errUserNotFound');
    } else if (pass != null && pass.isNotEmpty) {
      target = w._friend4();
    } else {
      return DemoWorld._refusal(400, 'common.errValidation');
    }

    final uid = target['user_id'] as String;
    final userSummary = {'user_id': uid, 'username': target['username'], 'display_name': target['display_name']};
    if (w._friends.any((x) => x['user_id'] == uid)) return DemoWorld._refusal(409, 'friends.errAlreadyFriends');
    if (w._incoming.any((x) => x['user_id'] == uid)) {
      w._incoming.removeWhere((x) => x['user_id'] == uid);
      w._friends.add(target);
      return (200, {'status': 'accepted', 'user': userSummary});
    }
    if (!w._outgoing.any((x) => x['user_id'] == uid)) w._outgoing.add(target);
    return (200, {'status': 'pending', 'user': userSummary});
  }

  DemoAnswer _earlyWarningHandoff(DemoRequest r) {
    final cid = r.p[0];
    final c = w.courses[cid];
    if (c == null) return DemoWorld._missing;
    final students = w.studentsOf(cid);
    final confirmed = [
      for (final s in students)
        if (w._warning[s['user_id']] == 'confirmed') s,
    ];
    if (confirmed.isEmpty) return DemoWorld._refusal(409, 'earlyWarning.errNothingConfirmed');
    final today = DemoWorld._date(w.now());
    final header = w.t(
      '課程,學期,學號,姓名,需要關心的原因,教師說明,確認日期,確認教師',
      'Course,Semester,Student no.,Name,Reason for concern,Teacher note,Confirmation date,Confirmed by',
    );
    final rows = [
      header,
      for (final s in confirmed)
        '${c['title']},${c['semester'] ?? ''},${s['student_no'] ?? ''},${s['display_name']},${w.t('連續缺席或作答率偏低', 'Consecutive absences or low answer rate')},,$today,${w.me['display_name']}',
    ];
    return (200, DemoWorld.csv(rows.join('\r\n')));
  }
}
