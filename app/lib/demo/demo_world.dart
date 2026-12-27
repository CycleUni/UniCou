import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'demo_backend.dart';

part 'world/courses.dart';
part 'world/live.dart';
part 'world/work.dart';

typedef DemoAnswer = (int, Object?);
typedef DemoJson = Map<String, dynamic>;
typedef DemoHandler = DemoAnswer Function(DemoRequest r);

/// One request as a route handler sees it: [p] the path's ids in order, [q] the query, [body] the JSON sent.
class DemoRequest {
  const DemoRequest(this.p, this.q, this.body);
  final List<String> p;
  final Map<String, String> q;
  final Map<String, dynamic> body;
}

/// Everything the recording (demo_fixtures.dart) does not hold: the rest of the App's reads, and the changes the demo
/// keeps in memory. All of it is made up; times are relative to now, terms follow the calendar.
class DemoWorld {
  DemoWorld({required this.en, required this.student, required this.now, required this.recorded, required this.roster, Random? random})
    : random = random ?? Random() {
    _build();
  }

  final bool en;

  /// `?as=student`: the same course from a student's side.
  final bool student;
  final int Function() now;

  /// The recorded answer of `GET <path>` ([DemoBackend]), a fresh copy; null when there is none.
  final Object? Function(String path) recorded;
  final List<Map<String, dynamic>> roster;
  final Random random;

  /// Sends one frame on a course's live channel; [DemoBackend] sets it. Nobody listening is fine.
  void Function(String cid, String type, DemoJson data) push = (_, _, _) {};

  /// What a visitor can do beyond reading, by area (lib/demo/world/). Their routes win over the ones below.
  late final _courseDesk = _CourseDesk(this);
  late final liveDesk = LiveDesk._(this);
  late final _workDesk = _WorkDesk(this);

  /// The students of each course, as `GET /courses/:cid/members` lists them: the one place that says who is in a course.
  final members = <String, List<DemoJson>>{};
  List<DemoJson> studentsOf(String cid) => members[cid] ??= [];

  static const cid = DemoBackend.courseId;
  static const otherId = 'demo-course-consumer';
  static const workshopId = 'demo-course-workshop';
  static const clubId = 'demo-course-club';
  static const nextId = 'demo-course-next';
  static const archivedId = 'demo-course-archived';
  static const setId = 'demo-set-midterm';
  static const friendId = 'demo-friend-1';

  /// The share link of a set of the demo friend's.
  static const sharedToken = 'demo-share-000000000000000000000000000000-0';

  static const _min = 60000;
  static const _hour = 60 * _min;
  static const _day = 24 * _hour;

  late final int _t0 = now();
  int _next = 0;
  String _id(String kind) => 'demo-$kind-${++_next}';
  String t(String zh, String english) => en ? english : zh;

  // ── calendar ──────────────────────────────────────────────

  static const _taipei = 8 * _hour;

  /// Taiwan's term [n] (1 from 1 August, 2 from 1 February) of the academic year beginning in [year].
  static DemoJson _twTerm(int year, int n) {
    int at(int y, int m) => DateTime.utc(y, m).millisecondsSinceEpoch - _taipei;
    return {
      'code': '${year - 1911}-$n',
      'starts_at': n == 1 ? at(year, 8) : at(year + 1, 2),
      'ends_at': n == 1 ? at(year + 1, 2) : at(year + 1, 8),
    };
  }

  /// Taiwan's term [offset] terms from the one [now] falls in.
  static DemoJson twTermAt(int now, int offset) {
    final d = DateTime.fromMillisecondsSinceEpoch(now + _taipei, isUtc: true);
    final (year, n) = d.month >= 8 ? (d.year, 1) : (d.month >= 2 ? (d.year - 1, 2) : (d.year - 1, 1));
    final i = year * 2 + (n - 1) + offset;
    return _twTerm(i ~/ 2, i % 2 + 1);
  }

  List<DemoJson> _regions() => [
    {'id': 'tw', 'current': twTermAt(now(), 0), 'next': twTermAt(now(), 1)},
  ];

  /// Midnight in Taipei, [days] from today.
  int _midnight(int days) => (_t0 + _taipei) ~/ _day * _day - _taipei + days * _day;

  // ── people ────────────────────────────────────────────────

  late final DemoJson me = DemoJson.from(recorded('/me')! as Map);
  late final DemoJson _periods = DemoJson.from(me['periods'] as Map);

  DemoJson _person(int i) => roster[i % roster.length];
  Map<String, Object?> _who(DemoJson s) => {
    'user_id': s['user_id'],
    'display_name': s['display_name'],
    'student_no': s['student_no'],
    'seat_no': s['seat_no'],
  };

  // ── courses ───────────────────────────────────────────────

  final courses = <String, DemoJson>{};

  DemoJson _meeting(String id, int weekday, int from, int to, String? room) {
    final p = _periods['periods'] as List;
    return {
      'id': id,
      'weekday': weekday,
      'period_from': from,
      'period_to': to,
      'start_time': (p[from] as Map)['start_time'],
      'end_time': (p[to] as Map)['end_time'],
      'from_label': (p[from] as Map)['label'],
      'to_label': (p[to] as Map)['label'],
      'location': room,
    };
  }

  void _course(
    String id,
    String title, {
    required String mode,
    DemoJson? term,
    int? startsAt,
    int? endsAt,
    List<DemoJson> meetings = const [],
    bool managed = false,
    bool archived = false,
    int students = 12,
    String description = '',
  }) => courses[id] = {
    'id': id,
    'title': title,
    'semester': term?['code'],
    'region': 'tw',
    'date_mode': mode,
    'school_managed': managed,
    'starts_at': term?['starts_at'] ?? startsAt,
    'ends_at': term?['ends_at'] ?? endsAt,
    'created_at': _t0 - 40 * _day,
    'role': 'owner',
    'visible_to_students': true,
    'student_history_enabled': true,
    'archived_at': archived ? _t0 - 60 * _day : null,
    'is_sample': false,
    'owner_name': t('陳雅婷', 'Ya-Ting Chen'),
    'periods': _periods,
    'meetings': meetings,
    'description': description,
    'rev': 0,
    'join_code': archived ? null : 'DEMO${id.length % 10}${title.length % 10}',
    'join_code_enabled': !archived,
    'updated_at': _t0 - 2 * _day,
    'student_count': students,
    'is_primary': true,
    'badges': {'announcements': 0, 'assignments': null, 'discussions': 0, 'invites_expiring': 0},
  };

  /// A course in lists: without the detail's own fields.
  static const _detailOnly = {
    'description',
    'rev',
    'join_code',
    'join_code_enabled',
    'student_count',
    'is_primary',
    'badges',
    'updated_at',
  };
  DemoJson _summary(DemoJson c) => {
    for (final e in c.entries)
      if (!_detailOnly.contains(e.key)) e.key: e.value,
  };

  static const ticket = {
    'ticket': 'demo',
    'expires_in': 60,
    'protocols': ['unicou.v1', 'ticket.demo'],
  };

  DemoJson _detail(DemoJson c) => {
    ...c,
    'badges': _badgesOf('${c['id']}'),
    'live_ticket': ticket,
    if (student) ...{'my_student_no': _person(0)['student_no'], 'my_student_no_state': 'confirmed', 'join_code': null},
  };

  // ── the rest of the state ─────────────────────────────────

  final sets = <String, DemoJson>{};
  final _activities = <String, DemoJson>{};
  late List<DemoJson> _folders;
  late List<DemoJson> _announcements;
  late List<DemoJson> _topics;
  final _replies = <String, List<DemoJson>>{};
  final _messages = <String, Map<String, List<DemoJson>>>{};
  final _messagesOpen = <String, bool>{};
  late List<DemoJson> _notifications;
  late List<DemoJson> _friends;
  late List<DemoJson> _incoming;
  final _outgoing = <DemoJson>[];
  late List<DemoJson> _entries;

  /// Classes as they were before an edit or a deletion, newest first.
  late List<DemoJson> _versions;

  /// What the person's AI tool changed (`course_id` is the demo's own, to tell them apart).
  late List<DemoJson> _aiChanges;
  late List<DemoJson> _alerts;
  late List<DemoJson> _groups;
  late List<DemoJson> _blocks;
  late List<DemoJson> _passkeys;
  late List<DemoJson> _reports;
  late List<DemoJson> _exams;
  late List<DemoJson> _schedules;
  late List<DemoJson> _review;
  final _warning = <String, String?>{};
  DemoJson _feed = {'enabled': false, 'url': null, 'include_assignments': false, 'last_fetched_at': null};
  DemoJson _reminder = {'enabled': false, 'hour': 19};
  final _alertSettings = <String, DemoJson>{};
  final _schemes = <String, DemoJson>{};
  final _discussionsNew = <String, int>{};
  bool _push = true;
  bool _frozen = false;

  static List<DemoJson> _rows(Object? body, [String key = 'results']) => [
    for (final r in ((body as Map?)?[key] as List? ?? const [])) DemoJson.from(r as Map),
  ];

  DemoJson _item(String id, String type, String prompt, List<(String, bool)> options, {String? text, Object? numeric}) => {
    'id': '$id-item',
    'type': type,
    'prompt': prompt,
    'max_chars': 1000,
    'require_image': false,
    'allow_other': false,
    'media_file_id': null,
    'correct_text': ?text,
    'numeric': ?numeric,
    'options': [
      for (final (i, o) in options.indexed)
        {'id': '$id-o$i', 'label': o.$1, 'media_file_id': null, 'is_correct': o.$2, 'misconception': null},
    ],
  };

