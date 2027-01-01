import '../../core/realtime/live_ticket.dart';
import '../courses/course_models.dart';

int? _intOrNull(Object? v) => v is num ? v.toInt() : null;

/// `GET /me/home` live row: an open attendance sheet or activity in one of my courses.
class HomeLive {
  const HomeLive({
    required this.courseId,
    required this.courseTitle,
    required this.kind,
    required this.id,
    required this.title,
    required this.role,
    this.activityKind,
    this.openedAt,
    this.endsAt,
    this.done = false,
  });

  factory HomeLive.fromJson(Map<String, dynamic> j) => HomeLive(
    courseId: j['course_id'] as String,
    courseTitle: j['course_title'] as String? ?? '',
    kind: j['kind'] as String,
    id: j['id'] as String,
    title: j['title'] as String? ?? '',
    activityKind: j['activity_kind'] as String?,
    openedAt: _intOrNull(j['opened_at']),
    endsAt: _intOrNull(j['ends_at']),
    role: courseRoleFromWire(j['role'] as String?),
    done: j['done'] as bool? ?? false,
  );

  final String courseId;
  final String courseTitle;

  /// `attendance` or `activity`.
  final String kind;
  final String id;
  final String title;

  /// question, quick, set, exam, peer; null for attendance.
  final String? activityKind;
  final int? openedAt;

  /// Server ms; null = no timer.
  final int? endsAt;
  final CourseRole role;

  /// Students: already checked in / answered.
  final bool done;

  bool get isAttendance => kind == 'attendance';

  HomeLive copyWith({bool? done}) => HomeLive(
    courseId: courseId,
    courseTitle: courseTitle,
    kind: kind,
    id: id,
    title: title,
    role: role,
    activityKind: activityKind,
    openedAt: openedAt,
    endsAt: endsAt,
    done: done ?? this.done,
  );
}

/// `GET /me/home` today row: one of today's meetings (Asia/Taipei; on the device's clock once homeOnOwnClock made it).
class HomeToday {
  const HomeToday({
    required this.courseId,
    required this.courseTitle,
    required this.meetingId,
    required this.startTime,
    required this.endTime,
    this.periodFrom = 0,
    this.periodTo = 0,
    this.fromLabel = '',
    this.toLabel = '',
    this.location,
    this.personal = false,
    this.moved = false,
  });

  factory HomeToday.fromJson(Map<String, dynamic> j) => HomeToday(
    courseId: j['course_id'] as String,
    courseTitle: j['course_title'] as String? ?? '',
    meetingId: j['meeting_id'] as String? ?? '',
    startTime: j['start_time'] as String,
    endTime: j['end_time'] as String,
    periodFrom: _intOrNull(j['period_from']) ?? 0,
    periodTo: _intOrNull(j['period_to']) ?? 0,
    fromLabel: j['from_label'] as String? ?? '',
    toLabel: j['to_label'] as String? ?? '',
    location: j['location'] as String?,
    personal: j['kind'] == 'personal',
  );

  final String courseId;
  final String courseTitle;
  final String meetingId;

  /// A class the user added to their own timetable (no course to open; [courseTitle] is its name).
  final bool personal;

  /// The course is on another clock: its periods do not say when this is here.
  final bool moved;

  /// `HH:MM`.
  final String startTime;
  final String endTime;

  /// Class periods of the course's table (0-based, inclusive) and their labels.
  final int periodFrom;
  final int periodTo;
  final String fromLabel;
  final String toLabel;
  final String? location;
}

/// `GET /me/home` todo row: `submit` (student) or `review` (staff).
class HomeTodo {
  const HomeTodo({
    required this.kind,
    required this.courseId,
    required this.courseTitle,
    required this.assignmentId,
    required this.title,
    this.dueAt,
    this.submittedCount = 0,
    this.rosterCount = 0,
  });

  factory HomeTodo.fromJson(Map<String, dynamic> j) => HomeTodo(
    kind: j['kind'] as String,
    courseId: j['course_id'] as String,
    courseTitle: j['course_title'] as String? ?? '',
    assignmentId: j['assignment_id'] as String,
    title: j['title'] as String? ?? '',
    dueAt: _intOrNull(j['due_at']),
    submittedCount: _intOrNull(j['submitted_count']) ?? 0,
    rosterCount: _intOrNull(j['roster_count']) ?? 0,
  );

