part of '../demo_world.dart';

/// The three exams with real exam security (demo_exams.dart): their papers, and what their `seb/*` requests answer. The
/// page only says which exam browser it is in, and whether Take a Test locked the PC; no keys are checked.
class _ExamDesk {
  _ExamDesk(this.w);
  final DemoWorld w;

  /// The SEB hash the teacher sees: made up, and plainly so.
  static final _hash = '0123456789abcdef' * 4;

  /// Open for a student, ready for the teacher; no time limit.
  void seed() {
    for (final e in DemoExam.values) {
      final items = _paper(e);
      w._activities[e.id] = {
        'id': e.id,
        'course_id': DemoWorld.cid,
        'folder_id': null,
        'kind': 'exam',
        'title': switch (e) {
          DemoExam.fullscreen => w.t('全螢幕考試', 'Full-screen exam'),
          DemoExam.tat => w.t('Take a Test 考試（按 Ctrl+Alt+Delete 離開）', 'Take a Test exam (Ctrl+Alt+Delete to leave)'),
          DemoExam.seb => w.t('Safe Exam Browser 考試', 'Safe Exam Browser exam'),
        },
        'status': w.student ? 'open' : 'ready',
        'answer_mode': 'individual',
        'anonymous': false,
        'allow_revise': false,
        'revealed': false,
        'show_names': false,
        'duration_sec': null,
        'opened_at': w.student ? w._t0 : null,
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
        'created_at': w._t0,
        'tags': <String>[],
        'item_type': items.first['type'],
        'item_count': items.length,
        'total_points': 30,
        'items_per_student': items.length,
        'items': items,
        'exam': {
          'shuffle_items': false,
          'shuffle_options': false,
          'multi_scoring': 'all_or_nothing',
          'monitor': true,
          'monitor_fullscreen': e == DemoExam.fullscreen,
          'cover_on_blur': e == DemoExam.fullscreen,
          'watermark': e == DemoExam.fullscreen,
          'page_size': null,
          'draw_groups': <Object>[],
          'review': 'full',
          'timing': 'class',
          'latest_end_at': null,
          'score_on_submit': true,
        },
      };
    }
  }

  List<DemoJson> _paper(DemoExam e) => [
    for (final (i, q) in [
      (
        'single',
        w.t('行銷組合的「4P」不包含下列哪一項？', 'Which of these is not one of the 4Ps of the marketing mix?'),
        [('Product', false), ('Price', false), ('People', true), ('Place', false)],
      ),
      (
        'multi',
        w.t('以下哪些是常見的市場區隔方式？（可複選）', 'Which of these are common ways to segment a market? (choose all)'),
        [(w.t('地理', 'Geographic'), true), (w.t('人口統計', 'Demographic'), true), (w.t('辦公室樓層', 'Office floor'), false)],
      ),
      (
        'single',
        w.t('「目標市場」指的是什麼？', 'What is a target market?'),
        [(w.t('公司決定要服務的顧客群', 'The customers a company chooses to serve'), true), (w.t('公司所在的城市', 'The city the company is in'), false)],
      ),
    ].indexed)
      {...w._item('${e.id}-q${i + 1}', q.$1, q.$2, q.$3), 'points': 10},
  ];

  // ── exam security ─────────────────────────────────────────

  /// The students the exam page's limits are lifted for, by activity.
  final _noLimits = <String, Set<String>>{};

  bool noLimits(String aid, Object? userId) => _noLimits[aid]?.contains(userId) ?? false;

  late final Map<String, DemoHandler> routes = {
    'GET /activities/:id/seb/settings': _settings,
    'GET /activities/:id/seb/status': _status,
    'GET /activities/:id/seb/config': (r) =>
        DemoExam.byId(r.p[0]) == DemoExam.seb ? (200, DemoFile(demoSebFile(english: w.en))) : _readOnly,
    'POST /activities/:id/seb/launch': (r) => DemoExam.byId(r.p[0]) == DemoExam.seb
        ? (
            200,
            {'launch_url': '${demoSebLink(w.page, english: w.en)}', 'download_url': 'https://demo.invalid/${demoSebFile(english: w.en)}'},
          )
        : _readOnly,
    'POST /activities/:id/take-a-test/launch': (r) =>
        DemoExam.byId(r.p[0]) == DemoExam.tat ? (200, {'launch_url': demoTatLink(w.page, english: w.en)}) : _readOnly,
    'PUT /activities/:id/exam-students/:uid': _putStudent,
    'PATCH /activities/:id/exam-limits': _liftCover,
  };

  DemoAnswer _putStudent(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null || !w.studentsOf(a['course_id'] as String).any((s) => s['user_id'] == r.p[1])) return DemoWorld._missing;
    final on = r.body['no_limits'] == true;
    final students = _noLimits.putIfAbsent(r.p[0], () => {});
    on ? students.add(r.p[1]) : students.remove(r.p[1]);
    return (200, {'no_limits': on});
  }

  DemoAnswer _liftCover(DemoRequest r) {
    final a = w._activity(r.p[0]);
    if (a == null) return DemoWorld._missing;
    a['exam'] = {...w.liveDesk._normalizeExamSettings(a['exam']), 'cover_on_blur': false};
    return (200, {'cover_on_blur': false});
  }

  static final _readOnly = DemoWorld._refusal(403, 'client.errDemoReadOnly');

  DemoAnswer _settings(DemoRequest r) {
    final (status, base) = w._base['GET /activities/:id/seb/settings']!(r);
    final course = w._activity(r.p[0])?['course_id'] as String?;
    final body = {
      ...base! as DemoJson,
      'student_rules': [
        if (course != null)
          for (final s in w.studentsOf(course))
            if (noLimits(r.p[0], s['user_id'])) {'user_id': s['user_id'], 'display_name': s['display_name'], 'no_limits': true},
      ],
    };
    final e = DemoExam.byId(r.p[0]);
    if (e == null) return (status, body);
    final a = w._activities[e.id];
    if (a == null) return DemoWorld._missing;
    final exam = w.liveDesk._normalizeExamSettings(a['exam']);
    return (
      status,
      {
        ...body,
        if (e == DemoExam.seb) ...{'mode': 'required', 'config_key': _hash},
        if (e == DemoExam.tat) ...{
          'take_a_test': {'mode': 'required', 'enforce_lockdown': true},
          'take_a_test_url': demoTatLink(w.page, english: w.en),
        },
        'monitor': {
          'enabled': exam['monitor'],
          'fullscreen': exam['monitor_fullscreen'],
          'cover_on_blur': exam['monitor'] == true && exam['cover_on_blur'] == true,
          'watermark': exam['monitor'] == true && exam['watermark'] == true,
          'locked': a['status'] != 'draft' && a['status'] != 'ready',
          'can_uncover': a['status'] == 'open' && exam['monitor'] == true && exam['cover_on_blur'] == true,
        },
      },
    );
  }

  DemoAnswer _status(DemoRequest r) {
    final e = DemoExam.byId(r.p[0]);
    if (e == null || !e.locked) return w._base['GET /activities/:id/seb/status']!(r);
    final tat = e == DemoExam.tat && w.inTakeATest;
    return (
      200,
      {
        'mode': 'required',
        'required': true,
        'exempt': false,
        'satisfied': e == DemoExam.seb ? w.inSeb : tat && w.takeATestLocked,
        'methods': {'seb': e == DemoExam.seb, 'take_a_test': e == DemoExam.tat},
        'reason': tat && !w.takeATestLocked ? 'tat.insecure' : null,
      },
    );
  }
}