  void _build() {
    final t0 = _t0;
    final term = twTermAt(t0, 0);
    if (student) {
      final s = _person(0);
      me.addAll({
        'id': s['user_id'],
        'display_name': s['display_name'],
        'email': '${s['student_no']}@stu.demo.edu.tw',
        'role': 'student',
        'admin_scope': null,
        'default_student_no': s['student_no'],
      });
    }
    me['locale'] = en ? 'en' : 'zh-TW';
    me['username'] = student ? 'demo.student' : 'demo.teacher';

    final main = DemoJson.from(recorded('/courses/$cid')! as Map)
      ..addAll({
        'date_mode': 'term',
        'school_managed': false,
        'semester': term['code'],
        'starts_at': term['starts_at'],
        'ends_at': term['ends_at'],
      });
    courses[cid] = main;
    _course(
      otherId,
      t('消費者行為', 'Consumer behaviour'),
      mode: 'term',
      term: term,
      managed: true,
      students: 24,
      meetings: [
        _meeting('demo-m1', 1, 5, 6, t('管理大樓 305', 'Management Bldg 305')),
        _meeting('demo-m2', 4, 2, 3, t('管理大樓 305', 'Management Bldg 305')),
      ],
      description: t('大二選修。名單由學校同步。', 'Second-year elective. The student list comes from the school.'),
    );
    _course(
      workshopId,
      t('行銷企劃工作坊', 'Marketing planning workshop'),
      mode: 'range',
      startsAt: _midnight(-21),
      endsAt: _midnight(43),
      meetings: [_meeting('demo-m3', 5, 7, 9, t('創新基地', 'Innovation hub'))],
      description: t('八週的實作工作坊，日期自訂。', 'An eight-week hands-on workshop with its own dates.'),
    );
    _course(
      clubId,
      t('品牌讀書會', 'Brand reading club'),
      mode: 'open',
      startsAt: _midnight(-90),
      meetings: [_meeting('demo-m4', 3, 11, 12, t('圖書館討論室 2', 'Library room 2'))],
      students: 8,
      description: t('沒有結束日期的讀書會。', 'A reading club with no end date.'),
    );
    _course(
      nextId,
      t('國際行銷', 'International marketing'),
      mode: 'term',
      term: twTermAt(t0, 1),
      meetings: [_meeting('demo-m5', 2, 5, 6, t('商學大樓 B201', 'Business Bldg B201'))],
      students: 0,
      description: t('下學期的課，已先建立。', "Next term's course, set up early."),
    );
    _course(
      archivedId,
      t('行銷管理', 'Marketing management'),
      mode: 'term',
      term: twTermAt(t0, -2),
      archived: true,
      meetings: [_meeting('demo-m6', 2, 2, 3, t('商學大樓 B201', 'Business Bldg B201'))],
      students: 29,
      description: t('去年開的課，已封存。', 'Last year\'s course, archived.'),
    );
    for (final c in courses.values) {
      members[c['id'] as String] = _rows(recorded('/courses/$cid/members')).take((c['student_count'] as num).toInt()).toList();
    }
    if (student) {
      for (final c in courses.values) {
        c['role'] = 'student';
        c['is_primary'] = false;
      }
    }

    _folders = [
      for (final f in _rows(recorded('/courses/$cid/folders'))) {'course_id': cid, ...f},
    ];
    _announcements = [
      for (final a in _rows(recorded('/courses/$cid/announcements'))) {'course_id': cid, ...a},
    ];
    _topics = [
      for (final d in _rows(recorded('/courses/$cid/discussions'))) {'course_id': cid, ...d},
    ];
    for (final topic in _topics) {
      _replies[topic['id'] as String] = [
        for (final (i, text) in [
          t('我看到一支咖啡廣告，目標市場應該是剛出社會的上班族。', 'I saw a coffee ad that seems to target people in their first job.'),
          t('謝謝分享！可以再想想它的定位是什麼。', 'Thanks for sharing! Think about how it positions itself, too.'),
          t('我們組也找到類似的例子。', 'Our group found a similar example.'),
        ].take((topic['reply_count'] as num).toInt()).indexed)
          {
            'id': '${topic['id']}-r$i',
            'body': text,
            'created_at': t0 - (3 - i) * _hour,
            'author': i == 1
                ? {'id': 'demo-teacher', 'display_name': t('陳雅婷', 'Ya-Ting Chen'), 'staff': true}
                : {
                    'id': _person(i + 3)['user_id'],
                    'display_name': _person(i + 3)['display_name'],
                    'student_no': _person(i + 3)['student_no'],
                    'staff': false,
                  },
            'mine': i == 1 && !student,
          },
      ];
    }
    _messages[cid] = {
      for (final (i, m) in [
        (
          t('老師好，期中報告可以晚一天交嗎？', 'Hello, may I hand in the midterm report a day late?'),
          t('可以，請在週五前上傳。', 'Yes, please upload it by Friday.'),
        ),
        (t('請問第 2 章的投影片在哪裡？', 'Where can I find the slides for chapter 2?'), null),
      ].indexed)
        _person(i)['user_id'] as String: [
          _message(m.$1, _person(i), fromStudent: true, at: t0 - (6 - i) * _hour),
          if (m.$2 case final String reply) _message(reply, _person(i), fromStudent: false, at: t0 - 5 * _hour),
        ],
    };
    _notifications = [
      for (final (i, n) in [
        (
          'assignment',
          student ? t('新作業', 'New assignment') : t('有新的作業繳交', 'New submissions'),
          student
              ? t('第 2 週課後練習：消費者購買歷程', 'Week 2 exercise: the consumer purchase journey')
              : t('「期中報告：品牌 STP 分析」已有 18 人繳交', '18 students handed in “Midterm report: brand STP analysis”'),
          '/courses/$cid/assignments',
        ),
        (
          'discussion',
          t('討論有新回覆', 'New reply in a discussion'),
          t('「分享你看到的好廣告」有新的回覆', 'New reply in “Share a good ad you saw”'),
          '/courses/$cid/discussions',
        ),
        (
          'exam',
          t('小考已批改完成', 'The quiz is graded'),
          student
              ? t('可以查看「第一次小考：行銷基本概念」的結果了', 'Your result of “Quiz 1: marketing basics” is ready')
              : t('「第一次小考：行銷基本概念」28 份都已批改', 'All 28 papers of “Quiz 1: marketing basics” are graded'),
          student ? '/courses/$cid/exams' : '/courses/$cid/activities/${DemoBackend.examId}/exam-stats',
        ),
      ].indexed)
        {
          'id': 'demo-n$i',
          'kind': n.$1,
          'course_id': cid,
          'course_name': main['title'],
          'ref_id': null,
          'title': n.$2,
          'body': n.$3,
          'created_at': t0 - (i * 7 + 1) * _hour,
          'read_at': i == 0 ? null : t0 - i * _hour,
          'link': n.$4,
        },
    ];
    _friends = [
      {'user_id': friendId, 'display_name': t('示範好友一', 'Demo friend one'), 'username': 'demo.friend1', 'timetable_visible': true},
      {'user_id': 'demo-friend-2', 'display_name': t('示範好友二', 'Demo friend two'), 'username': 'demo.friend2', 'timetable_visible': false},
    ];
    _incoming = [
      {'user_id': 'demo-friend-3', 'display_name': t('示範好友三', 'Demo friend three'), 'username': 'demo.friend3', 'timetable_visible': true},
    ];
    _entries = [
      {
        ..._meeting('demo-e1', 3, 6, 7, student ? null : t('研究室 412', 'Office 412')),
        'title': student ? t('家教', 'Tutoring') : t('學生晤談時間', 'Office hours'),
        'teacher': null,
      },
    ];
    _alerts = [
      for (final (i, a) in [
        ('consecutive_absence', 2, 2, 'open'),
        ('answer_rate', 38, 50, 'open'),
        ('overdue_homework', 1, 1, 'cared'),
      ].indexed)
        {
          'id': 'demo-alert-$i',
          ..._who(_person(27 + i)),
          'rule': a.$1,
          'value': a.$2,
          'threshold': a.$3,
          'status': a.$4,
          'note': null,
          'triggered_at': t0 - (i + 1) * _day,
          'cleared_at': null,
          'handled_at': a.$4 == 'open' ? null : t0 - _hour,
          'handled_by_name': a.$4 == 'open' ? null : me['display_name'],
          'care_sent_at': a.$4 == 'open' ? null : t0 - _hour,
          'rev': 0,
        },
    ];
    _groups = [
      for (var g = 0; g < 6; g++)
        {
          'id': 'demo-group-$g',
          'name': t('第 ${g + 1} 組', 'Group ${g + 1}'),
          'sort': g,
          'members': [for (var i = g; i < roster.length - 1; i += 6) _who(roster[i])],
        },
    ];
    _blocks = [
      {'user_id': 'demo-blocked', 'display_name': t('示範帳號（已封鎖）', 'Demo account (blocked)'), 'username': 'demo.blocked'},
    ];
    _passkeys = [
      {'id': 'demo-passkey', 'name': t('示範筆電', 'Demo laptop'), 'created_at': t0 - 30 * _day, 'last_used_at': t0 - _day},
    ];
    _reports = [
      {
        'id': 'demo-report',
        'course_id': cid,
        'kind': 'reply',
        'reason': 'spam',
        'note': t('和課程無關的廣告', 'An ad that has nothing to do with the course'),
        'created_at': t0 - 3 * _hour,
        'target': {
          'topic_id': _topics.first['id'],
          'body': t('（示範）便宜出售二手課本', '(Demo) Second-hand textbooks for sale'),
          'removed': false,
          'author': {'display_name': _person(20)['display_name']},
        },
      },
    ];
    _exams = [
      {
        'id': 'demo-study-exam',
        'kind': 'exam',
        'title': t('期末考', 'Final exam'),
        'at': _midnight(20) + 9 * _hour,
        'days_left': 20,
        'course_title': null,
      },
    ];
    _schedules = [
      {
        'id': 'demo-schedule',
        'mode': 'quick',
        'start_date': _date(_midnight(-28)),
        'end_date': _date(_midnight(56)),
        'weekdays': [2],
        'time_of_day': '10:20',
        'timezone': 'Asia/Taipei',
        'on_time_min': 3,
        'late_min': 5,
        'record_late': true,
        'radius_m': null,
        'sessions': {'scheduled': 8, 'started': 4, 'cancelled': 0},
        'next_open_at': _midnight(3) + 10 * _hour + 20 * _min,
        'created_at': t0 - 28 * _day,
        'show_on_home': true,
        'auto_open': false,
      },
    ];
    _buildActivities();
    _buildSets();
    _buildAiChanges();
  }

  static const _aiQuestionId = '01a28be0-9b63-72cd-b9d4-6e2a7075b7b7';

  /// An AI tool moved one class and deleted another; the teacher's also reworded an announcement and wrote a question. Each can be
  /// taken back, for real.
  void _buildAiChanges() {
    final deletedAt = _t0 - 2 * _hour;
    _versions = [
      _version(
        'demo-version-1',
        {..._meeting('demo-e0', 5, 2, 3, null), 'title': t('系學會會議', 'Student union meeting'), 'teacher': null},
        'delete',
        deletedAt,
      ),
    ];
    DemoJson change(String id, String target, Object? of, String action, Object? title, int at, List<DemoJson> fields, {String? course}) =>
        {
          'id': id,
          'course_id': course,
          'target': target,
          'target_id': of,
          'action': action,
          'title': title,
          'by': {'id': me['id'], 'display_name': me['display_name']},
          'fields': fields,
          'can_undo': true,
          'undone_at': null,
          'created_at': at,
          'dismissed': false,
        };
    final e = _entries.first, a = _announcements.first, q = _activities[_aiQuestionId]!;
    _aiChanges = [
      change('demo-ai-1', 'timetable', e['id'], 'edit', e['title'], _t0 - _hour, [
        {'field': 'period_from', 'before': 5, 'after': e['period_from']},
        {'field': 'period_to', 'before': 6, 'after': e['period_to']},
      ]),
      change('demo-ai-2', 'timetable', 'demo-e0', 'delete', _versions.first['title'], deletedAt, [
        for (final f in const ['title', 'weekday', 'period_from', 'period_to']) {'field': f, 'before': _versions.first[f]},
      ]),
      if (!student) ...[
        change('demo-ai-3', 'announcement', a['id'], 'edit', a['title'], _t0 - 3 * _hour, [
          {'field': 'title', 'before': t('課程公告', 'Course notice'), 'after': a['title']},
        ], course: cid),
        change('demo-ai-4', 'activity', q['id'], 'create', q['title'], _t0 - 4 * _hour, [
          {'field': 'title', 'after': q['title']},
          {'field': 'kind', 'after': q['kind']},
          {'field': 'status', 'after': q['status']},
        ], course: cid),
      ],
    ];
  }

  DemoAnswer _undoAiChange(String id) {
    final c = _aiChanges.where((x) => x['id'] == id).firstOrNull;
    if (c == null) return _missing;
    if (c['undone_at'] != null) return _refusal(409, 'aiChanges.errAlreadyUndone');
    final before = {for (final f in c['fields'] as List) (f as Map)['field'] as String: f['before']};
    final (status, _) = switch (id) {
      'demo-ai-1' => _undoEntry(c['target_id'] as String, before),
      'demo-ai-2' => _restoreVersion('demo-version-1'),
      'demo-ai-3' => answer('PATCH', '/announcements/${c['target_id']}', const {}, before)!,
      _ => answer('DELETE', '/activities/${c['target_id']}', const {}, const {})!,
    };
    // The class was changed or put back by hand since.
    if (status >= 400) return _refusal(409, 'aiChanges.errChangedSince');
    c
      ..['undone_at'] = now()
      ..['can_undo'] = false;
    return _gone;
  }

  DemoAnswer _undoEntry(String id, DemoJson before) {
    final e = _entries.where((x) => x['id'] == id).firstOrNull;
    return e == null ? _missing : answer('PUT', '/me/timetable/entries/$id', const {}, {...e, ...before})!;
  }

  static DemoAnswer _refusal(int status, String code, [Map<String, String>? fields]) => (
    status,
    {
      'error': {'code': code, 'fields': ?fields},
    },
  );

  DemoJson _entry(String id, DemoJson body) => {
    ..._meeting(id, body['weekday'] as int, body['period_from'] as int, body['period_to'] as int, _filled(body['location'])),
    'title': body['title'],
    'teacher': _filled(body['teacher']),
  };