  final String kind;
  final String courseId;
  final String courseTitle;
  final String assignmentId;
  final String title;
  final int? dueAt;
  final int submittedCount;
  final int rosterCount;

  bool get isReview => kind == 'review';

  /// The same row with a new due date (and title).
  HomeTodo withDue(int? dueAt, String newTitle) => HomeTodo(
    kind: kind,
    courseId: courseId,
    courseTitle: courseTitle,
    assignmentId: assignmentId,
    title: newTitle.isEmpty ? title : newTitle,
    dueAt: dueAt,
    submittedCount: submittedCount,
    rosterCount: rosterCount,
  );
}

/// `GET /me/home` announcement row.
class HomeAnnouncement {
  const HomeAnnouncement({
    required this.courseId,
    required this.courseTitle,
    required this.id,
    required this.title,
    required this.publishedAt,
    required this.isRead,
  });

  factory HomeAnnouncement.fromJson(Map<String, dynamic> j) => HomeAnnouncement(
    courseId: j['course_id'] as String,
    courseTitle: j['course_title'] as String? ?? '',
    id: j['id'] as String,
    title: j['title'] as String? ?? '',
    publishedAt: _intOrNull(j['published_at']) ?? 0,
    isRead: j['is_read'] as bool? ?? true,
  );

  final String courseId;
  final String courseTitle;
  final String id;
  final String title;
  final int publishedAt;
  final bool isRead;
}

/// `GET /me/home` (SDD §22.10).
/// The study card of Home (`study` of `GET /me/home`): reviews due and the nearest exam, so the card asks for nothing itself.
class HomeStudy {
  const HomeStudy({this.due = 0, this.hasReviews = false, this.examTitle, this.examDaysLeft = 0});

  factory HomeStudy.fromJson(Object? j) {
    if (j is! Map) return const HomeStudy();
    final review = j['review'] is Map ? Map<String, dynamic>.from(j['review'] as Map) : const <String, dynamic>{};
    final exam = j['exam'] is Map ? Map<String, dynamic>.from(j['exam'] as Map) : null;
    final due = _intOrNull(review['due_count']) ?? 0;
    return HomeStudy(
      due: due,
      hasReviews: due > 0 || (_intOrNull(review['scheduled_count']) ?? 0) > 0 || (_intOrNull(review['learned_count']) ?? 0) > 0,
      examTitle: exam?['title'] as String?,
      examDaysLeft: _intOrNull(exam?['days_left']) ?? 0,
    );
  }

  final int due;

  /// Anything in the review book at all (due, scheduled or learned).
  final bool hasReviews;
  final String? examTitle;
  final int examDaysLeft;
}

class HomeSummary {
  const HomeSummary({
    required this.serverNow,
    this.offsetMs = 0,
    this.live = const [],
    this.today = const [],
    this.todo = const [],
    this.announcements = const [],
    this.unreadCount = 0,
    this.courseUnread = const {},
    this.friendRequests = 0,
    this.hasUnread,
    this.liveTicket,
    this.study = const HomeStudy(),
    this.courses,
    this.todayKnown = true,
  });

  /// [receivedAt] = local ms when the answer arrived; the difference to `server_now` drives countdowns.
  factory HomeSummary.fromJson(Map<String, dynamic> j, {required int receivedAt}) {
    List<T> list<T>(String key, T Function(Map<String, dynamic>) f) => [
      for (final r in (j[key] as List<dynamic>? ?? const [])) f(Map<String, dynamic>.from(r as Map)),
    ];
    final serverNow = _intOrNull(j['server_now']) ?? receivedAt;
    return HomeSummary(
      serverNow: serverNow,
      offsetMs: serverNow - receivedAt,
      live: list('live', HomeLive.fromJson),
      today: list('today', HomeToday.fromJson),
      todo: list('todo', HomeTodo.fromJson),
      announcements: list('announcements', HomeAnnouncement.fromJson),
      unreadCount: _intOrNull(j['unread_count']) ?? 0,
      courseUnread: {
        if (j['course_unread'] is Map)
          for (final e in (j['course_unread'] as Map).entries)
            if (e.key is String && e.value is num) e.key as String: (e.value as num).toInt(),
      },
      friendRequests: _intOrNull(j['friend_requests']) ?? 0,
      // Top-level `has_unread`: the bell's dot, so Home needs no unread-count request of its own.
      // Null when the field is absent (an older backend): the dot keeps its local state then.
      hasUnread: j['has_unread'] is bool ? j['has_unread'] as bool : null,
      liveTicket: LiveTicket.of(j, 'live_ticket', receivedAt: receivedAt),
      study: HomeStudy.fromJson(j['study']),
      courses: j['courses'] is Map
          ? [for (final c in (j['courses'] as Map)['results'] as List<dynamic>) CourseSummary.fromJson(Map<String, dynamic>.from(c as Map))]
          : null,
    );
  }

