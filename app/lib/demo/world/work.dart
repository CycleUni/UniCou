part of '../demo_world.dart';

class _DemoFile {
  _DemoFile({required this.name, required this.contentType, required this.size, required this.purpose, this.courseId});
  final String name;
  String contentType;
  int size;
  final String? purpose;
  final String? courseId;
  List<int>? bytes;
  bool committed = false;
}

class _LearningState {
  bool confidence = false;
  String? transferId;
}

/// Work that is handed in and graded: files, assignments, peer reviews and the exam's tools.
class _WorkDesk {
  _WorkDesk(this.w);
  final DemoWorld w;

  /// Sorts after every date (a shift this wide is 0 in JavaScript).
  static const _never = 9007199254740991;
  static const _maxFileBytes = 50 * 1024 * 1024;
  static const _maxSubmissionFiles = 10;
  static const _revealMaxMs = 60 * DemoWorld._day;
  static const _remindEveryMs = DemoWorld._day ~/ 4;

  // ── 1. Files in memory ──────────────────────────────────

  final _files = <String, _DemoFile>{};
  final _byteOrder = <String>[];
  int _totalBytes = 0;

  static final List<int> _demoPdf = () {
    const stream = 'BT /F1 18 Tf 72 720 Td (UniCou Demo) Tj ET';
    final objects = [
      '1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n',
      '2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n',
      '3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>\nendobj\n',
      '4 0 obj\n<< /Length ${stream.length} >>\nstream\n$stream\nendstream\nendobj\n',
      '5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n',
    ];
    final buf = StringBuffer('%PDF-1.4\n');
    final offsets = <int>[];
    for (final obj in objects) {
      offsets.add(buf.length);
      buf.write(obj);
    }
    final xref = buf.length;
    buf.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
    for (final off in offsets) {
      buf.write('${off.toString().padLeft(10, '0')} 00000 n \n');
    }
    buf.write('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
    return utf8.encode(buf.toString());
  }();

  Map<String, Object?>? _file(String id) {
    final f = _files[id];
    if (f != null) return {'file_id': id, 'name': f.name, 'size_bytes': f.size, 'content_type': f.contentType};
    if (id == 'demo-file') {
      return {'file_id': id, 'name': 'demo-report.pdf', 'size_bytes': _demoPdf.length, 'content_type': 'application/pdf'};
    }
    return null;
  }

  /// The files behind [ids], as an announcement or assignment lists them.
  List<DemoJson> _attached(Object? ids) => [
    for (final id in ids as List? ?? const [])
      if (_file('$id') case final f?)
        {'file_id': f['file_id'], 'name': f['name'], 'content_type': f['content_type'], 'size_bytes': f['size_bytes']},
  ];

  /// The assignments of one course.
  List<DemoJson> _of(String cid) {
    _ensureAssignments();
    return [
      for (final a in _assignments!)
        if (a['course_id'] == cid) a,
    ];
  }

  void _storeBytes(String id, _DemoFile f, List<int> bytes) {
    f.bytes = bytes;
    f.size = bytes.length;
    f.committed = true;
    _totalBytes += bytes.length;
    _byteOrder.add(id);
    // Drop the oldest uploaded bytes first so memory stays bounded at 50 MB.
    while (_totalBytes > _maxFileBytes && _byteOrder.isNotEmpty) {
      final oldestId = _byteOrder.removeAt(0);
      final oldest = _files[oldestId];
      if (oldest?.bytes != null) {
        _totalBytes -= oldest!.bytes!.length;
        oldest.bytes = null;
      }
    }
  }

  DemoAnswer _createUpload(DemoRequest r) {
    final id = w._id('file');
    final name = '${r.body['name'] ?? 'file'}';
    final ct = '${r.body['content_type'] ?? 'application/octet-stream'}'.toLowerCase();
    final size = (r.body['size'] as num?)?.toInt() ?? 0;
    _files[id] = _DemoFile(
      name: name.length > 200 ? name.substring(0, 200) : name,
      contentType: ct,
      size: size,
      purpose: r.body['purpose'] as String?,
      courseId: r.body['course_id'] as String?,
    );
    return (201, {'file_id': id, 'upload_url': '/api/v1/uploads/$id', 'upload_token': 'demo-upload-$id', 'expires_in': 900});
  }

  DemoAnswer _putUpload(DemoRequest r) {
    final id = r.p[0];
    final f = _files[id];
    if (f == null) return DemoWorld._missing;
    if (f.committed) return DemoWorld._refusal(409, 'upload.errAlreadyUploaded');
    final raw = r.body['bytes'];
    final bytes = raw is List<int> ? List<int>.from(raw) : <int>[];
    if (r.body['content_type'] is String && (r.body['content_type'] as String).isNotEmpty) {
      f.contentType = (r.body['content_type'] as String).toLowerCase();
    }
    _storeBytes(id, f, bytes);
    return (201, {'file_id': id, 'size_bytes': f.size, 'content_type': f.contentType});
  }

  DemoAnswer _downloadUrl(DemoRequest r) {
    final id = r.p[0];
    final f = _files[id];
    if (f != null && !f.committed) return DemoWorld._refusal(404, 'upload.errNotAvailable');
    return (200, {'url': '/api/v1/files/$id?t=demo', 'expires_in': 300});
  }

  DemoAnswer _serveFile(DemoRequest r) {
    final id = r.p[0];
    final f = _files[id];
    if (f != null) return f.bytes == null ? DemoWorld._refusal(404, 'upload.errNotAvailable') : (200, f.bytes!);
    return (200, _demoPdf);
  }

  // ── 2. Assignments ──────────────────────────────────────

  List<DemoJson>? _assignments;
  final _submissions = <String, Map<String, DemoJson>>{};
  final _reveals = <String, DemoJson>{};
  final _revealReplies = <String, Map<String, DemoJson>>{};
  final _hwTimers = <String, Timer>{};

  void _ensureAssignments() {
    if (_assignments != null) return;
    _assignments = [];
    final recorded = w.recorded('/courses/${DemoWorld.cid}/assignments');
    final list = DemoWorld._rows(recorded);
    final meId = w._person(0)['user_id'] as String;
    for (final (i, a) in list.indexed) {
      final id = a['id'] as String;
      _assignments!.add({
        ...a,
        'course_id': a['course_id'] ?? DemoWorld.cid,
        'stored_status': a['stored_status'] ?? a['status'],
        'rev': a['rev'] ?? 0,
        'attachments': DemoWorld._rows(a, 'attachments'),
        'scores_released': a['scores_released'] == true,
        'files_expire_at': a['files_expire_at'] ?? ((a['due_at'] as int?) ?? w._t0) + 365 * DemoWorld._day,
        'files_expired': a['files_expired'] == true,
      });
      final subPage = w.recorded('/assignments/$id/submissions');
      final byUser = <String, DemoJson>{};
      for (final row in DemoWorld._rows(subPage)) {
        byUser[row['user_id'] as String] = row;
      }
      // Keep the student's initial view identical to DemoWorld._assignments(): first unsubmitted, second submitted.
      if (w.student) {
        if (i == 0) {
          byUser.remove(meId);
        } else {
          byUser[meId] = {
            'user_id': meId,
            'display_name': w._person(0)['display_name'],
            'student_no': w._person(0)['student_no'],
            'seat_no': w._person(0)['seat_no'],
            'submitted': true,
            'file_id': 'demo-file',
            'file_name': 'demo-report.pdf',
            'size_bytes': 20480,
            'files': [
              {'file_id': 'demo-file', 'file_name': 'demo-report.pdf', 'size_bytes': 20480},
            ],
            'submitted_at': w._t0 - DemoWorld._day,
            'version': 1,
            'score': null,
            'feedback': '',
            'graded_at': null,
          };
        }
      }
      _submissions[id] = byUser;
    }
  }

  DemoJson? _findAssignment(String id) {
    _ensureAssignments();
    return _assignments!.where((a) => a['id'] == id).firstOrNull;
  }

  String _effectiveHwStatus(DemoJson a, int at) {
    final s = a['status'] as String? ?? 'draft';
    final due = (a['due_at'] as num?)?.toInt();
    return s == 'published' && due != null && due <= at ? 'closed' : s;
  }

  static List<String> _feedbackPoints(String feedback) => [
    for (final line in feedback.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];

  bool _scoreVisible(DemoJson a, DemoJson? gate, DemoJson? reply, int at) {
    if (a['scores_released'] == true) return true;
    if (gate == null) return true;
    if (at >= (gate['until'] as int)) return true;
    return reply?['responded_at'] != null;
  }

  DemoJson _assignmentJson(DemoJson a, int at) {
    final id = a['id'] as String;
    final gate = _reveals[id];
    final out = <String, dynamic>{
      'id': id,
      'course_id': a['course_id'],
      'title': a['title'],
      'body': a['body'] ?? '',
      'due_at': a['due_at'],
      'status': _effectiveHwStatus(a, at),
      'max_score': a['max_score'],
      'scores_released': a['scores_released'] == true,
      'attachments': a['attachments'] ?? const <Object>[],
      'created_at': a['created_at'],
      'rev': a['rev'],
      'updated_at': a['updated_at'] ?? a['created_at'],
      'files_expire_at': a['files_expire_at'],
      'files_expired': a['files_expired'] == true,
      if (!w.student) 'stored_status': a['status'],
      if (gate != null) 'feedback_first': {'until': gate['until'], 'allow_revision': gate['allow_revision'] == true},
    };
    if (w.student) {
      final meId = w._person(0)['user_id'] as String;
      final sub = _submissions[id]?[meId];
      if (sub == null || sub['submitted'] != true) {
        out['my_submission'] = null;
      } else {
        final reply = _revealReplies[id]?[meId];
        final visible = _scoreVisible(a, gate, reply, at);
        out['my_submission'] = {
          'file_id': sub['file_id'],
          'file_name': sub['file_name'],
          'files': sub['files'] ?? const <Object>[],
          'submitted_at': sub['submitted_at'],
          'version': sub['version'] ?? 1,
          'grade': visible && sub['graded_at'] != null
              ? {'score': a['max_score'] == null ? null : sub['score'], 'feedback': sub['feedback'] ?? '', 'graded_at': sub['graded_at']}
              : null,
          if (gate != null)
            'feedback_first': {'graded': sub['graded_at'] != null, 'opened': reply != null, 'responded': reply?['responded_at'] != null},
        };
      }
    }
    return out;
  }

  void _scheduleAutoSubmissions(DemoJson a) {
    final id = a['id'] as String;
    final cid = a['course_id'] as String;
    if (_hwTimers.containsKey(id)) return;
    final students = [
      for (final s in w.studentsOf(cid))
        if (!w.student || s['user_id'] != w._person(0)['user_id']) s,
    ];
    if (students.isEmpty) return;
    final picked = (students..shuffle(w.random)).take(min(6, students.length)).toList();
    var idx = 0;
    _hwTimers[id] = Timer.periodic(const Duration(seconds: 8), (t) {
      final cur = _findAssignment(id);
      if (cur == null || _effectiveHwStatus(cur, w.now()) != 'published' || idx >= picked.length) {
        t.cancel();
        _hwTimers.remove(id);
        return;
      }
      final s = picked[idx++];
      final uid = s['user_id'] as String;
      final map = _submissions[id] ??= {};
      if (map[uid]?['submitted'] == true) return;
      final nowMs = w.now();
      map[uid] = {
        ...w._who(s),
        'submitted': true,
        'file_id': 'demo-file',
        'file_name': 'demo-report.pdf',
        'size_bytes': _demoPdf.length,
        'files': [
          {'file_id': 'demo-file', 'file_name': 'demo-report.pdf', 'size_bytes': _demoPdf.length},
        ],
        'submitted_at': nowMs,
        'version': 1,
        'score': null,
        'feedback': '',
        'graded_at': null,
      };
      w.push(cid, 'submission.changed', {
        'course_id': cid,
        'id': id,
        'op': 'submit',
        'updated_at': nowMs,
        'rows': [
          {'user_id': uid, 'submitted': true, 'submitted_at': nowMs, 'version': 1},
        ],
      });
    });
  }

  DemoAnswer _listAssignments(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    _ensureAssignments();
    final at = w.now();
    final rows = [
      for (final a in _assignments!)
        if (a['course_id'] == cid && (!w.student || a['status'] != 'draft')) _assignmentJson(a, at),
    ]..sort((a, b) => ((a['due_at'] as num?)?.toInt() ?? _never).compareTo((b['due_at'] as num?)?.toInt() ?? _never));
    return (200, {'results': rows, 'next_cursor': null});
  }

  DemoAnswer _createAssignment(DemoRequest r) {
    final cid = r.p[0];
    if (w.courses[cid] == null) return DemoWorld._missing;
    if (w.student) return DemoWorld._refusal(403, 'common.errForbidden');
    _ensureAssignments();
    final title = (r.body['title'] as String? ?? '').trim();
    if (title.isEmpty) return DemoWorld._refusal(400, 'common.errValidation', {'title': 'hw.validation.titleRequired'});
    final atts = <Map<String, Object?>>[];
    for (final fid in (r.body['attachment_ids'] as List? ?? const [])) {
      final meta = _file('$fid');
      if (meta == null) return DemoWorld._refusal(400, 'hw.errFileInvalid');
      atts.add({'file_id': meta['file_id'], 'name': meta['name'], 'content_type': meta['content_type']});
    }
    final t = w.now();
    final dueAt = (r.body['due_at'] as num?)?.toInt();
    final status = r.body['status'] == 'published' ? 'published' : 'draft';
    final a = <String, dynamic>{
      'id': w._id('assignment'),
      'course_id': cid,
      'title': title,
      'body': r.body['body'] as String? ?? '',
      'due_at': dueAt,
      'status': status,
      'max_score': (r.body['max_score'] as num?)?.toDouble(),
      'scores_released': false,
      'attachments': atts,
      'rev': 0,
      'created_at': t,
      'updated_at': t,
      'files_expire_at': (dueAt ?? t) + 365 * DemoWorld._day,
      'files_expired': false,
    };
    _assignments!.insert(0, a);
    _submissions[a['id'] as String] = {};
    if (status == 'published') _scheduleAutoSubmissions(a);
    return (201, _assignmentJson(a, t));
  }

  DemoAnswer _patchAssignment(DemoRequest r) {
    final a = _findAssignment(r.p[0]);
    if (a == null) return DemoWorld._missing;
    if (w.student) return DemoWorld._refusal(403, 'common.errForbidden');
    if (r.body['rev'] != a['rev']) return DemoWorld._conflict;
    final id = a['id'] as String;
    if (r.body['max_score'] is num) {
      final nextMax = (r.body['max_score'] as num).toDouble();
      final hasHigher = (_submissions[id]?.values ?? const []).any((s) => s['score'] is num && (s['score'] as num) > nextMax);
      if (hasHigher) return DemoWorld._refusal(400, 'common.errValidation', {'max_score': 'hw.validation.maxBelowScores'});
    }
    if (r.body.containsKey('attachment_ids')) {
      final atts = <Map<String, Object?>>[];
      for (final fid in (r.body['attachment_ids'] as List? ?? const [])) {
        final meta = _file('$fid');
        if (meta == null) return DemoWorld._refusal(400, 'hw.errFileInvalid');
        atts.add({'file_id': meta['file_id'], 'name': meta['name'], 'content_type': meta['content_type']});
      }
      a['attachments'] = atts;
    }
    final prevStatus = a['status'];
    if (r.body['title'] is String) a['title'] = (r.body['title'] as String).trim();
    if (r.body['body'] is String) a['body'] = r.body['body'];
    if (r.body.containsKey('due_at')) a['due_at'] = (r.body['due_at'] as num?)?.toInt();
    if (r.body['status'] is String) a['status'] = r.body['status'];
    if (r.body.containsKey('max_score')) a['max_score'] = (r.body['max_score'] as num?)?.toDouble();
    if (r.body['scores_released'] is bool) a['scores_released'] = r.body['scores_released'];
    a['rev'] = (a['rev'] as int) + 1;
    a['updated_at'] = w.now();
    if (prevStatus == 'draft' && a['status'] == 'published') _scheduleAutoSubmissions(a);
    return (200, _assignmentJson(a, w.now()));
  }

  DemoAnswer _deleteAssignment(DemoRequest r) {
    _ensureAssignments();
    final id = r.p[0];
    final before = _assignments!.length;
    _assignments!.removeWhere((a) => a['id'] == id);
    if (_assignments!.length == before) return DemoWorld._missing;
    _hwTimers.remove(id)?.cancel();
    _submissions.remove(id);
    _reveals.remove(id);
    _revealReplies.remove(id);
    return DemoWorld._gone;
  }

  DemoAnswer _keepFiles(DemoRequest r) {
    final a = _findAssignment(r.p[0]);
    if (a == null) return DemoWorld._missing;
    if (a['files_expired'] == true) return DemoWorld._refusal(409, 'hw.errFilesExpired');
    final base = (a['due_at'] as int?) ?? (a['created_at'] as int);
    final cur = (a['files_expire_at'] as int?) ?? (base + 365 * DemoWorld._day);
    final maxKeep = base + 3 * 365 * DemoWorld._day;
    if (cur >= maxKeep) return DemoWorld._refusal(409, 'hw.errKeepMax');
    final next = min(cur + 365 * DemoWorld._day, maxKeep);
    a['files_expire_at'] = next;
    return (200, {'files_expire_at': next});
  }

  DemoAnswer _listSubmissions(DemoRequest r) {
    final a = _findAssignment(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final id = a['id'] as String;
    final map = _submissions[id] ?? const <String, DemoJson>{};
    final students = w.studentsOf(a['course_id'] as String);
    final rows = [
      for (final s in students)
        () {
          final uid = s['user_id'] as String;
          final sub = map[uid];
          if (sub == null || sub['submitted'] != true) {
            return <String, dynamic>{...w._who(s), 'auditing': false, 'submitted': false};
          }
          return <String, dynamic>{
            ...w._who(s),
            'auditing': false,
            'submitted': true,
            'file_id': sub['file_id'],
            'file_name': sub['file_name'],
            'size_bytes': sub['size_bytes'],
            'files': sub['files'] ?? const <Object>[],
            'submitted_at': sub['submitted_at'],
            'version': sub['version'] ?? 1,
            'score': sub['score'],
            'feedback': sub['feedback'] ?? '',
            'graded_at': sub['graded_at'],
          };
        }(),
    ];
    return (200, {'results': rows, 'next_cursor': null});
  }

  DemoAnswer _gradeSubmission(DemoRequest r) {
    final a = _findAssignment(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final id = a['id'] as String;
    final uid = r.p[1];
    final studentExists = w.studentsOf(a['course_id'] as String).any((s) => s['user_id'] == uid);
    if (!studentExists) return DemoWorld._missing;
    final sub = _submissions[id]?[uid];
    if (sub == null || sub['submitted'] != true) return DemoWorld._refusal(409, 'hw.errNotSubmitted');
    final rawScore = r.body['score'];
    double? score;
    if (rawScore != null) {
      if (a['max_score'] == null) return DemoWorld._refusal(409, 'hw.errNoMaxScore');
      final sVal = (rawScore as num).toDouble();
      if (sVal < 0 || sVal > (a['max_score'] as num).toDouble()) {
        return DemoWorld._refusal(400, 'common.errValidation', {'score': 'hw.validation.scoreRange'});
      }
      score = (sVal * 100).round() / 100;
    }
    final expectedVer = (r.body['version'] as num?)?.toInt();
    if (expectedVer != null && expectedVer != (sub['version'] ?? 1)) return DemoWorld._conflict;
    final feedback = (r.body['feedback'] as String? ?? '').trim();
    final gradedAt = (score == null && feedback.isEmpty) ? null : w.now();
    sub
      ..['score'] = score
      ..['feedback'] = feedback
      ..['graded_at'] = gradedAt;
    return (200, {'user_id': uid, 'score': score, 'feedback': feedback, 'graded_at': gradedAt});
  }

  DemoAnswer _submitAssignment(DemoRequest r) {
    final a = _findAssignment(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final t = w.now();
    if (a['status'] == 'draft') return DemoWorld._refusal(409, 'hw.errNotPublished');
    if (_effectiveHwStatus(a, t) == 'closed') return DemoWorld._refusal(403, 'hw.errPastDue');
    final rawIds = r.body['file_ids'] is List
        ? [for (final x in r.body['file_ids'] as List) '$x']
        : (r.body['file_id'] is String ? [r.body['file_id'] as String] : <String>[]);
    final ids = rawIds.toSet().toList();
    if (ids.isEmpty || ids.length > _maxSubmissionFiles) return DemoWorld._refusal(400, 'hw.errFileInvalid');
    final fileMetas = <DemoJson>[];
    for (final fid in ids) {
      final meta = _file(fid);
      if (meta == null) return DemoWorld._refusal(400, 'hw.errFileInvalid');
      fileMetas.add({'file_id': fid, 'file_name': meta['name'], 'size_bytes': meta['size_bytes']});
    }
    final id = a['id'] as String;
    final gate = _reveals[id];
    final me = w._person(0);
    final meId = me['user_id'] as String;
    final map = _submissions[id] ??= {};
    final prev = map[meId];
    if (prev != null && prev['submitted'] == true && gate != null && t < (gate['until'] as int)) {
      return DemoWorld._refusal(409, 'hw.errRevealLocked');
    }
    final version = ((prev?['version'] as num?)?.toInt() ?? 0) + 1;
    map[meId] = {
      ...w._who(me),
      ...?prev,
      'submitted': true,
      'file_id': ids.first,
      'file_name': fileMetas.first['file_name'],
      'size_bytes': fileMetas.first['size_bytes'],
      'files': fileMetas,
      'submitted_at': t,
      'version': version,
    };
    return (200, {'file_id': ids.first, 'file_ids': ids, 'version': version, 'replaced': prev?['submitted'] == true});
  }

  DemoJson _revealOverviewJson(DemoJson a) {
    final id = a['id'] as String;
    final gate = _reveals[id];
    final subs = _submissions[id] ?? const <String, DemoJson>{};
    final replies = _revealReplies[id] ?? const <String, DemoJson>{};
    final results = <DemoJson>[];
    var ungraded = 0;
    for (final s in w.studentsOf(a['course_id'] as String)) {
      final uid = s['user_id'] as String;
      final sub = subs[uid];
      if (sub == null || sub['submitted'] != true) continue;
      final hasGrade = sub['graded_at'] != null && sub['score'] != null && _feedbackPoints('${sub['feedback'] ?? ''}').isNotEmpty;
      if (!hasGrade) ungraded++;
      final reply = replies[uid];
      if (sub['graded_at'] != null || reply != null) {
        final state = reply?['responded_at'] != null ? 'responded' : (reply != null ? 'opened' : 'not_opened');
        results.add({
          ...w._who(s),
          'state': state,
          'opened_at': reply?['opened_at'],
          'responded_at': reply?['responded_at'],
          'point': reply?['point'],
          'note': reply?['note'] ?? '',
          'revision_file_id': reply?['revision_file_id'],
          'revision_file_name': reply?['revision_file_name'],
          'result': reply?['result'],
        });
      }
    }
    return {
      'enabled': gate != null,
      'until': gate?['until'],
      'allow_revision': gate?['allow_revision'] == true,
      'reminded_at': gate?['reminded_at'],
      'scores_released': a['scores_released'] == true,
      'ungraded': ungraded,
      'counts': {
        'students': results.length,
        'not_opened': results.where((r) => r['state'] == 'not_opened').length,
        'opened': results.where((r) => r['state'] == 'opened').length,
        'responded': results.where((r) => r['state'] == 'responded').length,
        'to_review': results.where((r) => r['state'] == 'responded' && r['result'] == null).length,
      },
      'results': results,
    };
  }

  DemoAnswer _getReveal(DemoRequest r) {
    final a = _findAssignment(r.p[0]);
    return a == null ? DemoWorld._missing : (200, _revealOverviewJson(a));
  }

  DemoAnswer _putReveal(DemoRequest r) {
    final a = _findAssignment(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final id = a['id'] as String;
    final t = w.now();
    final cur = _reveals[id];
    if (cur != null && t >= (cur['until'] as int)) return DemoWorld._refusal(409, 'hw.errRevealClosed');
    if (cur == null) {
      if (a['max_score'] == null) return DemoWorld._refusal(409, 'hw.errNoMaxScore');
      if (a['scores_released'] == true) return DemoWorld._refusal(409, 'hw.errRevealReleased');
      if (_effectiveHwStatus(a, t) != 'closed') return DemoWorld._refusal(409, 'hw.errRevealStillOpen');
      final ov = _revealOverviewJson(a);
      final subsCount = (_submissions[id]?.values ?? const []).where((s) => s['submitted'] == true).length;
      if (subsCount == 0 || (ov['ungraded'] as int) > 0) return DemoWorld._refusal(409, 'hw.errRevealUngraded');
    }
    final until = (r.body['until'] as num?)?.toInt();
    if (until == null || until <= t || until > t + _revealMaxMs) {
      return DemoWorld._refusal(400, 'common.errValidation', {'until': 'hw.validation.revealUntil'});
    }
    _reveals[id] = {'until': until, 'allow_revision': r.body['allow_revision'] == true, 'reminded_at': cur?['reminded_at']};
    return (200, _revealOverviewJson(a));
  }

  DemoAnswer _deleteReveal(DemoRequest r) {
    final a = _findAssignment(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final gate = _reveals[a['id']];
    if (gate != null && w.now() >= (gate['until'] as int)) return DemoWorld._refusal(409, 'hw.errRevealClosed');
    _reveals.remove(a['id']);
    return DemoWorld._gone;
  }

  DemoAnswer _remindReveal(DemoRequest r) {
    final a = _findAssignment(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final gate = _reveals[a['id']];
    if (gate == null) return DemoWorld._refusal(409, 'hw.errRevealOff');
    final t = w.now();
    if (t >= (gate['until'] as int)) return DemoWorld._refusal(409, 'hw.errRevealClosed');
    final last = (gate['reminded_at'] as num?)?.toInt();
    if (last != null && t - last < _remindEveryMs) return DemoWorld._refusal(409, 'hw.errRevealRemindedRecently');
    gate['reminded_at'] = t;
    final waiting = (_revealOverviewJson(a)['counts'] as Map)['not_opened'] as int;
    final opened = (_revealOverviewJson(a)['counts'] as Map)['opened'] as int;
    return (200, {'students': waiting + opened});
  }

  DemoAnswer _resolveRevealReply(DemoRequest r) {
    final a = _findAssignment(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final uid = r.p[1];
    final reply = _revealReplies[a['id']]?[uid];
    if (reply == null || reply['responded_at'] == null) return DemoWorld._refusal(409, 'hw.errRevealNoResponse');
    final result = r.body['result'];
    if (result != 'accepted' && result != 'rejected') {
      return DemoWorld._refusal(400, 'common.errValidation', {'result': 'common.validation.invalidValue'});
    }
    reply['result'] = result;
    return (200, {'user_id': uid, 'result': result, 'resolved_at': w.now()});
  }

  DemoJson _myFeedbackView(DemoJson a, DemoJson gate, DemoJson sub, DemoJson? reply) {
    final t = w.now();
    final revealed = _scoreVisible(a, gate, reply, t);
    final feedback = '${sub['feedback'] ?? ''}';
    return {
      'until': gate['until'],
      'allow_revision': gate['allow_revision'] == true,
      'feedback': feedback,
      'points': _feedbackPoints(feedback),
      'graded_at': sub['graded_at'],
      'max_score': a['max_score'],
      'revealed': revealed,
      if (revealed) 'score': a['max_score'] == null ? null : sub['score'],
      'response': reply?['responded_at'] == null
          ? null
          : {
              'responded_at': reply!['responded_at'],
              'point': reply['point'],
              'note': reply['note'] ?? '',
              'revision_file_id': reply['revision_file_id'],
              'revision_file_name': reply['revision_file_name'],
              'result': reply['result'],
            },
    };
  }

  DemoAnswer _openMyFeedback(DemoRequest r) {
    final a = _findAssignment(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final id = a['id'] as String;
    final gate = _reveals[id];
    if (gate == null || a['status'] == 'draft') return DemoWorld._refusal(409, 'hw.errRevealOff');
    final meId = w._person(0)['user_id'] as String;
    final sub = _submissions[id]?[meId];
    if (sub == null || sub['submitted'] != true) return DemoWorld._refusal(409, 'hw.errNotSubmitted');
    if (sub['graded_at'] == null) return DemoWorld._refusal(409, 'hw.errRevealNotGraded');
    final replies = _revealReplies[id] ??= {};
    final reply = replies[meId] ??= {'opened_at': w.now()};
    return (200, _myFeedbackView(a, gate, sub, reply));
  }

  DemoAnswer _respondMyFeedback(DemoRequest r) {
    final a = _findAssignment(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final id = a['id'] as String;
    final gate = _reveals[id];
    if (gate == null || a['status'] == 'draft') return DemoWorld._refusal(409, 'hw.errRevealOff');
    final meId = w._person(0)['user_id'] as String;
    final sub = _submissions[id]?[meId];
    if (sub == null || sub['submitted'] != true) return DemoWorld._refusal(409, 'hw.errNotSubmitted');
    if (sub['graded_at'] == null) return DemoWorld._refusal(409, 'hw.errRevealNotGraded');
    final replies = _revealReplies[id] ??= {};
    final prev = replies[meId];
    final point = (r.body['point'] as String? ?? '').trim();
    final note = (r.body['note'] as String? ?? '').trim();
    final fileId = r.body['file_id'] as String?;
    if (prev?['responded_at'] != null) {
      if (prev!['point'] == point && prev['note'] == note && prev['revision_file_id'] == fileId) {
        return (200, _myFeedbackView(a, gate, sub, prev));
      }
      return DemoWorld._refusal(409, 'hw.errRevealResponded');
    }
    final t = w.now();
    if (t >= (gate['until'] as int)) return DemoWorld._refusal(409, 'hw.errRevealClosed');
    if (!_feedbackPoints('${sub['feedback'] ?? ''}').contains(point)) {
      return DemoWorld._refusal(400, 'common.errValidation', {'point': 'hw.validation.revealPoint'});
    }
    final noteLen = note.runes.length;
    if (noteLen > 200 || (fileId == null && noteLen < 20)) {
      return DemoWorld._refusal(400, 'common.errValidation', {'note': 'hw.validation.revealNote'});
    }
    String? revFileName;
    if (fileId != null) {
      if (gate['allow_revision'] != true) return DemoWorld._refusal(409, 'hw.errRevealNoRevision');
      final meta = _file(fileId);
      if (meta == null) return DemoWorld._refusal(400, 'hw.errFileInvalid');
      revFileName = meta['name'] as String?;
    }
    final reply = replies[meId] = {
      'opened_at': prev?['opened_at'] ?? t,
      'responded_at': t,
      'point': point,
      'note': note,
      'revision_file_id': fileId,
      'revision_file_name': revFileName,
      'result': null,
    };
    return (200, _myFeedbackView(a, gate, sub, reply));
  }

  DemoAnswer _home(DemoRequest _) {
    final base = w._home();
    if (!w.student) return (200, base);
    _ensureAssignments();
    final t = w.now();
    final meId = w._person(0)['user_id'] as String;
    final todo = <DemoJson>[
      for (final a in _assignments!)
        if (w.courses[a['course_id']] case final c?
            when c['archived_at'] == null && _effectiveHwStatus(a, t) == 'published' && _submissions[a['id']]?[meId]?['submitted'] != true)
          {
            'kind': 'submit',
            'course_id': a['course_id'],
            'course_title': w.courses[a['course_id']]?['title'],
            'assignment_id': a['id'],
            'title': a['title'],
            'due_at': a['due_at'],
          },
    ]..sort((a, b) => ((a['due_at'] as num?)?.toInt() ?? _never).compareTo((b['due_at'] as num?)?.toInt() ?? _never));
    return (200, {...base, 'todo': todo});
  }

  // ── 3. Peer review ──────────────────────────────────────

  final _peerTargets = <String, List<DemoJson>>{};
  final _peerReviews = <String, List<DemoJson>>{};

  DemoAnswer _setPeerTargets(DemoRequest r) {
    final id = r.p[0];
    final a = w._activity(id);
    if (a == null) return DemoWorld._missing;
    if (a['kind'] != 'peer') return DemoWorld._refusal(409, 'peer.errNotPeer');
    if (a['status'] != 'open') return DemoWorld._refusal(409, 'live.errClosed');
    final groupIds = [for (final g in (r.body['group_ids'] as List? ?? const [])) '$g'];
    final nowMs = w.now();
    final targets = [
      for (final gid in groupIds)
        {
          'group_id': gid,
          'group_name': w._courseDesk._groupsOf(a['course_id'] as String).where((g) => g['id'] == gid).firstOrNull?['name'] ?? gid,
          'opened_at': nowMs,
        },
    ];
    _peerTargets[id] = targets;
    final cid = a['course_id'] as String;
    w.push(cid, 'peer.targets', {'activity_id': id, 'targets': targets, 'group_ids': groupIds});
    _classRates(id, a);
    return (200, {'activity_id': id, 'targets': targets, 'group_ids': groupIds});
  }

  final _rating = <String, Timer>{};

  /// A fresh run: nobody rated yet, and no group is up.
  void _startPeer(String id) {
    _peerTargets[id] = [];
    _peerReviews[id] = [];
  }

  /// Who has rated in this run; null = the recorded one.
  Set<String>? _peerReviewers(String id) => switch (_peerReviews[id]) {
    null => null,
    final reviews => {for (final x in reviews) x['reviewer_id'] as String},
  };

  /// The class rates, a few people at a time: the groups that are up, or each other within a group. The page reads the
  /// results as they come.
  void _classRates(String id, DemoJson a) {
    _rating.remove(id)?.cancel();
    final criteria = DemoWorld._rows(a['peer'], 'criteria');
    final course = a['course_id'] as String;
    final reviews = _peerReviews[id] ??= [];
    final inter = (a['peer'] as Map?)?['mode'] != 'intra';
    final up = {for (final t in _peerTargets[id] ?? const <DemoJson>[]) t['group_id']};
    final people = {for (final s in w.studentsOf(course)) s['user_id']: s};
    final waiting =
        [
            for (final g in w._courseDesk._groupsOf(course))
              if (inter)
                for (final s in people.values)
                  if (up.contains(g['id']) && !_isIn(g, s['user_id'])) (key: 'g:${g['id']}', group: g['id'], user: null, by: s),
            if (!inter)
              for (final g in w._courseDesk._groupsOf(course))
                for (final target in DemoWorld._rows(g, 'members'))
                  for (final m in DemoWorld._rows(g, 'members'))
                    if (m['user_id'] != target['user_id'] && people.containsKey(m['user_id']))
                      (key: 'u:${target['user_id']}', group: null, user: target['user_id'], by: people[m['user_id']]!),
          ]
          ..removeWhere(
            (x) =>
                (w.student && x.by['user_id'] == w.me['id']) ||
                reviews.any((r) => r['reviewer_id'] == x.by['user_id'] && r['target_key'] == x.key),
          )
          ..shuffle(w.random);
    _rating[id] = Timer.periodic(const Duration(milliseconds: 900), (timer) {
      if (a['status'] != 'open' || waiting.isEmpty) return timer.cancel();
      for (var n = 0; n < 2 && waiting.isNotEmpty; n++) {
        final next = waiting.removeLast();
        reviews.add({
          'reviewer_id': next.by['user_id'],
          'reviewer_name': next.by['display_name'],
          'target_key': next.key,
          'target_group_id': next.group,
          'target_user_id': next.user,
          'scores': [
            for (final c in criteria)
              {
                'criterion_id': c['id'],
                'score': c['rating_enabled'] == false ? null : max(1, ((c['max_score'] as num?)?.toInt() ?? 5) - w.random.nextInt(3)),
                'comment': c['comment_enabled'] == true && w.random.nextInt(4) == 0
                    ? w.t('重點清楚，例子也很貼切。', 'Clear points and a fitting example.')
                    : null,
              },
          ],
          'submitted_at': w.now(),
        });
      }
    });
  }

  static bool _isIn(DemoJson group, Object? uid) => DemoWorld._rows(group, 'members').any((m) => m['user_id'] == uid);

  DemoAnswer _submitPeerReview(DemoRequest r) {
    final id = r.p[0];
    final a = w._activity(id);
    if (a == null) return DemoWorld._missing;
    if (a['kind'] != 'peer') return DemoWorld._refusal(409, 'peer.errNotPeer');
    if (a['status'] != 'open') return DemoWorld._refusal(409, 'live.errClosed');
    final peer = (a['peer'] as Map?) ?? const {};
    final mode = peer['mode'] as String? ?? 'inter';
    final meId = w.me['id'] as String;
    final myGroupId = w._courseDesk._groupsOf(a['course_id'] as String).where((g) => _isIn(g, meId)).firstOrNull?['id'];
    String targetKey;
    final targetGroupId = r.body['target_group_id'] as String?;
    final targetUserId = r.body['target_user_id'] as String?;
    if (mode == 'inter') {
      final openIds = {for (final t in _peerTargets[id] ?? const <DemoJson>[]) t['group_id'] as String};
      if (targetGroupId == null || !openIds.contains(targetGroupId)) return DemoWorld._refusal(409, 'peer.errNotTarget');
      if (targetGroupId == myGroupId) return DemoWorld._refusal(409, 'peer.errOwnGroup');
      targetKey = 'g:$targetGroupId';
    } else {
      if (targetUserId == null || targetUserId == meId) return DemoWorld._refusal(409, 'peer.errSelfReview');
      targetKey = 'u:$targetUserId';
    }
    final scores = [
      for (final s in (r.body['scores'] as List? ?? const []))
        if (s is Map) DemoJson.from(s),
    ];
    (_peerReviews[id] ??= [])
      ..removeWhere((x) => x['reviewer_id'] == meId && x['target_key'] == targetKey)
      ..add({
        'reviewer_id': meId,
        'reviewer_name': w.me['display_name'],
        'target_key': targetKey,
        'target_group_id': targetGroupId,
        'target_user_id': targetUserId,
        'scores': scores,
        'submitted_at': w.now(),
      });
    w.push(a['course_id'] as String, 'peer.reviewed', {'activity_id': id, 'target_key': targetKey});
    return (200, {'accepted': true, 'target_key': targetKey, 'rev': 1});
  }

  DemoAnswer _getPeerResults(DemoRequest r) {
    final id = r.p[0];
    final a = w._activity(id);
    if (a == null) return DemoWorld._missing;
    if (a['kind'] != 'peer') return DemoWorld._refusal(409, 'peer.errNotPeer');
    final reviews = _peerReviews[id];
    final targets = _peerTargets[id];
    if (id == DemoWorld.peerId && reviews == null && targets == null) return (200, w._peerResults());
    final peer = (a['peer'] as Map?) ?? w._peerSettings();
    final criteria = DemoWorld._rows(peer, 'criteria');
    final list = reviews ?? const <DemoJson>[];
    final groups = w._courseDesk._groupsOf(a['course_id'] as String);
    final slots = [
      for (final g in groups)
        if (peer['mode'] != 'intra')
          {'key': 'g:${g['id']}', 'target_type': 'group', 'group_id': g['id'], 'group_name': g['name']}
        else
          for (final m in DemoWorld._rows(g, 'members'))
            {
              'key': 'u:${m['user_id']}',
              'target_type': 'user',
              'group_id': g['id'],
              'group_name': g['name'],
              'user_id': m['user_id'],
              'display_name': m['display_name'],
            },
    ];
    final targetRows = [
      for (final slot in slots)
        () {
          final forGroup = list.where((x) => x['target_key'] == slot['key']).toList();
          final critSummaries = [
            for (final c in criteria)
              () {
                final cid = c['id'] as String;
                final maxScore = (c['max_score'] as num?)?.toInt() ?? 5;
                final vals = [
                  for (final rev in forGroup)
                    for (final s in (rev['scores'] as List))
                      if ((s as Map)['criterion_id'] == cid && s['score'] is num) (s['score'] as num).toDouble(),
                ];
                final avg = vals.isEmpty ? null : LiveDesk._r2(vals.reduce((a, b) => a + b) / vals.length);
                final dist = List<int>.filled(maxScore, 0);
                for (final v in vals) {
                  final idx = v.round().clamp(1, maxScore) - 1;
                  dist[idx]++;
                }
                return {'criterion_id': cid, 'avg': avg, 'count': vals.length, 'distribution': dist};
              }(),
          ];
          final avgs = [for (final c in critSummaries) ?(c['avg'] as double?)];
          final totalAvg = avgs.isEmpty ? null : LiveDesk._r2(avgs.reduce((a, b) => a + b));
          return {
            ...slot,
            'rank': null,
            'reviewer_count': forGroup.length,
            'total_avg': totalAvg,
            'criteria': critSummaries,
            'comments': [
              for (final rev in forGroup)
                for (final s in (rev['scores'] as List))
                  if ((s as Map)['comment'] is String && (s['comment'] as String).trim().isNotEmpty)
                    {
                      'criterion_id': s['criterion_id'],
                      'comment': s['comment'],
                      'submitted_at': rev['submitted_at'],
                      'reviewer_name': w.student ? null : rev['reviewer_name'],
                    },
            ],
          };
        }(),
    ]..sort((a, b) => ((b['total_avg'] as double?) ?? -1).compareTo((a['total_avg'] as double?) ?? -1));
    for (final (i, row) in targetRows.indexed) {
      if (row['total_avg'] == null) continue;
      row['rank'] = i > 0 && targetRows[i - 1]['total_avg'] == row['total_avg'] ? targetRows[i - 1]['rank'] : i + 1;
    }
    return (
      200,
      {
        'activity_id': id,
        'run_no': a['run_no'] ?? 1,
        ...peer,
        'source': a['status'] == 'open' ? 'live' : 'd1',
        'phase': a['status'],
        'anonymous': a['anonymous'] == true,
        'current_targets': targets ?? const <Object>[],
        'reviewer_count': {for (final x in list) x['reviewer_id']}.length,
        'targets': targetRows,
      },
    );
  }

  // ── 4. Exam tools (windows, corrections, grading) ───────

  final _windows = <String, DemoJson>{};
  final _previews = <String, DemoJson>{};
  final _corrections = <String, List<DemoJson>>{};

  /// SDD §22.58.7: appeals by exam, and the exams where staff switched them off.
  final _appeals = <String, List<DemoJson>>{};
  final _appealsOff = <String>{};

  DemoJson _windowsFor(String aid, DemoJson a) => _windows[aid] ??= w._windowsView(aid);

  DemoJson _upsertWindow(DemoJson a, DemoJson view, DemoJson student, DemoJson input) {
    final uid = student['user_id'] as String;
    final list = (view['results'] as List).cast<DemoJson>();
    final idx = list.indexWhere((x) => x['user_id'] == uid);
    final prevRev = idx >= 0 ? (list[idx]['rev'] as num?)?.toInt() ?? 0 : 0;
    final t = w.now();
    final makeupStart = (input['makeup_starts_at'] as num?)?.toInt();
    final makeupEnd = (input['makeup_ends_at'] as num?)?.toInt();
    final extraSec = (input['extra_sec'] as num?)?.toInt();
    final multPct = (input['multiplier_pct'] as num?)?.toInt();
    String state;
    bool pending;
    int? myEndsAt;
    if (makeupStart != null && makeupEnd != null) {
      if (t < makeupStart) {
        state = 'pending';
        pending = true;
      } else if (t < makeupEnd) {
        state = 'makeup';
        pending = false;
        myEndsAt = makeupEnd;
      } else {
        state = 'closed';
        pending = false;
      }
    } else if (a['status'] == 'open') {
      state = 'extended';
      pending = true;
      myEndsAt = ((a['ends_at'] as num?)?.toInt() ?? t) + (extraSec ?? 0) * 1000;
    } else {
      state = 'closed';
      pending = false;
    }
    final row = <String, dynamic>{
      ...w._who(student),
      'run_no': a['run_no'] ?? 1,
      'extra_sec': extraSec,
      'multiplier_pct': multPct,
      'makeup_starts_at': makeupStart,
      'makeup_ends_at': makeupEnd,
      'reason': input['reason'] ?? 'other',
      'note': input['note'],
      'rev': prevRev + 1,
      'state': state,
      'my_ends_at': myEndsAt,
      'pending': pending,
      'active': true,
      'submission_status': idx >= 0 ? list[idx]['submission_status'] : null,
    };
    if (idx >= 0) {
      list[idx] = row;
    } else {
      list.add(row);
    }
    view['pending_count'] = list.where((x) => x['pending'] == true).length;
    w.push(a['course_id'] as String, 'exam.window', {
      'activity_id': a['id'],
      'user_id': uid,
      'run_no': a['run_no'] ?? 1,
      'state': state,
      'my_ends_at': myEndsAt,
    });
    return row;
  }

  DemoAnswer _getWindows(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    return (200, _windowsFor(r.p[0], a));
  }

  DemoAnswer _putWindow(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final uid = r.p[1];
    final student = w.studentsOf(a['course_id'] as String).where((s) => s['user_id'] == uid).firstOrNull;
    if (student == null) return DemoWorld._missing;
    final view = _windowsFor(r.p[0], a);
    final existing = (view['results'] as List).cast<DemoJson>().where((x) => x['user_id'] == uid).firstOrNull;
    if (r.body['rev'] != null && existing != null && r.body['rev'] != existing['rev']) return DemoWorld._conflict;
    return (200, _upsertWindow(a, view, student, r.body));
  }

  DemoAnswer _bulkWindows(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final view = _windowsFor(r.p[0], a);
    final students = w.studentsOf(a['course_id'] as String);
    final results = <DemoJson>[];
    for (final uid in (r.body['user_ids'] as List? ?? const [])) {
      final s = students.where((x) => x['user_id'] == uid).firstOrNull;
      if (s != null) results.add(_upsertWindow(a, view, s, r.body));
    }
    return (200, {'results': results});
  }

  DemoAnswer _deleteWindow(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final view = _windowsFor(r.p[0], a);
    final list = (view['results'] as List).cast<DemoJson>();
    final before = list.length;
    list.removeWhere((x) => x['user_id'] == r.p[1]);
    if (list.length == before) return DemoWorld._missing;
    view['pending_count'] = list.where((x) => x['pending'] == true).length;
    w.push(a['course_id'] as String, 'exam.window', {
      'activity_id': a['id'],
      'user_id': r.p[1],
      'run_no': a['run_no'] ?? 1,
      'state': null,
      'my_ends_at': null,
    });
    return DemoWorld._gone;
  }

  Set<String> _overrides(DemoRequest r) => {for (final x in r.body['override_manual'] as List? ?? const []) '$x'};

  DemoAnswer _previewCorrection(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    if (a['status'] != 'closed') return DemoWorld._refusal(409, 'live.errNotClosed');
    final item = DemoWorld._rows(a, 'items').where((i) => i['id'] == r.p[1]).firstOrNull;
    if (item == null) return DemoWorld._missing;
    final change = r.body['change'] is Map ? DemoJson.from(r.body['change'] as Map) : <String, dynamic>{};
    final (:students, :changes, :counts, :sameKey) = w.liveDesk._correct(a, item, change, _overrides(r));
    final preview = _previews['${r.p[0]}:${r.p[1]}'] = {
      'digest': w._id('digest'),
      'no_change': changes.isEmpty && sameKey,
      'roster_frozen': false,
      'revealed': a['revealed'] == true,
      'pending_windows': (_windows[r.p[0]]?['pending_count'] as int?) ?? 0,
      'counts': counts,
      'students': students,
    };
    return (200, preview);
  }

  DemoAnswer _applyCorrection(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    if (a['status'] != 'closed') return DemoWorld._refusal(409, 'live.errNotClosed');
    final items = DemoWorld._rows(a, 'items');
    final itemIdx = items.indexWhere((i) => i['id'] == r.p[1]);
    if (itemIdx < 0) return DemoWorld._missing;
    final key = '${r.p[0]}:${r.p[1]}';
    final preview = _previews[key];
    if (preview == null || r.body['digest'] != preview['digest']) return DemoWorld._refusal(409, 'exam.errCorrectionStale');
    final change = r.body['change'] is Map ? DemoJson.from(r.body['change'] as Map) : <String, dynamic>{};
    final op = change['op'] as String? ?? 'full_credit';
    final item = (a['items'] as List)[itemIdx] as Map<String, dynamic>;
    final (students: _, :changes, counts: _, sameKey: _) = w.liveDesk._correct(a, item, change, _overrides(r), apply: true);
    _previews.remove(key);
    final corr = <String, dynamic>{
      'id': w._id('corr'),
      'item_id': r.p[1],
      'item_no': itemIdx + 1,
      'op': op,
      'reason': r.body['reason'] as String? ?? '',
      'actor_name': w.me['display_name'],
      'created_at': w.now(),
      'roster_frozen': false,
      'changes': changes,
    };
    (_corrections[r.p[0]] ??= []).insert(0, corr);
    return (200, corr);
  }

  DemoJson? _myAppeal(String aid, Object? itemId) =>
      (_appeals[aid] ?? const <DemoJson>[]).where((x) => x['item_id'] == itemId && x['user_id'] == w._person(0)['user_id']).firstOrNull;

  DemoAnswer _getAppeals(DemoRequest r) =>
      (200, {'enabled': !_appealsOff.contains(r.p[0]), 'results': _appeals[r.p[0]] ?? const <DemoJson>[]});

  DemoAnswer _postAppeal(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final items = (a['items'] as List? ?? const []).cast<Map<dynamic, dynamic>>();
    final me = w._person(0);
    final body = r.body as Map;
    final list = _appeals[r.p[0]] ??= [];
    final row = <String, dynamic>{
      'id': 'appeal-${list.length + 1}',
      'item_id': r.p[1],
      'item_no': items.indexWhere((i) => i['id'] == r.p[1]) + 1,
      'user_id': me['user_id'],
      'display_name': me['display_name'],
      'category': body['category'],
      'text': body['text'],
      'status': 'open',
    };
    list.add(row);
    return (201, {'id': row['id'], 'status': 'open'});
  }

  DemoAnswer _answerAppeal(DemoRequest r) {
    final row = (_appeals[r.p[0]] ?? const <DemoJson>[]).where((x) => x['id'] == r.p[1]).firstOrNull;
    if (row == null) return DemoWorld._missing;
    final body = r.body as Map;
    row['status'] = body['decision'];
    final text = body['text'] as String? ?? '';
    row['answer'] = text.isEmpty ? null : text;
    return (200, {'id': row['id'], 'status': row['status']});
  }

  DemoAnswer _putAppealSettings(DemoRequest r) {
    final enabled = (r.body as Map)['enabled'] == true;
    enabled ? _appealsOff.remove(r.p[0]) : _appealsOff.add(r.p[0]);
    return (200, {'enabled': enabled});
  }

  DemoAnswer _getCorrections(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final list = _corrections[r.p[0]] ?? const <DemoJson>[];
    if (!w.student) return (200, {'results': list, 'versions': const <Object>[]});
    if (a['revealed'] != true) return (200, {'results': const <Object>[]});
    final meId = w._person(0)['user_id'];
    final mine = <DemoJson>[];
    for (final c in list) {
      for (final ch in (c['changes'] as List? ?? const [])) {
        final row = ch as Map;
        if (row['user_id'] == meId) {
          mine.add({
            'id': c['id'],
            'item_id': c['item_id'],
            'item_no': c['item_no'],
            'reason': c['reason'],
            'item_before': row['item_before'],
            'item_after': row['item_after'],
            'total_before': row['total_before'],
            'total_after': row['total_after'],
          });
        }
      }
    }
    final questions = [
      for (final i in (a['items'] as List? ?? const []).cast<Map<dynamic, dynamic>>())
        {
          'item_id': i['id'],
          'by': 'key',
          'changes': const <Object>[],
          'can_appeal': !_appealsOff.contains(r.p[0]) && _myAppeal(r.p[0], i['id']) == null,
          'appeal': _myAppeal(r.p[0], i['id']),
        },
    ];
    return (200, {'results': mine, 'questions': questions});
  }

  // ── 5. Learning tools & decision card ───────────────────

  final _reasonsEnabled = <String, bool>{};
  final _learning = <String, _LearningState>{};
  final _decisions = <String, DemoJson>{};

  /// Verification question → the card it was opened from.
  final _verifies = <String, ({String source, DemoJson card})>{};

  bool _asksConfidence(DemoJson a) => _learning[a['id']]?.confidence == true && _supportsLearning(a);
  bool _asksReason(DemoJson a) => _reasonsEnabled[a['id']] == true && _supportsLearning(a);

  bool _supportsLearning(DemoJson a) {
    final kind = a['kind'];
    if (kind != 'question' && kind != 'quick') return false;
    if ((a['answer_mode'] ?? 'individual') != 'individual') return false;
    final items = DemoWorld._rows(a, 'items');
    if (items.length != 1) return false;
    final type = items.first['type'];
    return (type == 'single' || type == 'multi') && items.first['require_image'] != true;
  }

  bool _hasKey(DemoJson a) => DemoWorld._rows(DemoWorld._rows(a, 'items').firstOrNull, 'options').any((o) => o['is_correct'] == true);

  static const _reasonsMin = 3;

  DemoAnswer _getReasons(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final supported = _supportsLearning(a);
    final closed = supported && a['status'] == 'closed';
    // A second vote without a reason leaves the first one's, with the options it was written for.
    final reasons = [
      if (closed)
        for (final row in w.liveDesk._answersFor(a))
          for (final vote in [row['reason'] is String ? row : LiveDesk._asMap(row['first'])])
            if (vote?['reason'] case final String reason) (reason: reason, options: _picked(vote!)..sort()),
    ];
    final size = <String, int>{};
    for (final x in reasons) {
      size.update(x.options.join(), (n) => n + 1, ifAbsent: () => 1);
    }
    return (
      200,
      {
        'activity_id': r.p[0],
        'status': a['status'],
        'supported': supported,
        'enabled': _reasonsEnabled[r.p[0]] == true,
        'minimum': _reasonsMin,
        'count': closed ? reasons.length : null,
        'truncated': false,
        'results': [
          if (reasons.length >= _reasonsMin)
            for (final x in reasons..sort((a, b) => a.reason.compareTo(b.reason)))
              {'reason': x.reason, 'option_ids': size[x.options.join()]! >= _reasonsMin ? x.options : null},
        ],
      },
    );
  }

  DemoAnswer _putReasons(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    if (!_supportsLearning(a)) return DemoWorld._refusal(409, 'learning.errNotSupported');
    final enabled = _reasonsEnabled[r.p[0]] = r.body['enabled'] == true;
    if (a['status'] == 'open') w.liveDesk._pushState(a);
    return (200, {'enabled': enabled});
  }

  DemoJson? _transferSummary(DemoJson a, String? transferId) {
    if (transferId == null) return null;
    final target = w._activity(transferId);
    if (target == null || target['course_id'] != a['course_id']) return null;
    return {
      'activity_id': target['id'],
      'title': target['title'],
      'status': target['status'],
      'comparable': (target['anonymous'] == true) == (a['anonymous'] == true),
    };
  }

  static List<String> _picked(DemoJson vote) => LiveDesk._asStrings((vote['answer'] as Map?)?['options']);

  DemoJson _votes(DemoJson item, List<DemoJson> votes, {required bool keyed}) => {
    'answered': votes.length,
    'option_counts': {
      for (final o in DemoWorld._rows(item, 'options')) o['id'] as String: votes.where((v) => _picked(v).contains(o['id'])).length,
    },
    'correct_count': keyed ? votes.where((v) => v['is_correct'] == true).length : null,
  };

  static String? _verdict(DemoJson first, DemoJson? second) {
    bool understands(DemoJson v) => (v['correct_count'] as int) >= (v['answered'] as int) * 0.7;
    if (first['correct_count'] == null) return null;
    if ((first['answered'] as int) < 5) return 'insufficient_data';
    if (understands(first)) return 'understood';
    if (second == null) return 'needs_discussion';
    return understands(second) ? 'understood_after_discussion' : 'not_understood';
  }

  DemoAnswer _getLearning(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final settings = _learning[r.p[0]] ?? _LearningState();
    final supported = _supportsLearning(a);
    final rows = supported ? w.liveDesk._answersFor(a) : const <DemoJson>[];
    final endsAt = w.liveDesk._runOf(r.p[0])?.discussionEndsAt;
    final discussing = a['status'] == 'open' && endsAt != null && w.now() < endsAt;
    final keyed = supported && _hasKey(a);
    final both = rows.where((x) => x['first'] is Map).toList();
    final twoRounds = endsAt != null || both.isNotEmpty;
    DemoJson? result;
    if (rows.isNotEmpty) {
      final item = DemoWorld._rows(a, 'items').first;
      final sure = rows.where((x) => x['confidence'] is String).toList();
      int n(String side, bool right) =>
          sure.where((x) => (x['confidence'] == 'sure') == (side == 'sure') && x['is_correct'] == right).length;
      final now = _votes(item, rows, keyed: keyed);
      final first = _votes(item, [for (final x in both) DemoJson.from(x['first'] as Map)], keyed: keyed);
      int moved(bool from, bool to) =>
          both.where((x) => ((x['first'] as Map)['is_correct'] == true) == from && (x['is_correct'] == true) == to).length;
      result = {
        'item_id': item['id'],
        'confidence': sure.isEmpty
            ? null
            : {
                'answered': sure.length,
                'levels': [
                  for (final level in LiveDesk._confidence)
                    {
                      'level': level,
                      'answered': sure.where((x) => x['confidence'] == level).length,
                      'keyed': keyed ? sure.where((x) => x['confidence'] == level).length : 0,
                      'correct': sure.where((x) => x['confidence'] == level && x['is_correct'] == true).length,
                    },
                ],
                'quadrants': {
                  'sure_correct': n('sure', true),
                  'sure_wrong': n('sure', false),
                  'unsure_correct': n('unsure', true),
                  'unsure_wrong': n('unsure', false),
                },
              },
        'rounds': !twoRounds
            ? null
            : {
                'first': first,
                'second': discussing ? null : now,
                'revoted': both.where((x) => x['revoted'] == true).length,
                'changed': both.where((x) => _changed(x)).length,
                'transitions': discussing || !keyed
                    ? null
                    : {
                        'right_right': moved(true, true),
                        'right_wrong': moved(true, false),
                        'wrong_right': moved(false, true),
                        'wrong_wrong': moved(false, false),
                      },
              },
        'verdict': twoRounds ? _verdict(first, discussing ? null : now) : _verdict(now, null),
      };
    }
    return (
      200,
      {
        'activity_id': r.p[0],
        'run_no': a['run_no'] ?? 1,
        'status': a['status'],
        'supported': supported,
        'settings': {'confidence': settings.confidence, 'transfer': _transferSummary(a, settings.transferId)},
        'two_rounds': twoRounds,
        'discussion_ends_at': a['status'] == 'open' ? endsAt : null,
        'answered': rows.length,
        'suppressed': false,
        'result': result,
        'transfer_result': discussing ? null : _transferResult(rows, settings.transferId, twoRounds: twoRounds),
      },
    );
  }

  static bool _changed(DemoJson row) {
    final before = _picked(DemoJson.from(row['first'] as Map)).toSet(), after = _picked(row).toSet();
    return before.length != after.length || !before.containsAll(after);
  }

  /// First vote → second vote → the transfer question, over the same students.
  DemoJson? _transferResult(List<DemoJson> rows, String? transferId, {required bool twoRounds}) {
    final target = transferId == null ? null : w._activity(transferId);
    if (rows.isEmpty || target == null || (target['status'] != 'open' && target['status'] != 'closed')) return null;
    final after = {for (final x in w.liveDesk._answersFor(target)) x['user_id']: x['is_correct'] == true};
    final matched = [
      for (final x in rows)
        if (after.containsKey(x['user_id']) && (!twoRounds || x['first'] is Map)) x,
    ];
    bool first(DemoJson x) => (x['first'] as Map?)?['is_correct'] == true;
    bool second(DemoJson x) => x['is_correct'] == true;
    bool third(DemoJson x) => after[x['user_id']]!;
    final right = matched.where(second).toList();
    final gained = right.where((x) => !first(x)).toList();
    return {
      'matched': matched.length,
      'first_correct': twoRounds ? matched.where(first).length : null,
      'second_correct': right.length,
      'transfer_correct': matched.where(third).length,
      'conformity': {'base': right.length, 'wrong': right.where((x) => !third(x)).length},
      'gained': twoRounds ? {'base': gained.length, 'wrong': gained.where((x) => !third(x)).length} : null,
    };
  }

  DemoAnswer _putLearning(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    if (!_supportsLearning(a)) return DemoWorld._refusal(409, 'learning.errNotSupported');
    final state = _learning[r.p[0]] ??= _LearningState();
    if (r.body.containsKey('transfer_activity_id')) {
      final tid = r.body['transfer_activity_id'] as String?;
      final target = tid == null || tid == a['id'] ? null : w._activity(tid);
      if (tid != null && (target == null || target['course_id'] != a['course_id'] || !_supportsLearning(target) || !_hasKey(target))) {
        return DemoWorld._refusal(400, 'common.errValidation', {'transfer_activity_id': 'learning.validation.transferNotUsable'});
      }
      state.transferId = tid;
    }
    if (r.body['confidence'] is bool) {
      state.confidence = r.body['confidence'] as bool;
      if (a['status'] == 'open') w.liveDesk._pushState(a);
    }
    return (200, {'confidence': state.confidence, 'transfer': _transferSummary(a, state.transferId)});
  }

  DemoAnswer _postRounds(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    if (r.body['action'] == 'revote') return w.liveDesk._endDiscussion(a);
    if (!_supportsLearning(a)) return DemoWorld._refusal(409, 'learning.errNotSupported');
    return w.liveDesk._startDiscussion(a, (r.body['discussion_sec'] as num?)?.toInt() ?? 90);
  }

  /// Ends this question without showing its answer, then opens the linked one.
  DemoAnswer _pushTransfer(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final tid = _learning[r.p[0]]?.transferId;
    if (tid == null) return DemoWorld._refusal(409, 'learning.errNoTransfer');
    final target = w._activity(tid);
    if (target == null || (target['status'] != 'ready' && target['status'] != 'open')) {
      return DemoWorld._refusal(409, 'learning.errTransferNotReady');
    }
    if (a['status'] == 'open') w.liveDesk._closeActivity(a, 'manual');
    if (target['status'] == 'open') return (200, w.liveDesk._liveState(target));
    return (200, w.liveDesk._openActivity(target, const {}));
  }

  DemoAnswer _getDecision(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    return (200, _decisionView(a));
  }

  /// A re-opened question starts without the card of the time before.
  DemoJson? _cardOf(DemoJson a) => switch (_decisions[a['id']]) {
    final card? when card['opened_at'] == a['opened_at'] => card,
    _ => null,
  };

  DemoJson _decisionView(DemoJson a) {
    final card = _cardOf(a);
    final linked = _learning[a['id']]?.transferId;
    final verify = linked == null ? null : w._activity(linked);
    final from = _verifies[a['id']];
    DemoJson? repair;
    if (from != null) {
      final rows = a['status'] == 'closed' ? w.liveDesk._answersFor(a) : const <DemoJson>[];
      final right = rows.where((x) => x['is_correct'] == true).length;
      repair = {
        'source_activity_id': from.source,
        'verdict': a['status'] != 'closed'
            ? null
            : (rows.length < 12 ? 'insufficient_data' : (right * 100 >= rows.length * 70 ? 'repaired' : 'not_repaired')),
        if (a['status'] == 'closed') ...{
          'answered': rows.length,
          'correct_rate': rows.isEmpty ? null : right / rows.length,
          'cluster_rate': null,
        },
      };
    }
    return {
      'card': card == null
          ? null
          : {
              ...card,
              'actions': {
                'discuss': a['status'] == 'open' && card['round'] == 1,
                'verify': verify != null && (verify['status'] == 'ready' || verify['status'] == 'open')
                    ? {'activity_id': verify['id'], 'title': verify['title']}
                    : null,
              },
            },
      'repair': repair,
    };
  }

  DemoAnswer _takeDecision(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    if (!_supportsLearning(a) || !_hasKey(a)) return DemoWorld._refusal(409, 'learning.errNotSupported');
    if (a['status'] != 'open' && a['status'] != 'closed') return DemoWorld._refusal(409, 'live.errClosed');
    if (a['status'] == 'open') {
      final held = w.liveDesk._hold(a);
      if (held.$1 != 200) return held;
    }
    final rows = w.liveDesk._answersFor(a);
    final round = rows.any((x) => x['first'] is Map) ? 2 : 1;
    final before = _cardOf(a);
    if (before != null && before['round'] == round && before['teacher_action'] != null) return (200, _decisionView(a));
    final answered = rows.length;
    final joined = max(answered, w.studentsOf(a['course_id'] as String).length);
    final correct = rows.where((x) => x['is_correct'] == true).length;
    final counts = [
      for (final o in DemoWorld._rows(DemoWorld._rows(a, 'items').first, 'options'))
        if (o['is_correct'] != true) (id: o['id'], n: rows.where((x) => _picked(x).contains(o['id'])).length),
    ]..sort((x, y) => y.n.compareTo(x.n));
    final top = counts.where((x) => x.n > 0).firstOrNull;
    final missing = joined - answered;
    final low = missing * 100 > joined * 20;
    final tooFew = answered < 12 || missing * 100 > joined * 40;
    final sure = rows.where((x) => x['confidence'] is String);
    _decisions[r.p[0]] = {
      'opened_at': a['opened_at'],
      'round': round,
      'thresholds_version': 'global_v1',
      'recommendation': tooFew
          ? 'insufficient'
          : (correct * 100 > answered * 70 ? 'advance' : (correct * 100 >= answered * 35 ? 'discuss' : 'reteach')),
      'confidence': tooFew ? 'insufficient' : (answered < 15 ? 'low' : (answered >= 30 && !low ? 'high' : 'medium')),
      'low_participation': low,
      'joined': joined,
      'answered': answered,
      'suppressed': false,
      'correct_rate': answered == 0 ? null : correct / answered,
      'nonresponse_rate': joined == 0 ? null : missing / joined,
      'distractor': top == null ? null : {'option_id': top.id, 'rate': top.n / answered, 'clustered': top.n * 100 >= answered * 25},
      'sure_wrong': sure.isEmpty ? null : sure.where((x) => x['confidence'] == 'sure' && x['is_correct'] == false).length,
      'teacher_action': null,
      'chosen_action': null,
      'override_reason': null,
    };
    return (200, _decisionView(a));
  }

  DemoAnswer _actOnDecision(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    final card = _cardOf(a);
    if (card == null || card['teacher_action'] != null) return DemoWorld._refusal(409, 'learning.errNoCard');
    final action = r.body['action'] as String? ?? 'ignore';
    final open = a['status'] == 'open';
    String? verifyId;
    if (action == 'discuss') {
      if (!open || card['round'] != 1) return DemoWorld._refusal(409, 'live.errClosed');
      final started = w.liveDesk._startDiscussion(a, 90);
      if (started.$1 != 200) return started;
    } else if (action == 'verify') {
      final opened = _pushTransfer(r);
      if (opened.$1 != 200) return opened;
      verifyId = (opened.$2! as Map)['activity_id'] as String;
      _verifies[verifyId] = (source: r.p[0], card: card);
    } else {
      if (action == 'advance') w.liveDesk._patchActivityLive(r.p[0], {'revealed': true});
      if (open) w.liveDesk._closeActivity(a, 'manual');
    }
    const suggested = {'advance': 'advance', 'discuss': 'discuss', 'reteach': 'verify'};
    card['teacher_action'] = action == 'ignore' ? 'ignored' : (action == suggested[card['recommendation']] ? 'accepted' : 'changed');
    card['chosen_action'] = action == 'ignore' ? null : action;
    return (200, {'action': action, 'verify_activity_id': verifyId});
  }

  DemoAnswer _overrideDecisionReason(DemoRequest r) {
    final a = w._activity(r.p[0]);
    final card = a == null ? null : _cardOf(a);
    if (card == null || card['teacher_action'] != 'changed') return DemoWorld._refusal(409, 'learning.errNoCard');
    return (200, {'reason': card['override_reason'] = r.body['reason']});
  }

  /// Ready questions that could check this one; the demo offers every usable one of the course.
  DemoAnswer _transferSuggestions(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    if (!_supportsLearning(a) || !_hasKey(a)) return (200, {'suggestions': const <Object>[]});
    final tags = LiveDesk._asStrings(a['tags']).toSet();
    return (
      200,
      {
        'suggestions': [
          for (final c in w._activities.values)
            if (c['id'] != a['id'] && c['course_id'] == a['course_id'] && c['status'] == 'ready' && _supportsLearning(c) && _hasKey(c))
              {
                'activity_id': c['id'],
                'title': c['title'],
                'shared_misconceptions': 0,
                'shared_tags': LiveDesk._asStrings(c['tags']).where(tags.contains).length,
                'same_folder': c['folder_id'] != null && c['folder_id'] == a['folder_id'],
              },
        ].take(5).toList(),
      },
    );
  }

  // ── routes ────────────────────────────────────────────────

  late final Map<String, DemoHandler> routes = {
    // Files.
    'POST /uploads': _createUpload,
    'PUT /uploads/:id': _putUpload,
    'POST /uploads/:id/download-url': _downloadUrl,
    'GET /files/:id': _serveFile,

    // Assignments & feedback-first.
    'GET /courses/:cid/assignments': _listAssignments,
    'POST /courses/:cid/assignments': _createAssignment,
    'PATCH /assignments/:id': _patchAssignment,
    'DELETE /assignments/:id': _deleteAssignment,
    'POST /assignments/:id/keep-files': _keepFiles,
    'GET /assignments/:id/submissions': _listSubmissions,
    'PUT /assignments/:id/submissions/:uid/grade': _gradeSubmission,
    'PUT /assignments/:id/my-submission': _submitAssignment,
    'GET /assignments/:id/feedback-first': _getReveal,
    'PUT /assignments/:id/feedback-first': _putReveal,
    'DELETE /assignments/:id/feedback-first': _deleteReveal,
    'POST /assignments/:id/feedback-first/remind': _remindReveal,
    'PUT /assignments/:id/feedback-first/replies/:uid': _resolveRevealReply,
    'PUT /assignments/:id/my-feedback/open': _openMyFeedback,
    'PUT /assignments/:id/my-feedback/response': _respondMyFeedback,
    'GET /me/home': _home,

    // Peer review.
    'PUT /activities/:id/peer/targets': _setPeerTargets,
    'POST /activities/:id/peer-reviews': _submitPeerReview,
    'GET /activities/:id/peer/results': _getPeerResults,

    // Exam tools.
    'GET /activities/:id/windows': _getWindows,
    'PUT /activities/:id/windows/:uid': _putWindow,
    'POST /activities/:id/windows:bulk': _bulkWindows,
    'DELETE /activities/:id/windows/:uid': _deleteWindow,
    'POST /activities/:id/items/:item/corrections:preview': _previewCorrection,
    'POST /activities/:id/items/:item/corrections': _applyCorrection,
    'GET /activities/:id/corrections': _getCorrections,
    'GET /activities/:id/appeals': _getAppeals,
    'POST /activities/:id/items/:item/appeals': _postAppeal,
    'PATCH /activities/:id/appeals/:appeal': _answerAppeal,
    'PUT /activities/:id/appeal-settings': _putAppealSettings,

    // Learning tools & decision card.
    'GET /activities/:id/reasons': _getReasons,
    'PUT /activities/:id/reasons': _putReasons,
    'GET /activities/:id/learning': _getLearning,
    'PUT /activities/:id/learning': _putLearning,
    'POST /activities/:id/rounds': _postRounds,
    'POST /activities/:id/transfer/push': _pushTransfer,
    'GET /activities/:id/decision': _getDecision,
    'POST /activities/:id/decision': _takeDecision,
    'POST /activities/:id/decision/action': _actOnDecision,
    'PUT /activities/:id/decision/reason': _overrideDecisionReason,
    'GET /activities/:id/transfer/suggestions': _transferSuggestions,
  };
}