  static String? _filled(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

  /// Two classes of one's own cannot meet at the same time.
  DemoAnswer? _entryRefused(DemoJson e, String? self) =>
      _entries.any(
        (o) =>
            o['id'] != self &&
            o['weekday'] == e['weekday'] &&
            (o['period_from'] as int) <= (e['period_to'] as int) &&
            (o['period_to'] as int) >= (e['period_from'] as int),
      )
      ? _refusal(400, 'common.errValidation', {'period_from': 'courses.validation.meetingsOverlap'})
      : null;

  DemoJson _version(String id, DemoJson e, String action, int at) => {
    ...e,
    'id': id,
    'entry_id': e['id'],
    'action': action,
    'removed_at': at,
    'restorable_until': at + 30 * _day,
  };

  void _remember(DemoJson e, String action) => _versions.insert(0, _version(_id('version'), e, action, now()));

  DemoAnswer _restoreVersion(String id) {
    final v = _versions.where((x) => x['id'] == id).firstOrNull;
    if (v == null) return _missing;
    final entryId = v['entry_id'] as String;
    if (_entryRefused(v, entryId) case final no?) return no;
    _versions.remove(v);
    final at = _entries.indexWhere((e) => e['id'] == entryId);
    final back = _entry(entryId, v);
    if (at < 0) {
      _entries.add(back);
    } else {
      _remember(_entries[at], 'edit');
      _entries[at] = back;
    }
    return (200, back);
  }

  static String _date(int ms) => DateTime.fromMillisecondsSinceEpoch(ms + _taipei, isUtc: true).toIso8601String().substring(0, 10);

  DemoJson _message(String body, DemoJson s, {required bool fromStudent, int? at}) => {
    'id': _id('message'),
    'body': body,
    'created_at': at ?? now(),
    'from_student': fromStudent,
    'sender': {'display_name': fromStudent ? s['display_name'] : t('陳雅婷', 'Ya-Ting Chen')},
    'mine': fromStudent == student,
  };

  // ── the question bank ─────────────────────────────────────

  static const quizId = '01a28be0-0d01-7482-8f78-40a1af27c1b7';
  static const peerId = '01a28bf4-4c8b-76a9-a179-6738a0a72988';
  static const _criteria = ['demo-c1', 'demo-c2', 'demo-c3'];

  void _buildActivities() {
    final items = <String, DemoJson>{
      '01a28be0-9bac-7043-8f61-940575e7621e': _item(
        'demo-q1',
        'single',
        t('下列哪一項是「市場區隔」常用的人口統計變數？', 'Which of these is a demographic variable often used in market segmentation?'),
        [(t('年齡', 'Age'), true), (t('生活型態', 'Lifestyle'), false), (t('使用頻率', 'Usage rate'), false), (t('品牌忠誠度', 'Brand loyalty'), false)],
      ),
      '01a28be0-9b99-70ca-99b8-7609089e2849': _item(
        'demo-q2',
        'numeric',
        t('一件商品成本 {{c}} 元，若要有 40% 的毛利率，售價應訂多少元？', 'A product costs {{c}} dollars. What price gives a gross margin of 40%?'),
        const [],
        numeric: {
          'variables': [
            {'name': 'c', 'min': 60, 'max': 300, 'step': 30, 'decimals': 0},
          ],
          'formula': 'c / 0.6',
          'tolerance': {'mode': 'rel', 'value': 0.01},
        },
      ),
      '01a28be0-9b87-75f9-a53d-4e991870851b': _item(
        'demo-q3',
        'text',
        t('這週的課程內容，哪一部分你覺得最不清楚？', 'Which part of this week\'s class is the least clear to you?'),
        const [],
      ),
      '01a28be0-9b75-732d-9801-a7347ec47f65': _item(
        'demo-q4',
        'text',
        t('用一句話說明：你心目中「定位（Positioning）」最成功的一個品牌是哪個？為什麼？', 'In one sentence: which brand has the best positioning, and why?'),
        const [],
      ),
      '01a28be0-9b63-72cd-b9d4-6e2a7075b7b7': _item('demo-q5', 'single', t('你最常在哪個平台看到品牌廣告？', 'Where do you see brand ads most often?'), [
        ('Instagram', false),
        ('YouTube', false),
        (t('路邊看板', 'Billboards'), false),
        (t('電視', 'TV'), false),
      ]),
      '01a28be0-9b50-73d0-883c-5f9a2486dada': _item(
        'demo-q6',
        'multi',
        t('以下哪些屬於「推廣（Promotion）」的手法？（可複選）', 'Which of these are ways of promotion? (choose all)'),
        [
          (t('廣告', 'Advertising'), true),
          (t('公關活動', 'Public relations'), true),
          (t('促銷', 'Sales promotion'), true),
          (t('擴充產品線', 'Extending the product line'), false),
        ],
      ),
      quizId: _item('demo-q7', 'single', t('「4P」行銷組合中，「通路」指的是哪一個 P？', 'In the 4Ps, which P stands for the channel?'), [
        ('Product', false),
        ('Place', true),
        ('Price', false),
        ('Promotion', false),
      ]),
    };
    for (final row in _rows(recorded('/courses/$cid/activities'))) {
      final id = row['id'] as String;
      final item = items[id];
      if (row['status'] == 'closed' && row['response_count'] == 0) row['response_count'] = 24;
      // People, as the server counts them; response_count has a row per question or criterion.
      row['submission_count'] = switch (id) {
        peerId => 25,
        DemoBackend.examId => 28,
        _ => row['response_count'],
      };
      _activities[id] = {
        ...row,
        'course_id': cid,
        'allow_revise': false,
        'revealed': row['status'] == 'closed',
        'show_names': false,
        'close_reason': row['status'] == 'closed' ? 'manual' : null,
        'public_enabled': false,
        'public_code': null,
        'duration_sec': 60,
        'ends_at': row['closed_at'],
        'items': [?item],
        if (id == peerId) 'peer': _peerSettings(),
        if (id == DemoBackend.examId || id == DemoBackend.questionId) ...recorded('/activities/$id')! as Map<String, dynamic>,
      };
    }
  }

  DemoJson _peerSettings() => {
    'mode': 'inter',
    'criteria': [
      for (final (i, name) in [t('內容完整', 'Content'), t('表達清楚', 'Delivery'), t('回答問題', 'Q&A')].indexed)
        {'id': _criteria[i], 'name': name, 'max_score': 5, 'descriptions': null, 'rating_enabled': true, 'comment_enabled': i == 0},
    ],
    if (student) 'my_group': {'group_id': 'demo-group-0', 'group_name': t('第 1 組', 'Group 1')},
  };

  DemoJson? _activity(String id) => _activities[id];

  /// Made-up answers of a finished question: the same ones on every read.
  List<DemoJson> _answers(DemoJson a) {
    final item = _rows(a, 'items').firstOrNull;
    final n = (a['response_count'] as num?)?.toInt() ?? 0;
    if (item == null || a['status'] != 'closed') return const [];
    final options = _rows(item, 'options');
    final texts = [
      t('Uniqlo，因為它讓人想到平價又耐穿。', 'Uniqlo: it stands for affordable clothes that last.'),
      t('IKEA，把設計感和便宜放在一起。', 'IKEA: design and low prices together.'),
      t('星巴克，賣的是空間而不只是咖啡。', 'Starbucks sells a place, not only coffee.'),
      t('全聯，一句「實在真便宜」就說清楚了。', 'PX Mart: one slogan says it all.'),
    ];
    return [
      for (var i = 0; i < n && i < roster.length; i++)
        () {
          final right = i % 4 != 3;
          final picked = item['type'] == 'multi'
              ? [
                  for (final (k, o) in options.indexed)
                    if (o['is_correct'] == true && (right || k != 1)) o['id'],
                ]
              : options.isEmpty
              ? const <Object?>[]
              : [
                  (right
                      ? options.firstWhere((o) => o['is_correct'] == true, orElse: () => options[i % options.length])
                      : options[i ~/ 4 % options.length])['id'],
                ];
          final correct = options.any((o) => o['is_correct'] == true)
              ? options.every((o) => (o['is_correct'] == true) == picked.contains(o['id']))
              : null;
          return <String, dynamic>{
            'response_id': '${a['id']}-$i',
            'item_id': item['id'],
            'answer': options.isEmpty ? {'text': texts[i % texts.length]} : {'options': picked},
            'is_correct': correct,
            'submitted_at': (a['opened_at'] as num).toInt() + i * 2000,
            'rev': 1,
            'user_id': roster[i]['user_id'],
            'display_name': roster[i]['display_name'],
          };
        }(),
    ];
  }

  DemoJson _stats(DemoJson a) {
    final rows = _answers(a);
    return {
      'activity_id': a['id'],
      'run_no': 1,
      'answered_count': rows.length,
      'roster_count': roster.length,
      'items': [
        for (final item in _rows(a, 'items'))
          {
            'item_id': item['id'],
            'type': item['type'],
            'answered_count': rows.length,
            'option_counts': {
              for (final o in _rows(item, 'options'))
                o['id']: rows.where((r) => ((r['answer'] as Map)['options'] as List? ?? const []).contains(o['id'])).length,
            },
            'correct_count': _rows(item, 'options').any((o) => o['is_correct'] == true)
                ? rows.where((r) => r['is_correct'] == true).length
                : null,
            'answered_user_ids': [for (final r in rows) r['user_id']],
          },
      ],
    };
  }

  /// The mock exam's review, made from its recorded statistics.
  DemoJson _examReview(DemoJson a) {
    final stats = recorded('/activities/${DemoBackend.examId}/exam-stats')! as DemoJson;
    final items = _rows(stats, 'items');
    final analysis = {for (final i in _rows(_itemAnalysis(DemoBackend.examId), 'items')) i['item_id']: i};
    final keyed = items.where((i) => i['correct_count'] != null).length;
    final papers = {
      for (final s in _rows(stats, 'students'))
        if (s['submission_id'] != null) s['user_id']: ((s['auto_score'] as num) / 75 * keyed).round().clamp(0, keyed),
    };
    return {
      'activity': a,
      'run_no': 1,
      'current_run_no': 1,
      'item_count': items.length,
      'keyed_item_count': keyed,
      'respondent_count': papers.length,
      'roster_count': roster.length,
      'group_count': null,
      'stats': {
        'activity_id': a['id'],
        'run_no': 1,
        'answered_count': papers.length,
        'roster_count': roster.length,
        'items': [
          for (final i in items)
            {
              'item_id': i['item_id'],
              'type': i['type'],
              'answered_count': i['answered_count'],
              'option_counts': {for (final o in _rows(analysis[i['item_id']], 'options')) o['option_id']: o['count']},
              'correct_count': i['correct_count'],
              'answered_user_ids': papers.keys.toList(),
            },
        ],
      },
      'score_distribution': [
        for (var c = 0; c <= keyed; c++) {'correct': c, 'count': papers.values.where((v) => v == c).length},
      ],
      'students': [
        for (final s in roster)
          {
            ..._who(s),
            'group_id': null,
            'answered': papers.containsKey(s['user_id']),
            'answered_items': papers.containsKey(s['user_id']) ? items.length : 0,
            'correct_items': papers[s['user_id']] ?? 0,
          },
      ],
    };
  }

  DemoJson _reviewOf(DemoJson a) {
    if (a['id'] == DemoBackend.examId) return _examReview(a);
    final rows = {
      if (a['id'] == peerId)
        for (final s in roster.take(25)) s['user_id']: const <String, dynamic>{}
      else
        for (final r in _answers(a)) r['user_id']: r,
    };
    final keyed = _rows(a, 'items').any((i) => _rows(i, 'options').any((o) => o['is_correct'] == true));
    final right = rows.values.where((r) => r['is_correct'] == true).length;
    return {
      'activity': a,
      'run_no': 1,
      'current_run_no': 1,
      'item_count': (a['items'] as List).length,
      'keyed_item_count': keyed ? 1 : 0,
      'respondent_count': rows.length,
      'roster_count': roster.length,
      'group_count': null,
      'stats': _stats(a),
      'score_distribution': [
        if (keyed) ...[
          {'correct': 0, 'count': rows.length - right},
          {'correct': 1, 'count': right},
        ],
      ],
      'students': [
        for (final s in roster)
          {
            ..._who(s),
            'group_id': null,
            'answered': rows.containsKey(s['user_id']),
            'answered_items': rows.containsKey(s['user_id']) ? 1 : 0,
            'correct_items': keyed ? (rows[s['user_id']]?['is_correct'] == true ? 1 : 0) : null,
          },
      ],
    };
  }

  /// The mock exam as a review page and item analysis see it.
  DemoJson _itemAnalysis(String aid) {
    final a = _activity(aid)!;
    final exam = aid == DemoBackend.examId ? _rows(recorded('/activities/$aid/exam-stats'), 'items') : const <DemoJson>[];
    final rows = _answers(a);
    return {
      'respondent_count': exam.isEmpty ? rows.length : 28,
      'thresholds': {'min_respondents': 10, 'min_respondents_discrimination': 20, 'min_items_discrimination': 4},
      'misconception_status': 'none',
      'misconceptions': <Object>[],
      'items': [
        for (final (i, item) in _rows(a, 'items').indexed)
          () {
            final options = _rows(item, 'options');
            final scored = options.any((o) => o['is_correct'] == true);
            final n = exam.isEmpty ? rows.length : 28;
            final rate = exam.isEmpty
                ? (n == 0 ? null : rows.where((r) => r['is_correct'] == true).length / n)
                : (exam[i]['correct_rate'] as num?)?.toDouble();
            final keys = options.where((o) => o['is_correct'] == true).length;
            return {
              'item_id': item['id'],
              'type': item['type'],
              'prompt': item['prompt'],
              'status': n < 10 ? 'insufficient_data' : (scored ? 'ok' : 'not_scored'),
              'respondent_count': n,
              'blank_count': 0,
              'other_count': 0,
              'correct_count': rate == null ? null : (rate * n).round(),
              'correct_rate': rate,
              'discrimination': exam.isEmpty || rate == null ? null : 0.3 + i * 0.05,
              'group_size': exam.isEmpty ? null : 8,
              'flags': <Object>[],
              'options': [
                for (final (k, o) in options.indexed)
                  () {
                    final wrong = options.length - keys;
                    final share = rate == null ? 0.25 : (o['is_correct'] == true ? rate : (1 - rate) / (wrong == 0 ? 1 : wrong));
                    return {
                      'option_id': o['id'],
                      'label': o['label'],
                      'is_correct': o['is_correct'],
                      'count': (share * n).round(),
                      'share': share,
                      'upper_share': o['is_correct'] == true ? 0.95 : 0.02 * k,
                      'lower_share': o['is_correct'] == true ? 0.5 : 0.15,
                      'misconception': null,
                      'flags': <Object>[],
                    };
                  }(),
              ],
            };
          }(),
      ],
    };
  }

  DemoJson _peerResults() => {
    'activity_id': peerId,
    'run_no': 1,
    ..._peerSettings(),
    'source': 'd1',
    'phase': 'closed',
    'anonymous': false,
    'current_targets': <Object>[],
    'reviewer_count': 25,
    'targets': [
      for (final (g, group) in _groups.indexed)
        {
          'target_type': 'group',
          'group_id': group['id'],
          'group_name': group['name'],
          'rank': g + 1,
          'reviewer_count': 25 - g,
          'total_avg': 13.8 - g * 0.5,
          'criteria': [
            for (final c in _criteria)
              {
                'criterion_id': c,
                'avg': 4.6 - g * 0.15,
                'count': 25 - g,
                'distribution': [0, 0, 1 + g, 8, 16 - 2 * g],
              },
          ],
          'comments': [
            {
              'criterion_id': _criteria.first,
              'comment': t('市場區隔講得很清楚。', 'The segmentation was explained clearly.'),
              'submitted_at': _t0 - 2 * _hour,
              'reviewer_name': student ? null : _person(g + 6)['display_name'],
            },
          ],
        },
    ],
  };

  DemoJson _windowsView(String aid) => {
    'activity_id': aid,
    'run_no': 1,
    'status': _activity(aid)?['status'],
    'general_ended_at': _activity(aid)?['closed_at'],
    'makeup_open': false,
    'first_revealed_at': null,
    'pending_count': 0,
    'results': [
      if (aid == DemoBackend.examId)
        {
          ..._who(_person(5)),
          'run_no': 1,
          'extra_sec': 600,
          'multiplier_pct': null,
          'makeup_starts_at': null,
          'makeup_ends_at': null,
          'reason': 'accommodation',
          'note': null,
          'rev': 1,
          'state': 'closed',
          'my_ends_at': null,
          'pending': false,
          'active': true,
          'submission_status': 'graded',
        },
    ],
  };

  DemoJson _monitor(String aid) {
    final scores = _rows(recorded('/activities/${DemoBackend.examId}/exam-stats'), 'students');
    return {
      'status': _activity(aid)?['status'],
      'enabled': true,
      'suspicious_after_ms': 5000,
      'summary': {
        'roster': roster.length,
        'not_entered': 3,
        'entered': 28,
        'submitted': 28,
        'suspicious': 1,
        'windows': {'active': 0, 'pending': 0},
      },
      'students': [
        for (final (i, s) in scores.indexed)
          {
            ..._who(s),
            'state': s['submission_id'] == null ? 'not_entered' : 'submitted',
            'devices': [
              if (s['submission_id'] != null)
                {'client': 'web', 'os': i.isEven ? 'iOS' : 'Android', 'browser': i.isEven ? 'Safari' : 'Chrome'},
            ],
            'leave_count': i == 4 ? 1 : 0,
            'suspicious_count': i == 4 ? 1 : 0,
            'away_ms': i == 4 ? 12000 : 0,
            'device_count': s['submission_id'] == null ? 0 : 1,
            'last_event_at': s['submitted_at'],
            'data': i == 7 && s['submission_id'] != null ? 'gaps' : 'ok',
            'gap_ms': i == 7 ? 260000 : 0,
            'last_seen_at': s['submitted_at'],
            'blur_ms': i == 2 ? 9000 : 0,
            'no_fullscreen_ms': 0,
            'fullscreen_unsupported': false,
            'picker_ms': i == 3 ? 21000 : 0,
            'after_submit': {'leave_count': 0, 'away_ms': 0, 'signal_count': 0, 'no_fullscreen_ms': 0},
          },
      ],
      'events': [
        {
          'id': 'demo-paste',
          'kind': 'clipboard',
          'action': 'paste',
          ..._who(scores[2]),
          'received_at': _t0 - 3 * _hour + 60000,
          'count': 1,
          'internal': true,
          'suspicious': false,
        },
        {
          'id': 'demo-blur',
          'kind': 'blur',
          ..._who(scores[2]),
          'received_at': _t0 - 3 * _hour + 30000,
          'count': 1,
          'duration_ms': 9000,
          'suspicious': false,
        },
        {
          'id': 'demo-event',
          'kind': 'leave',
          ..._who(scores[4]),
          'received_at': _t0 - 3 * _hour,
          'left_at': _t0 - 3 * _hour - 12000,
          'returned_at': _t0 - 3 * _hour,
          'duration_ms': 12000,
          'suspicious': true,
        },
      ],
    };
  }

  // ── question sets and the review ──────────────────────────

  void _buildSets() {
    DemoJson q(String id, String prompt, List<(String, bool)> options, {String? text, String? chapter}) => {
      'id': id,
      'type': options.isEmpty ? 'text' : (options.where((o) => o.$2).length > 1 ? 'multi' : 'single'),
      'prompt': prompt,
      'options': [
        for (final (i, o) in options.indexed)
          {'id': '$id-$i', 'label': o.$1, 'is_correct': o.$2, 'misconception': null, 'media_file_id': null},
      ],
      'media_file_id': null,
      'allow_other': false,
      'correct_text': text,
      'tags': [t('期中', 'midterm')],
      'chapter': chapter,
    };
    final chapter = t('第 1 章 行銷概論', 'Chapter 1: Introduction to marketing');
    final items = [
      q('demo-s1', t('行銷組合「4P」不包含哪一項？', 'Which of these is not one of the 4Ps?'), [
        (t('產品', 'Product'), false),
        (t('價格', 'Price'), false),
        (t('人口', 'Population'), true),
        (t('通路', 'Place'), false),
      ], chapter: chapter),
      q('demo-s2', t('哪些是行為變數？（可複選）', 'Which of these are behavioural variables? (choose all)'), [
        (t('使用頻率', 'Usage rate'), true),
        (t('品牌忠誠度', 'Brand loyalty'), true),
        (t('年齡', 'Age'), false),
      ], chapter: chapter),
      q('demo-s3', t('STP 的「S」是哪個英文字？', 'What does the S in STP stand for?'), const [], text: 'Segmentation', chapter: chapter),
      q('demo-s4', t('「第三空間」最常用來說明哪個品牌的定位？', 'Which brand is known for calling itself the “third place”?'), [
        (t('星巴克', 'Starbucks'), true),
        ('IKEA', false),
        ('Uniqlo', false),
      ]),
    ];
    sets[setId] = {
      'id': setId,
      'title': t('行銷管理期中複習', 'Marketing midterm review'),
      'rev': 3,
      'updated_at': _t0 - _day,
      'items': items,
      'progress': {
        'demo-s1': {'last_correct': true, 'wrong_count': 0, 'at': _t0 - _day},
        'demo-s2': {'last_correct': false, 'wrong_count': 2, 'at': _t0 - _day},
      },
    };
    sets['demo-set-terms'] = {
      'id': 'demo-set-terms',
      'title': t('行銷名詞', 'Marketing terms'),
      'rev': 1,
      'updated_at': _t0 - 9 * _day,
      'items': [
        q('demo-s5', t('把市場分成幾群相似的消費者，叫做什麼？', 'What is dividing a market into groups of similar customers called?'), [
          (t('市場區隔', 'Segmentation'), true),
          (t('市場滲透', 'Penetration'), false),
          (t('市場定位', 'Positioning'), false),
        ]),
      ],
      'progress': <String, dynamic>{},
    };
    _review = [
      for (final (i, a) in [_activities[quizId]!, _activities['01a28be0-9b50-73d0-883c-5f9a2486dada']!].indexed)
        () {
          final item = _rows(a, 'items').first;
          return <String, dynamic>{
            'item_id': item['id'],
            'activity_title': a['title'],
            'course_title': courses[cid]!['title'],
            'type': item['type'],
            'prompt': item['prompt'],
            'media_file_id': null,
            'reason': 'wrong',
            'due_at': _t0 - (i + 1) * _hour,
            'my_option_ids': [(_rows(item, 'options').firstWhere((o) => o['is_correct'] != true))['id']],
            'options': item['options'],
          };
        }(),
    ];
  }

  DemoJson _setMeta(DemoJson s) => {
    'id': s['id'],
    'title': s['title'],
    'item_count': (s['items'] as List).length,
    'rev': s['rev'],
    'updated_at': s['updated_at'],
    'clear_at': null,
  };

  /// The questions behind [sharedToken].
  List<DemoJson> _friendsQuestions() => [
    for (final (i, r) in _importRows().indexed)
      {
        ...r,
        'id': 'demo-f${i + 1}',
        'correct_text': null,
        'chapter': null,
        'options': [
          for (final (j, o) in _rows(r, 'options').indexed) {...o, 'id': 'demo-f${i + 1}-${j + 1}'},
        ],
      },
  ];

  /// What a chosen import file reads as: always the same three rows, whatever the file (nothing is uploaded or parsed).
  List<DemoJson> _importRows() => [
    for (final (i, r) in [
      (t('哪一個 P 和廣告最有關？', 'Which P has most to do with advertising?'), [('Product', false), ('Promotion', true), ('Place', false)]),
      (
        t('下列哪些是心理變數？（可複選）', 'Which of these are psychographic variables? (choose all)'),
        [(t('生活型態', 'Lifestyle'), true), (t('價值觀', 'Values'), true), (t('居住地區', 'Region'), false)],
      ),
      (t('用自己的話說明「定位」。', 'Explain positioning in your own words.'), <(String, bool)>[]),
    ].indexed)
      {
        'row': i + 2,
        'type': r.$2.isEmpty ? 'text' : (i == 1 ? 'multi' : 'single'),
        'prompt': r.$1,
        'options': [
          for (final o in r.$2) {'label': o.$1, 'is_correct': o.$2, 'misconception': null, 'has_image': false},
        ],
        'allow_other': false,
        'folder': null,
        'tags': <Object>[],
        'errors': <Object>[],
        'warnings': <Object>[],
        'checks': <Object>[],
      },
  ];

  DemoJson _importPreview() {
    final rows = _importRows();
    return {'format': 'table', 'total': rows.length, 'valid_count': rows.length, 'error_count': 0, 'new_folders': <Object>[], 'rows': rows};
  }

  static const _templateCsv = {
    false: '題型,題目,選項A,選項B,選項C,選項D,答案\r\n單選,「4P」中的「通路」是哪一個？,Product,Price,Place,Promotion,C\r\n',
    true: 'Type,Question,Option A,Option B,Option C,Option D,Answer\r\nsingle,Which of the 4Ps is the channel?,Product,Price,Place,Promotion,C\r\n',
  };

  /// The full roster template, or the one with student numbers only.
  static const _rosterCsv = {
    false: ('學號,姓名,電子郵件,組別\r\nB11200001,王小明,ming@example.edu,第 1 組\r\n', '學號\r\nB11200001\r\n'),
    true: ('student_no,name,email,group\r\nB11200001,Alex Chen,alex@example.edu,Group 1\r\n', 'student_no\r\nB11200001\r\n'),
  };

  /// A small CSV, with the byte-order mark spreadsheets look for.
  static List<int> csv(String text) => [0xEF, 0xBB, 0xBF, ...utf8.encode(text)];

  // ── routes ────────────────────────────────────────────────

  static const _none = <String, Object>{'results': <Object>[]};
  static const _page = <String, Object?>{'results': <Object>[], 'next_cursor': null};
  static const _ok = (200, <String, dynamic>{});
  static const _gone = (204, null);
  static const _conflict = (
    409,
    {
      'error': {'code': 'common.errConflict'},
    },
  );
  static const _shareGone = (
    404,
    {
      'error': {'code': 'qset.errShareNotFound'},
    },
  );
  static const _missing = (
    404,
    {
      'error': {'code': 'common.errNotFound'},
    },
  );

  bool _isMain(String id) => id == cid;

  /// `METHOD /path/:id` → its answer. First match wins.
  late final Map<String, DemoHandler> routes = () {
    final desks = {..._courseDesk.routes, ...liveDesk.routes, ..._workDesk.routes};
    return {
      ...desks,
      for (final e in _base.entries)
        if (!desks.containsKey(e.key)) e.key: e.value,
    };
  }();

  late final Map<String, DemoHandler> _base = {
    // Me.
    'GET /config': (_) {
      final c = DemoJson.from(recorded('/config')! as Map);
      return (
        200,
        {
          ...c,
          'terms': _regions(),
          'policy': {
            ...c['policy'] as Map,
            'QUESTION_SETS_MAX': 50,
            'QUESTION_SET_MAX_BYTES': 524288,
            'QUESTION_SETS_TOTAL_MAX_BYTES': 5242880,
            'QUESTION_SET_TITLE_MAX_CHARS': 100,
            'QUESTION_SET_ITEMS_MAX': 500,
            'QUESTION_SET_MEDIA_FILES_MAX': 500,
            'QUESTION_SET_MEDIA_TOTAL_MAX_BYTES': 104857600,
            'COURSE_STAFF_MAX': 20,
            'COURSE_RANGE_MAX_DAYS': 1096,
            'COURSE_IDLE_DAYS': 365,
          },
        },
      );
    },
    'GET /status': (_) => (200, recorded('/status')),
    'GET /schools': (_) => (
      200,
      {
        'results': [
          me['school'],
          {'id': 'demo-school-2', 'name': t('範例科技大學', 'Example Tech University')},
        ],
      },
    ),
    'GET /periods': (_) => (200, _periods),
    'GET /me': (_) => (200, me),
    'PATCH /me': (r) {
      me.addAll(r.body);
      return (200, me);
    },
    'POST /me/sync': (_) => (200, me),
    'POST /me/terms': (_) => (200, me),
    'PUT /me/periods': (r) => (200, me['periods'] = {'periods': r.body['periods'], 'source': 'user'}),
    'DELETE /me/periods': (_) => (200, me['periods'] = _periods),
    'GET /me/identities': (_) => (200, {'identities': <Object>[], 'has_password': true}),
    'GET /me/passkeys': (_) => (200, {'results': _passkeys}),
    'PATCH /me/passkeys/:id': (r) => _edit(_passkeys, r),
    'DELETE /me/passkeys/:id': (r) => _drop(_passkeys, r.p[0]),
    'GET /me/blocks': (_) => (200, {'results': _blocks}),
    'DELETE /me/blocks/:id': (r) => _drop(_blocks, r.p[0], key: 'user_id'),
    'POST /me/live/ticket': (_) => (200, ticket),
    'GET /me/home': (_) => (200, _home()),
    'GET /me/calendar-feed': (_) => (200, _feed),
    'POST /me/calendar-feed': (r) => (
      200,
      _feed = {
        'enabled': true,
        'url': 'https://demo.invalid/calendar/demo-${++_next}.ics',
        'include_assignments': r.body['include_assignments'] ?? _feed['include_assignments'],
        'last_fetched_at': null,
      },
    ),
    'PATCH /me/calendar-feed': (r) => (200, _feed = {..._feed, ...r.body}),
    'DELETE /me/calendar-feed': (_) {
      _feed = {..._feed, 'enabled': false, 'url': null};
      return _gone;
    },
    'GET /me/timetable': (r) =>
        (200, {'periods': me['periods'], 'entries': _entries, if (r.q['friends'] == '1') 'friends': _friendsState()}),
    'POST /me/timetable/entries': (r) {
      if (_entryRefused(r.body, null) case final no?) return no;
      _entries.add(_entry(_id('entry'), r.body));
      return (201, _entries.last);
    },
    'PUT /me/timetable/entries/:id': (r) {
      final at = _entries.indexWhere((e) => e['id'] == r.p[0]);
      if (at < 0) return _missing;
      if (_entryRefused(r.body, r.p[0]) case final no?) return no;
      _remember(_entries[at], 'edit');
      return (200, _entries[at] = _entry(r.p[0], r.body));
    },
    'DELETE /me/timetable/entries/:id': (r) {
      final e = _entries.where((x) => x['id'] == r.p[0]).firstOrNull;
      if (e == null) return _missing;
      _remember(e, 'delete');
      _entries.remove(e);
      return _gone;
    },
    'GET /me/timetable/history': (_) => (200, {'versions': _versions}),
    'POST /me/timetable/history/:id/restore': (r) => _restoreVersion(r.p[0]),
    'GET /ai-changes': (r) => (
      200,
      {
        'results': [
          for (final c in _aiChanges)
            if (c['course_id'] == r.q['course_id']) c,
        ],
      },
    ),
    'PUT /ai-changes/dismissals': (r) {
      for (final c in _aiChanges) {
        if (c['course_id'] == r.body['course_id'] &&
            c['target'] == r.body['target'] &&
            (c['created_at'] as int) <= (r.body['until'] as num)) {
          c['dismissed'] = true;
        }
      }
      return _gone;
    },
    'POST /ai-changes/:id/undo': (r) => _undoAiChange(r.p[0]),
    'GET /me/friends': (_) {
      final state = _friendsState();
      _advanceFriend4();
      return (200, state);
    },
    'GET /me/friends/pass': (_) => (200, {'token': 'demo-pass', 'step_seconds': 30, 'expires_in_ms': 30000, 'username': me['username']}),
    'POST /me/friends/:id/accept': (r) {
      final f = _incoming.where((x) => x['user_id'] == r.p[0]).firstOrNull;
      if (f == null) return _missing;
      _incoming.remove(f);
      _friends.add(f);
      return _gone;
    },
    'DELETE /me/friends/:id': (r) {
      final uid = r.p[0];
      final had =
          _incoming.any((x) => x['user_id'] == uid) ||
          _outgoing.any((x) => x['user_id'] == uid) ||
          _friends.any((x) => x['user_id'] == uid);
      _incoming.removeWhere((x) => x['user_id'] == uid);
      _outgoing.removeWhere((x) => x['user_id'] == uid);
      _friends.removeWhere((x) => x['user_id'] == uid);
      return had ? _gone : _missing;
    },
    'GET /me/friends/:id/timetable': (r) {
      final f = [..._friends, ..._incoming, ..._outgoing].where((x) => x['user_id'] == r.p[0]).firstOrNull;
      return f == null ? _missing : (200, _friendWeek(f));
    },
    'GET /users/:username': (r) {
      final name = Uri.decodeComponent(r.p[0]).replaceFirst('@', '');
      if (name == me['username']) {
        return (
          200,
          {
            'user_id': me['id'],
            'username': name,
            'display_name': me['display_name'],
            'friend_requests_open': true,
            'relationship': 'self',
            'timetable': null,
            'blocked': false,
          },
        );
      }
      final blocked = _blocks.where((x) => x['username'] == name).firstOrNull;
      if (blocked != null) {
        return (200, {...blocked, 'friend_requests_open': false, 'relationship': 'none', 'timetable': null, 'blocked': true});
      }
      final f = _friends.where((x) => x['username'] == name).firstOrNull;
      final asking = _incoming.where((x) => x['username'] == name).firstOrNull;
      final asked = _outgoing.where((x) => x['username'] == name).firstOrNull;
      final who = f ?? asking ?? asked ?? (name == 'demo.friend4' ? _friend4() : null);
      if (who == null) return _missing;
      final rel = f != null ? 'friends' : (asking != null ? 'incoming' : (asked != null ? 'outgoing' : 'none'));
      return (
        200,
        {
          ...who,
          'friend_requests_open': true,
          'relationship': rel,
          'timetable': f != null && f['timetable_visible'] == true ? _friendWeek(f) : null,
          'blocked': false,
        },
      );
    },
    'GET /me/study-plan': (_) => (
      200,
      {
        'reminder': _reminder,
        'events': [
          {
            'id': 'demo-due',
            'kind': 'assignment',
            'title': t('期中報告：品牌 STP 分析', 'Midterm report: brand STP analysis'),
            'at': _t0 + 10 * _day,
            'days_left': 10,
            'course_title': courses[cid]!['title'],
          },
          ..._exams,
        ],
        'sessions': [
          for (var i = 1; i <= 3; i++) {'start_at': _midnight(i * 2) + 19 * _hour, 'title': t('複習行銷管理', 'Review marketing management')},
        ],
      },
    ),
    'GET /me/study-plan.ics': (_) => (200, 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//UniCou//Demo//EN\r\nEND:VCALENDAR\r\n'),
    'POST /me/study-exams': (r) {
      final at = (r.body['exam_at'] as num).toInt();
      _exams.add({
        'id': _id('study'),
        'kind': 'exam',
        'title': r.body['title'],
        'at': at,
        'days_left': (at - now()) ~/ _day,
        'course_title': null,
      });
      return (201, _exams.last);
    },
    'DELETE /me/study-exams/:id': (r) => _drop(_exams, r.p[0]),
    'PUT /me/study-reminder': (r) => (200, _reminder = {..._reminder, ...r.body}),
    'GET /me/review/queue': (_) => (
      200,
      {
        'due_count': _review.length,
        'scheduled_count': _review.length,
        'learned_count': 5,
        'next_due_at': _review.isEmpty ? _t0 + 2 * _day : null,
        'items': _review,
      },
    ),
    'GET /me/review/book': (_) => (200, {'items': _review}),
    'POST /me/review/items/:id': (r) {
      final q = _review.where((x) => x['item_id'] == r.p[0]).firstOrNull;
      if (q == null) return _missing;
      final key = [
        for (final o in _rows(q, 'options'))
          if (o['is_correct'] == true) o['id'],
      ];
      final mine = (r.body['options'] as List? ?? const []).toSet();
      final right = mine.length == key.length && mine.containsAll(key);
      if (right) _review.remove(q);
      return (200, {'correct': right, 'correct_option_ids': key, 'due_at': now() + (right ? 3 : 1) * _day});
    },
    'GET /notifications': (r) => (
      200,
      {
        'items': [
          for (final n in _notifications)
            if (r.q['course_id'] == null || r.q['course_id'] == n['course_id'])
              if (r.q['read'] == null || r.q['read'] == 'all' || (r.q['read'] == 'read') == (n['read_at'] != null)) n,
        ],
        'next_cursor': null,
      },
    ),
    'POST /notifications/:id/read': (r) {
      for (final n in _notifications) {
        if (n['id'] == r.p[0]) n['read_at'] ??= now();
      }
      return _ok;
    },
    'POST /notifications/read-all': (_) {
      for (final n in _notifications) {
        n['read_at'] ??= now();
      }
      return _ok;
    },
    'GET /notifications/preferences': (_) => (200, {'push_enabled': _push}),
    'PUT /notifications/preferences': (r) => (200, {'push_enabled': _push = r.body['push_enabled'] == true}),

    // Question sets (kept in memory).
    'GET /me/question-sets': (_) => (
      200,
      {
        'sets': [
          for (final s in sets.values.toList()..sort((a, b) => (b['updated_at'] as int).compareTo(a['updated_at'] as int))) _setMeta(s),
        ],
      },
    ),
    'POST /me/question-sets': (r) => (
      201,
      _setMeta(_newSet(r.q['title'] ?? r.body['title'] as String? ?? t('匯入的題目', 'Imported questions'), imported: r.q.containsKey('title'))),
    ),
    'POST /me/question-sets/preview': (_) => (200, _importPreview()),
    'GET /me/question-sets/template': (_) => (200, csv(_templateCsv[en]!)),
    'GET /me/question-sets/:id': (r) => sets[r.p[0]] == null ? _missing : (200, {..._setMeta(sets[r.p[0]]!), ...sets[r.p[0]]!}),
    'PATCH /me/question-sets/:id': (r) {
      final s = sets[r.p[0]];
      if (s == null) return _missing;
      if (r.body['rev'] != s['rev']) return _conflict;
      if (r.body['title'] is String) s['title'] = r.body['title'];
      if (r.body['items'] is List) {
        s['items'] = [
          for (final i in _rows(r.body, 'items'))
            {
              ...i,
              'id': '${i['id'] ?? ''}'.isEmpty ? _id('item') : i['id'],
              'options': [
                for (final o in _rows(i, 'options')) {...o, 'id': '${o['id'] ?? ''}'.isEmpty ? _id('option') : o['id']},
              ],
            },
        ];
      }
      s['rev'] = (s['rev'] as int) + 1;
      s['updated_at'] = now();
      return (200, {..._setMeta(s), if (r.body['items'] is List) 'items': s['items']});
    },
    'DELETE /me/question-sets/:id': (r) => sets.remove(r.p[0]) == null ? _missing : _gone,
    'POST /me/question-sets/:id/share': (r) {
      final s = sets[r.p[0]];
      if (s == null) return _missing;
      if (s['share'] == null || r.body['renew'] == true) {
        s['share'] = {'token': 'demo-share-${'${++_next}'.padLeft(32, '0')}', 'shared_at': now()};
      }
      return (200, s['share'] as DemoJson);
    },
    'DELETE /me/question-sets/:id/share': (r) {
      final s = sets[r.p[0]];
      if (s == null) return _missing;
      s['share'] = null;
      return _gone;
    },
    'POST /shared-question-sets/open': (r) {
      final token = r.body['token'];
      final own = sets.values.where((s) => (s['share'] as Map?)?['token'] == token).firstOrNull;
      if (own != null) return (200, {'mine': true, 'id': own['id']});
      if (token != sharedToken) return _shareGone;
      final items = _friendsQuestions();
      return (
        200,
        {
          'mine': false,
          'id': 'demo-set-friend',
          'title': t('消費者行為重點', 'Consumer behavior essentials'),
          'item_count': items.length,
          'updated_at': _t0 - _day,
          'owner': {'id': friendId, 'display_name': t('示範好友一', 'Demo friend one')},
          'items': [
            for (final i in items)
              {
                for (final k in const ['id', 'type', 'prompt', 'tags', 'chapter']) k: i[k],
                'allow_other': false,
                'has_answer': _rows(i, 'options').any((o) => o['is_correct'] == true),
                'options': [
                  for (final o in _rows(i, 'options')) {'id': o['id'], 'label': o['label']},
                ],
              },
          ],
        },
      );
    },
    // The demo's sets have no pictures.
    'POST /shared-question-sets/picture': (_) => _shareGone,
    'POST /shared-question-sets/save': (r) {
      if (r.body['token'] != sharedToken) return _shareGone;
      final copy = _newSet(t('消費者行為重點', 'Consumer behavior essentials'), imported: false)..['items'] = _friendsQuestions();
      return (201, _setMeta(copy));
    },
    'PUT /me/question-sets/:id/progress': (r) {
      sets[r.p[0]]?['progress'] = r.body['items'];
      return _gone;
    },
    'POST /me/question-sets/:id/add-to-course': (r) {
      final s = sets[r.p[0]];
      if (s == null) return _missing;
      final ids = (r.body['item_ids'] as List? ?? const []).toSet();
      final chosen = [
        for (final i in _rows(s, 'items'))
          if (ids.contains(i['id'])) i,
      ];
      _addQuestions('${r.body['course_id']}', chosen, '${r.body['status']}', r.body['folder_id']);
      return (201, {'created': chosen.length, 'text_keys_dropped': chosen.where((i) => i['type'] == 'text').length});
    },

    // Courses.
    'GET /courses': (r) => (
      200,
      {
        'results': [
          for (final c in courses.values)
            if ((c['archived_at'] != null) == (r.q['archived'] == 'true')) _summary(c),
        ],
      },
    ),
    'GET /courses/terms': (_) => (200, {'region': 'tw', 'regions': _regions()}),
    'GET /courses/:cid': (r) => courses[r.p[0]] == null ? _missing : (200, _detail(courses[r.p[0]]!)),
    'PATCH /courses/:cid': (r) {
      final c = courses[r.p[0]];
      if (c == null) return _missing;
      c.addAll(r.body);
      final term = _regions().first;
      for (final x in [term['current'], term['next']]) {
        if (x is Map && x['code'] == c['semester']) c.addAll({'starts_at': x['starts_at'], 'ends_at': x['ends_at']});
      }
      c['rev'] = (c['rev'] as int? ?? 0) + 1;
      return (200, _detail(c));
    },
    'GET /courses/:cid/badges': (r) => courses[r.p[0]] == null ? _missing : (200, _badgesOf(r.p[0])),
    'PUT /courses/:cid/discussions/seen': (r) {
      _discussionsNew[r.p[0]] = 0;
      return _ok;
    },
    'PUT /courses/:cid/announcements/read': (r) {
      for (final a in _announcements) {
        if (a['course_id'] == r.p[0]) a['is_read'] = true;
      }
      return _ok;
    },
    'PUT /announcements/:id/read': (r) {
      for (final a in _announcements) {
        if (a['id'] == r.p[0]) a['is_read'] = true;
      }
      return _ok;
    },
    'POST /courses/:cid/live/ticket': (_) => (200, ticket),
    'GET /courses/:cid/projector': (_) => (200, {'activity_id': null, 'item': 0, 'screens': 0}),
    'PUT /courses/:cid/projector': (r) => (200, {'activity_id': r.body['activity_id'], 'item': r.body['item'] ?? 0, 'screens': 0}),
    'GET /courses/:cid/question-sources': (_) => (
      200,
      {
        'results': [
          for (final c in courses.values)
            if (c['id'] != cid) {'id': c['id'], 'title': c['title'], 'semester': c['semester'], 'archived': c['archived_at'] != null},
        ],
      },
    ),
    'GET /courses/:cid/folders': (r) =>
        courses[r.p[0]] == null ? _missing : (200, {'results': _folders.where((f) => f['course_id'] == r.p[0]).toList()}),
    'POST /courses/:cid/folders': (r) {
      if (courses[r.p[0]] == null) return _missing;
      final f = {
        'id': _id('folder'),
        'course_id': r.p[0],
        'name': r.body['name'],
        'sort': r.body['sort'] ?? _folders.where((x) => x['course_id'] == r.p[0]).length,
        'auto_date': null,
        'created_at': now(),
      };
      _folders.add(f);
      return (201, f);
    },
    'PATCH /folders/:id': (r) => _edit(_folders, r),
    'DELETE /folders/:id': (r) => _drop(_folders, r.p[0]),
    'GET /courses/:cid/members': (r) {
      final c = courses[r.p[0]];
      if (c == null) return _missing;
      final all = _rows(recorded('/courses/$cid/members'));
      return (
        200,
        {
          'results': r.q['role'] == 'student' || r.q['role'] == null ? all.take((c['student_count'] as num).toInt()).toList() : <Object>[],
          'next_cursor': null,
          'invites': {'pending': 0, 'expiring_soon': 0, 'earliest_expires_at': null, 'warning_days': 14},
          'student_no_conflicts': 0,
        },
      );
    },
    'GET /courses/:cid/staff': (r) => (
      200,
      {
        'results': [
          {'user_id': 'demo-teacher', 'display_name': t('陳雅婷', 'Ya-Ting Chen'), 'email': 'teacher@unicou.test', 'level': 'primary'},
          if (_isMain(r.p[0])) ..._tas(level: 'ta'),
        ],
      },
    ),
    'GET /courses/:cid/tas': (r) => (200, {'results': _isMain(r.p[0]) ? _tas() : <Object>[]}),
    'GET /courses/:cid/groups': (r) => (
      200,
      {
        'groups': _isMain(r.p[0]) ? _groups : <Object>[],
        if (!student) 'ungrouped': _isMain(r.p[0]) ? [_who(roster.last)] : <Object>[],
      },
    ),
    'PATCH /groups/:id': (r) => _edit(_groups, r),
    'GET /courses/:cid/roster-list': (r) => (200, {'saved': false}),
    'GET /courses/:cid/roster-diffs': (r) => (
      200,
      {
        'results': [
          if (_isMain(r.p[0]))
            {
              'id': 'demo-diff',
              'source': 'import',
              'applied': true,
              'created_at': _t0 - 20 * _day,
              'created_by_name': me['display_name'],
              'added': [
                for (var i = 0; i < 2; i++) {..._who(_person(i + 25)), 'email': null, 'active': true},
              ],
              'removed': <Object>[],
              'missing': <Object>[],
            },
        ],
      },
    ),
    'GET /courses/:cid/roster-freeze': (_) => (200, _freeze()),
    'POST /courses/:cid/roster-freeze': (_) {
      _frozen = true;
      return (200, _freeze());
    },
    'DELETE /courses/:cid/roster-freeze': (_) {
      _frozen = false;
      return (200, _freeze());
    },
    'GET /courses/:cid/reports': (r) =>
        courses[r.p[0]] == null ? _missing : (200, {'results': _reports.where((x) => x['course_id'] == r.p[0]).toList()}),
    'POST /courses/:cid/reports/:id/resolve': (r) {
      final before = _reports.length;
      _reports.removeWhere((x) => x['id'] == r.p[1] && x['course_id'] == r.p[0]);
      return _reports.length == before ? _missing : _gone;
    },
    'GET /courses/:cid/slides': (_) => (200, {'results': <Object>[], 'used_bytes': 0, 'quota_bytes': 209715200}),
    'GET /courses/:cid/slides/:id': (_) => _missing,

    // Announcements, discussions, messages.
    'GET /courses/:cid/announcements': (r) {
      if (courses[r.p[0]] == null) return _missing;
      final list = _announcements.where((a) => a['course_id'] == r.p[0]).toList();
      return (200, {'results': list, 'next_cursor': null, 'unread_count': list.where((a) => a['is_read'] != true).length});
    },
    'POST /courses/:cid/announcements': (r) {
      if (courses[r.p[0]] == null) return _missing;
      final a = <String, dynamic>{
        'id': _id('announcement'),
        'course_id': r.p[0],
        'title': r.body['title'],
        'body': r.body['body'],
        'author': {'id': me['id'], 'display_name': me['display_name']},
        'published_at': now(),
        'updated_at': now(),
        'edited': false,
        'is_read': true,
        'attachments': <Object>[],
        'rev': 0,
      };
      _announcements.insert(0, a);
      return (201, a);
    },
    'GET /announcements/:id': (r) => _find(_announcements, r.p[0]),
    'PATCH /announcements/:id': (r) => _edit(_announcements, r, also: {'edited': true, 'updated_at': now()}),
    'DELETE /announcements/:id': (r) => _drop(_announcements, r.p[0]),
    'GET /courses/:cid/discussions': (r) => courses[r.p[0]] == null
        ? _missing
        : (200, {'results': _topics.where((d) => d['course_id'] == r.p[0]).toList(), 'next_cursor': null}),
    'POST /courses/:cid/discussions': (r) {
      if (courses[r.p[0]] == null) return _missing;
      final d = <String, dynamic>{
        'id': _id('topic'),
        'course_id': r.p[0],
        'title': r.body['title'],
        'body': r.body['body'],
        'author': {'id': me['id'], 'display_name': me['display_name']},
        'replies_open': true,
        'reply_count': 0,
        'last_reply_at': null,
        'created_at': now(),
        'updated_at': now(),
        'edited': false,
      };
      _topics.insert(0, d);
      _discussionsNew[r.p[0]] = (_discussionsNew[r.p[0]] ?? 0) + 1;
      return (201, {...d, 'replies': <Object>[]});
    },
    'GET /discussions/:id': (r) {
      final d = _topics.where((x) => x['id'] == r.p[0]).firstOrNull;
      return d == null ? _missing : (200, {...d, 'replies': _replies[r.p[0]] ?? const <Object>[]});
    },
    'PATCH /discussions/:id': (r) => _edit(_topics, r, also: {'replies': _replies[r.p[0]] ?? const <Object>[]}),
    'DELETE /discussions/:id': (r) {
      _replies.remove(r.p[0]);
      return _drop(_topics, r.p[0]);
    },
    'POST /discussions/:id/replies': (r) {
      final d = _topics.where((x) => x['id'] == r.p[0]).firstOrNull;
      if (d == null) return _missing;
      final reply = <String, dynamic>{
        'id': _id('reply'),
        'body': r.body['body'],
        'created_at': now(),
        'author': {'id': me['id'], 'display_name': me['display_name'], 'staff': !student},
        'mine': true,
      };
      (_replies[r.p[0]] ??= []).add(reply);
      d.addAll({'reply_count': _replies[r.p[0]]!.length, 'last_reply_at': now()});
      final courseId = d['course_id'] as String?;
      if (courseId != null) _discussionsNew[courseId] = (_discussionsNew[courseId] ?? 0) + 1;
      return (201, reply);
    },
    'DELETE /discussions/:id/replies/:rid': (r) {
      final list = _replies[r.p[0]];
      if (list == null) return _missing;
      final res = _drop(list, r.p[1]);
      if (res.$1 == 204) {
        final d = _topics.where((x) => x['id'] == r.p[0]).firstOrNull;
        d?['reply_count'] = list.length;
      }
      return res;
    },
    'GET /courses/:cid/messages': (r) {
      if (courses[r.p[0]] == null) return _missing;
      final threads = _messages[r.p[0]] ?? const {};
      return (
        200,
        {
          'open': _messagesOpen[r.p[0]] ?? true,
          'threads': [
            for (final e in threads.entries)
              if (e.value.isNotEmpty)
                {
                  'student': _thread(r.p[0], e.key),
                  'last': {'body': e.value.last['body'], 'created_at': e.value.last['created_at']},
                  'count': e.value.length,
                  'awaiting_reply': e.value.last['from_student'],
                },
          ],
        },
      );
    },
    'PUT /courses/:cid/messages/open': (r) =>
        courses[r.p[0]] == null ? _missing : (200, {'open': _messagesOpen[r.p[0]] = r.body['open'] == true}),
    'GET /courses/:cid/messages/:uid': (r) => courses[r.p[0]] == null
        ? _missing
        : (
            200,
            {
              'open': _messagesOpen[r.p[0]] ?? true,
              'student': _thread(r.p[0], r.p[1]),
              'messages': _messages[r.p[0]]?[r.p[1]] ?? const <Object>[],
            },
          ),
    'POST /courses/:cid/messages/:uid': (r) {
      if (courses[r.p[0]] == null) return _missing;
      final s = studentsOf(r.p[0]).firstWhere((x) => x['user_id'] == r.p[1], orElse: () => _person(0));
      final m = _message('${r.body['body']}', s, fromStudent: student);
      ((_messages[r.p[0]] ??= {})[r.p[1]] ??= []).add(m);
      return (201, m);
    },

    // Assignments.
    'GET /courses/:cid/assignments': (r) => (200, _isMain(r.p[0]) ? _assignments() : _page),
    'GET /assignments/:id/submissions': (r) => (200, recorded('/assignments/${r.p[0]}/submissions') ?? _page),
    'GET /assignments/:id/feedback-first': (_) => (
      200,
      {
        'enabled': false,
        'until': null,
        'allow_revision': false,
        'scores_released': false,
        'ungraded': 0,
        'counts': <String, Object>{},
        'results': <Object>[],
      },
    ),

    // Attendance (the open sheet is DemoBackend's).
    'GET /attendance/:id': (r) {
      final s =
          _rows(recorded('/courses/$cid/attendance')).where((x) => x['id'] == r.p[0]).firstOrNull ?? recorded('/attendance/${r.p[0]}');
      return s == null ? _missing : (200, s);
    },
    'GET /attendance/:id/records': (r) => (200, _records(r.p[0])),
    // The open sheet's code is DemoBackend's; a closed one has none.
    'GET /attendance/:id/code': (_) => (
      409,
      {
        'error': {'code': 'attendance.errClosed'},
      },
    ),
    'GET /attendance/:id/locations': (r) => (
      200,
      {
        'attendance_id': r.p[0],
        'mode': 'quick',
        'phase': 'closed',
        'radius_m': 100,
        'center': null,
        'purged': false,
        'results': <Object>[],
      },
    ),
    'GET /courses/:cid/attendance': (r) {
      final rows = _isMain(r.p[0]) ? _rows(recorded('/courses/$cid/attendance')) : <Map<String, dynamic>>[];
      final upcoming = r.q['view'] == 'upcoming';
      return (200, {'results': rows.where((x) => (x['status'] == 'scheduled') == upcoming).toList(), 'next_cursor': null});
    },
    'GET /courses/:cid/live': (_) => (200, {'server_now': now(), 'attendance': <Object>[], 'activities': <Object>[]}),
    'GET /courses/:cid/attendance/summary': (r) =>
        (200, _isMain(r.p[0]) ? recorded('/courses/$cid/attendance/summary') : {'closed_sessions': 0, ..._none}),
    'GET /courses/:cid/attendance/export': (_) => (200, csv(_attendanceCsv())),
    'GET /courses/:cid/attendance-schedules': (r) => (200, {'results': _isMain(r.p[0]) ? _schedules : <Object>[]}),
    'PATCH /attendance-schedules/:id': (r) => _edit(_schedules, r),
    'GET /courses/:cid/me/attendance': (_) {
      final sheets = _rows(recorded('/courses/$cid/attendance'));
      return (
        200,
        {
          'summary': {'closed_sessions': sheets.length, 'on_time': sheets.length, 'late': 0, 'absent': 0, 'leave': 0, 'attendance_rate': 1},
          'results': [
            for (final s in sheets)
              {
                'attendance_id': s['id'],
                'title': s['title'],
                'mode': s['mode'],
                'opened_at': s['opened_at'],
                'closed_at': s['closed_at'],
                'status': 'on_time',
                'leave_type': null,
                'checked_in_at': (s['opened_at'] as num).toInt() + 40000,
              },
          ],
        },
      );
    },

    // Activities.
    'GET /courses/:cid/activities': (r) => (200, _activityPage(r.p[0], r.q)),
    'GET /activities/:id': (r) => _activity(r.p[0]) == null ? _missing : (200, _activity(r.p[0])),
    'DELETE /activities/:id': (r) => r.p[0] != DemoBackend.examId && _activities.remove(r.p[0]) != null ? _gone : _missing,
    'GET /activities/:id/stats': (r) =>
        (200, {'source': 'd1', 'phase': _activity(r.p[0])?['status'], 'stats': _stats(_activity(r.p[0]) ?? const {})}),
    'GET /activities/:id/responses': (r) => (
      200,
      {
        'source': 'd1',
        'phase': _activity(r.p[0])?['status'],
        'anonymous': false,
        'answer_mode': 'individual',
        'results': _answers(_activity(r.p[0]) ?? const {}),
        'next_cursor': null,
      },
    ),
    'GET /activities/:id/review': (r) => _activity(r.p[0]) == null ? _missing : (200, _reviewOf(_activity(r.p[0])!)),
    'GET /activities/:id/reasons': (r) => (
      200,
      {
        'activity_id': r.p[0],
        'status': _activity(r.p[0])?['status'],
        'supported': false,
        'enabled': false,
        'minimum': 3,
        'count': null,
        'results': <Object>[],
      },
    ),
    'GET /activities/:id/learning': (r) => (
      200,
      {
        'activity_id': r.p[0],
        'run_no': 1,
        'status': _activity(r.p[0])?['status'],
        'supported': false,
        'settings': {'confidence': false, 'transfer': null},
        'two_rounds': false,
        'discussion_ends_at': null,
        'answered': 0,
        'suppressed': false,
        'result': null,
        'transfer_result': null,
      },
    ),
    'GET /activities/:id/transfer/suggestions': (_) => (200, _none),
    'GET /activities/:id/decision': (_) =>
        (200, {'recommendation': 'insufficient', 'confidence': 'insufficient', 'joined': 0, 'answered': 0}),
    'GET /activities/:id/item-analysis': (r) => _activity(r.p[0]) == null ? _missing : (200, _itemAnalysis(r.p[0])),
    'GET /activities/:id/answer-patterns': (_) => (
      200,
      {
        'status': 'ok',
        'paper_count': 28,
        'min_papers': 10,
        'students': [
          {
            ..._who(_person(4)),
            'reasons': [
              {'code': 'fast', 'seconds_per_item': 4, 'class_median_seconds_per_item': 21, 'scored': 5, 'correct': 2},
            ],
          },
        ],
      },
    ),
    'GET /activities/:id/exam-stats': (r) =>
        recorded('/activities/${r.p[0]}/exam-stats') == null ? _missing : (200, recorded('/activities/${r.p[0]}/exam-stats')),
    'GET /activities/:id/corrections': (_) => (200, _none),
    'GET /activities/:id/windows': (r) => (200, _windowsView(r.p[0])),
    'GET /activities/:id/monitor': (r) => (200, _monitor(r.p[0])),
    'GET /activities/:id/peer/results': (_) => (200, _peerResults()),
    'GET /activities/:id/seb/settings': (r) => (
      200,
      {
        'mode': 'off',
        'verify': 'config_key',
        'bek': <Object>[],
        'options': <String, Object>{},
        'has_quit_password': false,
        'template': {'present': false, 'start_url': null},
        'config_key': null,
        'start_url': 'https://demo.invalid/courses/$cid/exam/${r.p[0]}',
        'take_a_test': {'mode': 'off', 'enforce_lockdown': true},
        'monitor': {'enabled': true, 'fullscreen': false, 'locked': false},
        'take_a_test_url': null,
        'strict_nonce': false,
        'ip_allow': <Object>[],
        'has_proctor_password': false,
        'exempt': <Object>[],
      },
    ),
    'GET /activities/:id/seb/status': (_) => (
      200,
      {
        'mode': 'off',
        'required': false,
        'exempt': false,
        'satisfied': true,
        'methods': {'seb': true, 'take_a_test': false},
      },
    ),
    'GET /activities/:id/seb/events': (_) => (200, _none),
    // The demo's exam is over: there is nothing to start.
    'GET /activities/:id/exam-entry': (r) => (200, {'state': _activity(r.p[0])?['kind'] == 'exam' ? 'submitted' : 'not_exam'}),
    'GET /activities/:id/my-response': (r) => (200, _myResponse(r.p[0])),
    'GET /activities/:id/draft': (_) => (200, {'draft': null}),

    // Statistics, grades, alerts.
    'GET /courses/:cid/stats/summary': (r) =>
        (200, _isMain(r.p[0]) ? recorded('/courses/$cid/stats/summary') : {'closed_sessions': 0, ..._page}),
    'GET /courses/:cid/stats/students': (r) => (200, _isMain(r.p[0]) ? recorded('/courses/$cid/stats/summary') : _page),
    'GET /courses/:cid/stats/folders': (r) => (
      200,
      {
        'roster_count': roster.length,
        'results': [
          if (_isMain(r.p[0]))
            for (final (i, f) in _folders.take(3).indexed)
              {
                'folder_id': f['id'],
                'folder_name': f['name'],
                'activities': 3 - i,
                'items': 3 - i,
                'responses': 70 - i * 20,
                'answer_rate': 0.86 - i * 0.05,
                'correct_rate': 0.78 - i * 0.06,
              },
        ],
      },
    ),
    'GET /courses/:cid/me/stats': (_) => (
      200,
      {
        'total_items': 9,
        'answered': 8,
        'correct': 6,
        'answer_rate': 0.8889,
        'correct_rate': 0.75,
        'closed_sessions': 5,
        'on_time': 5,
        'late': 0,
        'absent': 0,
        'leave': 0,
        'attendance_rate': 1,
        'folders': [
          for (final f in _folders.take(2))
            {
              'folder_id': f['id'],
              'folder_name': f['name'],
              'total_items': 4,
              'answered': 4,
              'correct': 3,
              'answer_rate': 1,
              'correct_rate': 0.75,
            },
        ],
      },
    ),
    'GET /courses/:cid/me/grade': (r) =>
        (200, {'components': _components(r.p[0]), 'scores': _scores(0), 'total': _total(r.p[0], 0), 'auditing': false}),
    'GET /courses/:cid/grade-scheme': (r) => courses[r.p[0]] == null ? _missing : (200, _schemeOf(r.p[0])),
    'PUT /courses/:cid/grade-scheme': (r) {
      if (courses[r.p[0]] == null) return _missing;
      final cur = _schemeOf(r.p[0]);
      return (200, _schemes[r.p[0]] = {...r.body, 'rev': (cur['rev'] as int) + 1});
    },
    'GET /courses/:cid/grades': (r) => (
      200,
      {
        'components': _components(r.p[0]),
        'homework': [
          for (final a in _rows(_assignments()))
            {'id': a['id'], 'title': a['title'], 'max_score': a['max_score'], 'scores_released': a['scores_released']},
        ],
        'results': [
          if (_isMain(r.p[0]))
            for (final (i, s) in roster.indexed)
              {..._who(s), 'scores': _scores(i), 'homework': <String, Object>{}, 'total': _total(r.p[0], i)},
        ],
        'next_cursor': null,
      },
    ),
    'GET /courses/:cid/gradebook/sources': (_) => (
      200,
      {
        'sources': [
          {'key': 'total', 'kind': 'total', 'title': null},
          {'key': 'exam:${DemoBackend.examId}', 'kind': 'exam', 'title': _activities[DemoBackend.examId]!['title']},
          for (final a in _rows(_assignments())) {'key': 'homework:${a['id']}', 'kind': 'homework', 'title': a['title']},
        ],
      },
    ),
    'GET /courses/:cid/alert-settings': (r) => courses[r.p[0]] == null ? _missing : (200, _alertSettingsOf(r.p[0])),
    'PUT /courses/:cid/alert-settings': (r) {
      if (courses[r.p[0]] == null) return _missing;
      final cur = _alertSettingsOf(r.p[0]);
      return (200, _alertSettings[r.p[0]] = {...cur, ...r.body, 'rev': (cur['rev'] as int) + 1});
    },
    'GET /courses/:cid/alerts': (r) {
      final all = _isMain(r.p[0]) ? _alerts : const <DemoJson>[];
      return (
        200,
        {
          'results': [
            for (final a in all)
              if (r.q['status'] == null || r.q['status'] == a['status']) a,
          ],
          'counts': {
            for (final s in ['open', 'cared', 'resolved']) s: all.where((a) => a['status'] == s).length,
          },
        },
      );
    },
    'PATCH /courses/:cid/alerts/:id': (r) =>
        _edit(_alerts, DemoRequest([r.p[1]], r.q, r.body), also: {'handled_at': now(), 'handled_by_name': me['display_name']}),
    'POST /courses/:cid/alerts/:id/care': (r) => _edit(
      _alerts,
      DemoRequest([r.p[1]], r.q, const {}),
      also: {'status': 'cared', 'care_sent_at': now(), 'handled_at': now(), 'handled_by_name': me['display_name']},
    ),
    'GET /courses/:cid/early-warning': (r) => (
      200,
      {
        'enabled': true,
        'week': 6,
        'students': [
          if (_isMain(r.p[0]))
            for (var i = 27; i < 30; i++)
              {
                ..._who(_person(i)),
                'decision': _warning[_person(i)['user_id']],
                'note': null,
                'decided_at': null,
                'decided_by_name': null,
                'reasons': [
                  {
                    'rule': i == 28 ? 'answer_rate' : 'consecutive_absence',
                    'value': i == 28 ? 38 : 2,
                    'threshold': i == 28 ? 50 : 2,
                    'record_count': 1,
                    'records': [
                      {
                        'type': i == 28 ? 'activity' : 'attendance',
                        'title': i == 28 ? _activities[quizId]!['title'] : _date(_t0 - 7 * _day),
                        'at': _t0 - 7 * _day,
                      },
                    ],
                  },
                ],
                'new_rules': <Object>[],
              },
        ],
      },
    ),
    'PUT /courses/:cid/early-warning/:uid': (r) {
      _warning[r.p[1]] = r.body['decision'] as String?;
      return (200, {'decision': r.body['decision']});
    },
    'GET /courses/:cid/calibration': (_) => (200, _calibration()),
    'GET /courses/:cid/my-calibration': (_) => (200, _calibration()),
    'GET /courses/:cid/review-hotspots': (_) => (
      200,
      {
        'items': [
          {
            'activity_title': _activities[quizId]!['title'],
            'prompt': _rows(_activities[quizId], 'items').first['prompt'],
            'answered': 26,
            'wrong': 6,
            'misconceptions': <Object>[],
          },
        ],
      },
    ),
    'GET /courses/:cid/class-sessions': (r) => (
      200,
      {
        'items': [
          if (_isMain(r.p[0]))
            for (var i = 0; i < 3; i++) {'id': 'demo-session-$i', 'date': _date(_t0 - i * 7 * _day), 'activity_count': 3 - i},
        ],
      },
    ),
    'GET /courses/:cid/class-sessions/:id/report': (_) => (
      200,
      {
        'students': 28,
        'participation_rate': 0.9,
        'correct_rate': 0.76,
        'timeline': [
          for (final (i, id) in [quizId, '01a28be0-9b50-73d0-883c-5f9a2486dada', '01a28be0-9b75-732d-9801-a7347ec47f65'].indexed)
            {
              'activity_id': id,
              'title': _activities[id]!['title'],
              'minute': 8 + i * 16,
              'answered': 26 - i * 2,
              'participation_rate': 0.92 - i * 0.05,
              'correct_rate': i == 2 ? null : 0.8 - i * 0.08,
              'suppressed': false,
            },
        ],
        'misconceptions': [
          {'label': t('把「通路」當成「推廣」', 'Confusing place with promotion'), 'picks': 4},
        ],
      },
    ),
    'GET /courses/:cid/learning-gain': (_) => (200, {'status': 'ok', 'matched': 24, 'pre_rate': 0.52, 'post_rate': 0.81, 'gain': 0.6}),

    // Exports and files: one ready-made CSV.
    'GET /courses/:cid/exports': (r) => (
      200,
      {
        'results': _isMain(r.p[0]) ? [_export('attendance')] : <Object>[],
        'next_cursor': null,
      },
    ),
    'POST /courses/:cid/exports': (r) => (201, _export('${r.body['kind'] ?? 'attendance'}')),
    'POST /activities/:id/export': (_) => (201, _export('activity_result')),
    'GET /exports/:id/download': (_) => (200, csv(_attendanceCsv())),
    'GET /courses/:cid/export-layouts/:kind': (_) => (
      200,
      {
        'available': [
          for (final c in [
            ('student_no', t('學號', 'Student no.')),
            ('name', t('姓名', 'Name')),
            ('on_time', t('準時', 'On time')),
            ('absent', t('缺席', 'Absent')),
          ])
            {'key': c.$1, 'title': c.$2},
        ],
        'mine': null,
        'course': null,
      },
    ),
    'PUT /courses/:cid/export-layouts/:kind': (_) => _gone,
    'POST /courses/:cid/question-imports/preview': (_) => (200, _importPreview()),
    'GET /courses/:cid/question-imports/template': (_) => (200, csv(_templateCsv[en]!)),
    'GET /courses/:cid/roster-imports/template': (r) => (200, csv(r.q['kind'] == 'numbers' ? _rosterCsv[en]!.$2 : _rosterCsv[en]!.$1)),
    'POST /courses/:cid/question-imports': (r) {
      final rows = _importRows();
      _addQuestions(r.p[0], rows, r.q['status'] ?? 'draft', null);
      return (201, {'created': rows.length, 'folders_created': 0, 'status': r.q['status'] ?? 'draft', 'skipped': 0});
    },

    // The class's side channels.
    'PUT /courses/:cid/live-feedback': (_) => _feedback(),
    'POST /courses/:cid/live-feedback/reset': (_) => _feedback(),
    'POST /auth/refresh': (_) => (200, {'access_token': 'demo', 'refresh_token': 'demo', 'access_expires_at': now() + _day}),
    'POST /auth/logout': (_) => _ok,
  };

  /// What the App can ask for that would need a real server, a file store or another person: refused with a message
  /// saying so. Listed one by one, so a new request in the App is noticed (test/demo/demo_endpoints_test.dart).
  static const refused = {
    'POST /courses',
    'POST /courses/sample',
    'POST /courses/join',
    'DELETE /courses/:cid',
    'DELETE /courses/:cid/sample',
    'POST /courses/:cid/leave',
    'POST /courses/:cid/archive',
    'POST /courses/:cid/unarchive',
    'POST /courses/:cid/copy',
    'POST /courses/:cid/copy-activities',
    'POST /courses/:cid/question-picks',
    'POST /courses/:cid/join-code',
    'DELETE /courses/:cid/join-code',
    'PUT /courses/:cid/meetings',
    'PUT /courses/:cid/periods',
    'DELETE /courses/:cid/periods',
    'POST /courses/:cid/members',
    'POST /courses/:cid/invites/renew',
    'POST /courses/:cid/members/:uid/invite/renew',
    'POST /courses/:cid/members/reorder',
    'PATCH /courses/:cid/members/:uid',
    'DELETE /courses/:cid/members/:uid',
    'PATCH /courses/:cid/members/:uid/student-no',
    'POST /courses/:cid/roster-imports',
    'PUT /courses/:cid/roster-list',
    'DELETE /courses/:cid/roster-list',
    'POST /roster-imports/:id/commit',
    'POST /roster-imports/:id/confirm-numbers',
    'POST /courses/:cid/tas',
    'DELETE /courses/:cid/tas/:uid',
    'POST /courses/:cid/teachers',
    'DELETE /courses/:cid/teachers/:uid',
    'POST /courses/:cid/groups',
    'POST /courses/:cid/groups/auto',
    'DELETE /courses/:cid/groups',
    'DELETE /groups/:id',
    'PUT /groups/:id/members',
    'POST /courses/:cid/activities',
    'POST /courses/:cid/quick',
    'POST /courses/:cid/numeric-preview',
    'PUT /activities/:id',
    'PATCH /activities/:id/live',
    'POST /activities/:id/open',
    'POST /activities/:id/close',
    'POST /activities/:id/reset',
    'POST /activities/:id/duplicate',
    'POST /activities/:id/keep-images',
    'PUT /activities/:id/schedule',
    'DELETE /activities/:id/schedule',
    'PUT /activities/:id/misconceptions',
    'POST /activities/:id/responses',
    'POST /activities/:id/submission',
    'PUT /activities/:id/draft',
    'POST /activities/:id/monitor-events',
    'POST /activities/:id/grades:bulk',
    'PATCH /responses/:id/grade',
    'PUT /activities/:id/items/:item/correct-text',
    'POST /activities/:id/items/:item/corrections',
    'POST /activities/:id/items/:item/corrections:preview',
    'POST /activities/:id/windows:bulk',
    'PUT /activities/:id/windows/:uid',
    'DELETE /activities/:id/windows/:uid',
    'POST /activities/:id/peer-reviews',
    'PUT /activities/:id/peer/targets',
    'PUT /activities/:id/reasons',
    'PUT /activities/:id/learning',
    'POST /activities/:id/rounds',
    'POST /activities/:id/transfer/push',
    'POST /activities/:id/decision',
    'POST /activities/:id/decision/action',
    'PUT /activities/:id/decision/reason',
    'GET /activities/:id/seb/config',
    'PUT /activities/:id/seb/settings',
    'PUT /activities/:id/seb/template',
    'DELETE /activities/:id/seb/template',
    'PUT /activities/:id/seb/exempt/:uid',
    'POST /activities/:id/seb/launch',
    'POST /activities/:id/seb/short-code',
    'POST /activities/:id/take-a-test/launch',
    'PUT /activities/:id/live-activity/:token',
    'DELETE /activities/:id/live-activity/:token',
    'POST /courses/:cid/assignments',
    'PATCH /assignments/:id',
    'DELETE /assignments/:id',
    'POST /assignments/:id/keep-files',
    'PUT /assignments/:id/feedback-first',
    'DELETE /assignments/:id/feedback-first',
    'POST /assignments/:id/feedback-first/remind',
    'PUT /assignments/:id/feedback-first/replies/:uid',
    'PUT /assignments/:id/my-feedback/open',
    'PUT /assignments/:id/my-feedback/response',
    'PUT /assignments/:id/my-submission',
    'PUT /assignments/:id/submissions/:uid/grade',
    'POST /courses/:cid/attendance',
    'PATCH /attendance/:id',
    'DELETE /attendance/:id',
    'POST /attendance/:id/close',
    'POST /attendance/:id/check-in',
    'PATCH /attendance/:id/records/:uid',
    'POST /courses/:cid/attendance-schedules',
    'DELETE /attendance-schedules/:id',
    'POST /courses/:cid/draws',
    'PUT /courses/:cid/live-feedback/mine',
    'POST /courses/:cid/live-feedback/pulse',
    'POST /courses/:cid/live-feedback/pulse/end',
    'PUT /courses/:cid/live-feedback/pulse/mine',
    'PUT /courses/:cid/live-qa',
    'POST /courses/:cid/live-qa/clear',
    'POST /courses/:cid/live-qa/questions',
    'PATCH /courses/:cid/live-qa/questions/:id',
    'DELETE /courses/:cid/live-qa/questions/:id',
    'PUT /courses/:cid/live-qa/questions/:id/vote',
    'POST /courses/:cid/early-warning/handoff',
    'POST /courses/:cid/gradebook/inspect',
    'POST /courses/:cid/gradebook/preflight',
    'POST /courses/:cid/gradebook/fill',
    'GET /courses/:cid/question-exports/qti',
    'POST /courses/:cid/slides',
    'PUT /courses/:cid/slides/:id/pages/:page',
    'POST /courses/:cid/slides/:id/pages/:page/questions',
    'DELETE /courses/:cid/slides/:id',
    'POST /uploads',
    'POST /uploads/:id/download-url',
    'POST /reports',
    'POST /me/blocks',
    'POST /me/friends/requests',
    'POST /me/data-export',
    'POST /me/teacher-application',
    'DELETE /me/teacher-application',
    'PUT /me/push-tokens/:token',
    'DELETE /me/push-tokens/:token',
    'DELETE /me',
    'POST /auth/logout-all',
    'POST /auth/reauth',
    'POST /auth/passkey/options',
    'POST /auth/passkey',
  };

  late final _table = [for (final e in routes.entries) (_pattern(e.key), e.value)];
  static final _refused = [for (final r in refused) _pattern(r)];
  static RegExp _pattern(String route) => RegExp('^${route.replaceAll(RegExp(r':\w+(?=/|:|$)'), '([^/]+?)')}\$');

  /// The answer to one request, or null when no route is for it.
  DemoAnswer? answer(String method, String path, Map<String, String> query, Map<String, dynamic> body) {
    for (final (pattern, handler) in _table) {
      final m = pattern.firstMatch('$method $path');
      if (m != null) return handler(DemoRequest([for (var i = 1; i <= m.groupCount; i++) m.group(i)!], query, body));
    }
    return null;
  }

  /// Whether the demo has a plan for a request of the App: an answer or a refusal.
  bool knows(String method, String path) => refuses(method, path) || _table.any((r) => r.$1.hasMatch('$method $path'));

  bool refuses(String method, String path) => _refused.any((p) => p.hasMatch('$method $path'));

  // ── small answers ─────────────────────────────────────────

  DemoAnswer _find(List<DemoJson> list, String id) {
    final x = list.where((e) => e['id'] == id).firstOrNull;
    return x == null ? _missing : (200, x);
  }

  DemoAnswer _edit(List<DemoJson> list, DemoRequest r, {DemoJson also = const {}}) {
    final x = list.where((e) => e['id'] == r.p[0]).firstOrNull;
    if (x == null) return _missing;
    x.addAll({
      for (final e in r.body.entries)
        if (e.value != null && e.key != 'rev') e.key: e.value,
      ...also,
    });
    if (x['rev'] is int) x['rev'] = (x['rev'] as int) + 1;
    return (200, x);
  }

  DemoAnswer _drop(List<DemoJson> list, String id, {String key = 'id'}) {
    final before = list.length;
    list.removeWhere((e) => e[key] == id);
    return list.length == before ? _missing : _gone;
  }

  DemoAnswer _feedback() => (200, (recorded('/courses/$cid/live')! as Map)['feedback']);

  DemoJson _newSet(String title, {required bool imported}) {
    final id = _id('set');
    return sets[id] = {
      'id': id,
      'title': title,
      'rev': 0,
      'updated_at': now(),
      'items': [
        if (imported)
          for (final r in _importRows())
            {
              ...r,
              'id': _id('item'),
              'correct_text': null,
              'chapter': null,
              'options': [
                for (final o in _rows(r, 'options')) {...o, 'id': _id('option')},
              ],
            },
      ],
      'progress': <String, dynamic>{},
    };
  }

  /// Questions added to a course's bank, newest first.
  void _addQuestions(String course, List<DemoJson> items, String status, Object? folder) {
    final old = {..._activities};
    _activities.clear();
    for (final i in items) {
      final id = _id('activity');
      _activities[id] = {
        'id': id,
        'course_id': course,
        'kind': 'question',
        'title': i['prompt'],
        'status': status == 'ready' ? 'ready' : 'draft',
        'answer_mode': 'individual',
        'folder_id': folder,
        'item_type': i['type'],
        'item_count': 1,
        'anonymous': false,
        'allow_revise': false,
        'revealed': false,
        'show_names': false,
        'opened_at': null,
        'closed_at': null,
        'run_no': 1,
        'rev': 0,
        'created_at': now(),
        'response_count': null,
        'scheduled_open_at': null,
        'scheduled_close_at': null,
        'tags': <Object>[],
        'duration_sec': 60,
        'items': [
          _item(id, '${i['type']}', '${i['prompt']}', [for (final o in _rows(i, 'options')) ('${o['label']}', o['is_correct'] == true)]),
        ],
      };
    }
    _activities.addAll(old);
  }

  static const _itemOnly = {'items', 'peer', 'course_id', 'duration_sec', 'ends_at', 'public_code', 'public_enabled', 'close_reason'};

  DemoJson _activityPage(String course, Map<String, String> q) => {
    'results': [
      for (final a in _activities.values)
        if (a['course_id'] == course &&
            (q['status'] == null || q['status']!.split(',').contains(a['status'])) &&
            (q['kind'] == null || q['kind']!.split(',').contains(a['kind'])) &&
            (q['folder'] == null || q['folder'] == a['folder_id'] || (q['folder'] == 'none' && a['folder_id'] == null)) &&
            (q['opened_since'] == null || ((a['opened_at'] as num?) ?? 0) >= int.parse(q['opened_since']!)) &&
            (!student || a['status'] == 'closed' || a['status'] == 'open'))
          {
            for (final e in a.entries)
              if (!_itemOnly.contains(e.key)) e.key: e.value,
          },
    ],
    'next_cursor': null,
  };

  DemoJson _assignments() {
    final page = DemoJson.from(recorded('/courses/$cid/assignments')! as Map);
    if (!student) return page;
    return {
      ...page,
      'results': [
        for (final (i, a) in _rows(page).indexed)
          {
            ...a,
            'my_submission': i == 0
                ? null
                : {
                    'file_id': 'demo-file',
                    'files': [
                      {'file_id': 'demo-file', 'file_name': 'demo-report.pdf', 'size_bytes': 20480},
                    ],
                    'submitted_at': _t0 - _day,
                    'version': 1,
                    'grade': null,
                  },
          },
      ],
    };
  }

  DemoJson _records(String id) {
    if (recorded('/attendance/$id/records') case final Object r) return DemoJson.from(r as Map);
    final sheet = _rows(recorded('/courses/$cid/attendance')).where((x) => x['id'] == id).firstOrNull;
    final opened = (sheet?['opened_at'] as num?)?.toInt() ?? _t0;
    final rows = [
      for (final (i, s) in roster.indexed)
        {
          ..._who(s),
          'status': i >= 28 ? 'absent' : (i == 12 ? 'late' : (i == 20 ? 'leave' : 'on_time')),
          'leave_type': i == 20 ? 'sick' : null,
          'checked_in_at': i >= 28 || i == 20 ? null : opened + (i == 12 ? 4 * _min : i * 3000),
          'source': i >= 28 ? 'system' : 'student',
          'gps': null,
          'gps_flag': 'none',
          'rev': 0,
        },
    ];
    int n(String s) => rows.where((r) => r['status'] == s).length;
    return {
      'results': rows,
      'next_cursor': null,
      'phase': 'closed',
      'source': 'd1',
      'counts': {
        'on_time': n('on_time'),
        'late': n('late'),
        'leave': n('leave'),
        'absent': n('absent'),
        'out_of_range': 0,
        'roster': rows.length,
      },
    };
  }

  DemoJson _myResponse(String id) {
    final uid = _person(0)['user_id'];
    final Iterable<DemoJson> rows;
    if (id == DemoBackend.examId) {
      rows = _rows(recorded('/activities/$id/responses?user=$uid'));
    } else {
      rows = _answers(_activity(id) ?? const {}).where((r) => r['user_id'] == uid);
    }
    return {
      'source': 'd1',
      'phase': _activity(id)?['status'],
      'run_no': 1,
      'answer_mode': 'individual',
      'results': [
        for (final r in rows) {...r, 'submitted_by_me': true},
      ],
    };
  }

  DemoJson _home() {
    final h = DemoJson.from(recorded('/me/home')! as Map);
    // Today's classes of the running courses, in Taipei.
    final time = now();
    final weekday = DateTime.fromMillisecondsSinceEpoch(time + _taipei, isUtc: true).weekday;
    final today = [
      for (final c in courses.values)
        if (c['archived_at'] == null && ((c['starts_at'] as num?) ?? 0) <= time && time < ((c['ends_at'] as num?) ?? double.infinity))
          for (final m in _rows(c, 'meetings'))
            if (m['weekday'] == weekday) {...m, 'course_id': c['id'], 'course_title': c['title'], 'meeting_id': m['id']},
      for (final e in _entries)
        if (e['weekday'] == weekday) {...e, 'kind': 'personal', 'course_id': '', 'course_title': e['title'], 'meeting_id': null},
    ]..sort((a, b) => '${a['start_time']}'.compareTo('${b['start_time']}'));
    return {
      ...h,
      'server_now': time,
      'today': today,
      if (student)
        'todo': [
          for (final a in _rows(_assignments()))
            if (a['my_submission'] == null)
              {
                'kind': 'submit',
                'course_id': cid,
                'course_title': courses[cid]!['title'],
                'assignment_id': a['id'],
                'title': a['title'],
                'due_at': a['due_at'],
              },
        ],
      'friend_requests': _incoming.length,
      'has_unread': _notifications.any((n) => n['read_at'] == null),
      'live_ticket': ticket,
      'study': {
        'review': {'due_count': _review.length, 'scheduled_count': _review.length, 'learned_count': 5, 'next_due_at': null},
        'exam': null,
      },
    };
  }

  DemoJson _friendsState() => {
    'friends': [..._friends],
    'incoming': [..._incoming],
    'outgoing': [..._outgoing],
    'incoming_count': _incoming.length,
  };

  DemoJson _friend4() => {
    'user_id': 'demo-friend-4',
    'display_name': t('示範好友四', 'Demo friend four'),
    'username': 'demo.friend4',
    'timetable_visible': true,
  };

  void _advanceFriend4() {
    final f4 = _outgoing.where((x) => x['username'] == 'demo.friend4').firstOrNull;
    if (f4 == null) return;
    _outgoing.remove(f4);
    if (_friends.every((x) => x['user_id'] != f4['user_id'])) _friends.add(f4);
  }

  DemoJson _alertSettingsOf(String courseId) => _alertSettings[courseId] ??= {'enabled': true, 'department': null, 'rev': 0};

  DemoJson _schemeOf(String courseId) => _schemes[courseId] ??= {
    'weights': {'attendance': 20, 'answer_rate': 10, 'correct_rate': 10, 'exam': 30, 'homework': 30, 'peer': 0},
    'attendance': {'late_credit': 50, 'leave_credit': null},
    'visible_to_students': true,
    'rev': 1,
  };

  DemoJson _badgesOf(String courseId) {
    final unread = _announcements.where((a) => a['course_id'] == courseId && a['is_read'] != true).length;
    final expiring = studentsOf(courseId).where((m) => m['activated'] == false && m['invite_expires_at'] != null).length;
    return {'announcements': unread, 'assignments': null, 'discussions': _discussionsNew[courseId] ?? 0, 'invites_expiring': expiring};
  }

  DemoJson _friendWeek(DemoJson f) => {
    'display_name': f['display_name'],
    'periods': _periods,
    'courses': [
      {
        ..._summary(courses[otherId]!),
        'id': 'demo-friend-course',
        'title': t('統計學', 'Statistics'),
        'owner_name': null,
        'meetings': [
          _meeting('demo-f1', 2, 2, 3, t('理學大樓 101', 'Science Bldg 101')),
          _meeting('demo-f2', 5, 0, 1, t('理學大樓 101', 'Science Bldg 101')),
        ],
      },
    ],
    'entries': <Object>[],
  };

  List<DemoJson> _tas({String? level}) => [
    {
      'user_id': 'demo-ta',
      'email': 'ta@unicou.test',
      'display_name': t('示範助教', 'Demo assistant'),
      'global_role': 'ta',
      'activated': true,
      'added_at': _t0 - 30 * _day,
      'level': ?level,
    },
  ];

  DemoJson _freeze() => {
    'frozen': _frozen ? {'frozen_at': now(), 'student_count': roster.length, 'frozen_by_name': me['display_name']} : null,
    'history': <Object>[],
  };

  DemoJson _thread(String courseId, String uid) {
    final s =
        studentsOf(courseId).where((x) => x['user_id'] == uid).firstOrNull ??
        roster.where((x) => x['user_id'] == uid).firstOrNull ??
        _person(0);
    return {'id': uid, 'display_name': s['display_name'], 'student_no': s['student_no'], 'seat_no': s['seat_no']};
  }

  List<DemoJson> _components(String courseId) => [
    for (final e in (_schemeOf(courseId)['weights'] as Map).entries)
      if ((e.value as num) > 0) {'key': e.key, 'weight': e.value, 'available': true},
  ];

  /// Shares (0–1) of each component; the total is out of 100.
  Map<String, Object?> _scores(int i) => {
    'attendance': i >= 28 ? 0.6 : 1.0,
    'answer_rate': (95 - i % 5 * 4) / 100,
    'correct_rate': (90 - i % 7 * 5) / 100,
    'exam': (92 - i % 6 * 6) / 100,
    'homework': (88 - i % 4 * 5) / 100,
    'peer': null,
  };

  double _total(String courseId, int i) {
    final s = _scores(i);
    var sum = 0.0;
    var weight = 0.0;
    for (final e in (_schemeOf(courseId)['weights'] as Map).entries) {
      final v = s[e.key] as num?;
      if (v == null) continue;
      sum += v * (e.value as num);
      weight += e.value as num;
    }
    return weight == 0 ? 0 : (sum / weight * 1000).round() / 10;
  }

  DemoJson _calibration() => {
    'answered': 60,
    'available': true,
    'status': 'ok',
    'levels': [
      for (final (l, keyed, right) in [('sure', 32, 27), ('unsure', 20, 12), ('guess', 8, 2)])
        {'level': l, 'keyed': keyed, 'correct': right},
    ],
    'overconfident': <Object>[],
    'reviews': <Object>[],
  };

  DemoJson _export(String kind) => {
    'id': 'demo-export',
    'kind': kind,
    'format': 'csv',
    'status': 'done',
    'created_at': _t0 - _hour,
    'file_name': 'demo-export.csv',
    'row_count': roster.length,
    'error_code': null,
    'finished_at': _t0 - _hour + 3000,
    'expires_at': _t0 + 6 * _day,
    'params': <String, Object>{},
  };

  String _attendanceCsv() => [
    t('學號,姓名,準時,遲到,缺席,請假', 'Student no.,Name,On time,Late,Absent,Leave'),
    for (final r in _rows(recorded('/courses/$cid/attendance/summary')))
      '${r['student_no']},${r['display_name']},${r['on_time']},${r['late']},${r['absent']},${r['leave']}',
  ].join('\r\n');
}