  /// Home after a live nudge changed one row: [upsert] replaces or adds it, [removeId] drops it; newest open first,
  /// the order `GET /me/home` answers in.
  HomeSummary withLive({HomeLive? upsert, String? removeId}) {
    final id = upsert?.id ?? removeId;
    var row = upsert;
    if (row != null && !row.done && !row.role.isStaff) {
      final existing = live.where((l) => l.id == row!.id && l.kind == row.kind).firstOrNull;
      if (existing != null && existing.done && existing.openedAt == row.openedAt) row = row.copyWith(done: true);
    }
    final next = [...live.where((l) => l.id != id), ?row]
      ..sort((a, b) {
        final byOpened = (b.openedAt ?? 0).compareTo(a.openedAt ?? 0);
        return byOpened != 0 ? byOpened : b.id.compareTo(a.id);
      });
    return HomeSummary(
      serverNow: serverNow,
      offsetMs: offsetMs,
      live: next,
      today: today,
      todo: todo,
      announcements: announcements,
      unreadCount: unreadCount,
      courseUnread: courseUnread,
      friendRequests: friendRequests,
      hasUnread: hasUnread,
      liveTicket: liveTicket,
      study: study,
    );
  }

  /// Marks one open attendance sheet or activity as done for this student (no request). Returns `this` when nothing changed.
  HomeSummary withLiveDone({required String kind, required String id}) {
    var changed = false;
    final next = [
      for (final l in live)
        if (l.kind == kind && l.id == id && !l.role.isStaff && !l.done)
          () {
            changed = true;
            return l.copyWith(done: true);
          }()
        else
          l,
    ];
    if (!changed) return this;
    return HomeSummary(
      serverNow: serverNow,
      offsetMs: offsetMs,
      live: next,
      today: today,
      todo: todo,
      announcements: announcements,
      unreadCount: unreadCount,
      courseUnread: courseUnread,
      friendRequests: friendRequests,
      hasUnread: hasUnread,
      liveTicket: liveTicket,
      study: study,
    );
  }

  /// The same summary with some lists replaced (a live hint applied in place).
  HomeSummary copyWith({
    List<HomeToday>? today,
    List<HomeTodo>? todo,
    List<HomeAnnouncement>? announcements,
    int? unreadCount,
    bool? todayKnown,
  }) => HomeSummary(
    serverNow: serverNow,
    offsetMs: offsetMs,
    live: live,
    today: today ?? this.today,
    todo: todo ?? this.todo,
    announcements: announcements ?? this.announcements,
    unreadCount: unreadCount ?? this.unreadCount,
    courseUnread: courseUnread,
    friendRequests: friendRequests,
    hasUnread: hasUnread,
    liveTicket: liveTicket,
    study: study,
    todayKnown: todayKnown ?? this.todayKnown,
  );

  final HomeStudy study;

  /// Whether [today] is all of today's classes. False only for a copy on a device without the whole timetable: an empty list then
  /// does not say there are none, and no count is given.
  final bool todayKnown;
  final int serverNow;

  /// server − local clock (ms), C-SYS-03.
  final int offsetMs;
  final List<HomeLive> live;
  final List<HomeToday> today;
  final List<HomeTodo> todo;
  final List<HomeAnnouncement> announcements;
  final int unreadCount;

  /// Unread announcements per course (only courses that have some): the course list's badges start from it.
  final Map<String, int> courseUnread;

  /// Incoming friend requests (the Friends badge), so the shell needs no `GET /me/friends` of its own.
  final int friendRequests;

  /// Whether any notification is unread (`has_unread`): the bell's dot starts from it, so opening
  /// Home asks for no unread count of its own. Null = the answer carried no such field.
  final bool? hasUnread;

  /// A Home socket ticket handed out with the summary: the first connect needs no `POST /me/live/ticket`.
  final LiveTicket? liveTicket;

  /// The course list, brought along when it was asked for (`courses=1`); null from an older server and once Home changed.
  final List<CourseSummary>? courses;
}
