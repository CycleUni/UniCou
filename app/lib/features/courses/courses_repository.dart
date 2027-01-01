import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, ChangeNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../core/auth/account_provider.dart';
import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/interceptors/idempotency.dart';
import '../../core/network/providers.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/storage/page_cache.dart';
import '../../core/time/clock.dart';
import '../../core/time/course_zone.dart';
import '../activities/activity_models.dart';
import '../periods/period_models.dart';
import 'course_badges.dart';
import 'course_copy.dart';
import 'course_models.dart';
import 'course_terms.dart';

/// The rows of a `GET /courses` answer, or of the copy kept of one.
List<CourseSummary> coursesFromJson(Map<String, dynamic>? body) => [
  for (final r in (body?['results'] as List<dynamic>? ?? const [])) CourseSummary.fromJson(Map<String, dynamic>.from(r as Map)),
];

class CoursesRepository {
  CoursesRepository(this._api, [this._clock = DateTime.now]);
  final ApiClient _api;
  final DateTime Function() _clock;

  List<Map<String, dynamic>> _results(Map<String, dynamic>? body) => [
    for (final r in (body?['results'] as List<dynamic>? ?? const [])) Map<String, dynamic>.from(r as Map),
  ];

  /// Active courses only (the server's default), which also feed the timetable. [onAnswer] gets the answer as it was sent, once
  /// it is known to be readable.
  Future<List<CourseSummary>> list({void Function(Map<String, dynamic> json)? onAnswer}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses');
    final list = coursesFromJson(res.data);
    if (res.data case final json?) onAnswer?.call(json);
    return list;
  });

  /// Archived courses, newest archived first (no pagination).
  Future<List<CourseSummary>> listArchived() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses', queryParameters: {'archived': 'true'});
    return coursesFromJson(res.data);
  });

  /// [open]: the course page is opening, so its tab counts, a socket ticket and a student's exams of today come along (one
  /// request, not five). [onAnswer]: the answer as it came, once it was read as a course.
  Future<CourseDetail> get(String cid, {bool open = false, void Function(Map<String, dynamic> json)? onAnswer}) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/courses/$cid',
      queryParameters: open ? {'open': 'true', 'exams_since': startOfToday()} : null,
    );
    final course = CourseDetail.fromJson(res.data!, receivedAt: _clock().millisecondsSinceEpoch);
    onAnswer?.call(res.data!);
    return course;
  });

  /// SDD §22.62: the preset term calendars and the one a new course starts in.
  Future<TermChoices> termChoices() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/terms');
    return TermChoices.fromJson(res.data!);
  });

  /// [region]/[dates] null = the server's default (the teacher's calendar and its current term).
  /// [idempotencyKey]: the form's key (D30), reused on a manual retry so it cannot create twice.
  Future<CourseDetail> create({required String title, String? region, CourseDates? dates, String? description, String? idempotencyKey}) =>
      apiCall(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(
          '/courses',
          data: {
            'title': title,
            'region': ?region,
            ...?dates?.toBody(),
            if (description != null && description.isNotEmpty) 'description': description,
          },
          options: idempotentCreateOptions(idempotencyKey),
        );
        return CourseDetail.fromJson(res.data!);
      });

  /// SDD §22.44: the teacher's sample course, made if there is none.
  Future<CourseDetail> createSample() => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/sample');
    return CourseDetail.fromJson(res.data!);
  });

  /// One-tap removal of a sample course nobody else has joined.
  Future<void> deleteSample(String cid) => apiCall(() async {
    await _api.dio.delete<void>('/courses/$cid/sample');
  });

  /// PATCH with the `rev` that was loaded; a concurrent edit answers 409 `common.errConflict`.
  Future<CourseDetail> update(
    String cid, {
    required int rev,
    required String title,
    String? region,
    Map<String, Object?> dates = const {},
    String? description,
  }) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>(
      '/courses/$cid',
      data: {
        'rev': rev,
        'title': title,
        // SDD §22.62: only a move to other dates or another calendar is sent; the course's own stay as they are.
        'region': ?region,
        ...dates,
        'description': (description == null || description.isEmpty) ? null : description,
      },
    );
    return CourseDetail.fromJson(res.data!);
  });

  /// T-CRS-06 / T-CRS-08: the two switches, guarded by `rev` like the details.
  Future<CourseDetail> updateSwitches(String cid, {required int rev, bool? visibleToStudents, bool? studentHistoryEnabled}) =>
      apiCall(() async {
        final res = await _api.dio.patch<Map<String, dynamic>>(
          '/courses/$cid',
          data: {'rev': rev, 'visible_to_students': ?visibleToStudents, 'student_history_enabled': ?studentHistoryEnabled},
        );
        return CourseDetail.fromJson(res.data!);
      });

  /// Timetable (SDD §22.10): replaces every meeting of the course (staff); an empty list clears them.
  Future<CourseTimetable> replaceMeetings(String cid, List<CourseMeeting> meetings) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/courses/$cid/meetings',
      data: {
        'meetings': [for (final m in meetings) m.toJson()],
      },
    );
    return CourseTimetable.fromJson(res.data);
  });

  /// The course's own period table (staff). Without [meetings] every existing meeting must fit the new table
  /// (else 400 `fields.periods` = `courses.validation.periodsMeetingOutOfRange`); with them they replace the
  /// meetings in the same write, checked against the new table.
  Future<CourseTimetable> setPeriods(String cid, List<ClassPeriod> periods, {List<CourseMeeting>? meetings}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>(
      '/courses/$cid/periods',
      data: {
        'periods': [for (final p in periods) p.toJson()],
        if (meetings != null) 'meetings': [for (final m in meetings) m.toJson()],
      },
    );
    return CourseTimetable.fromJson(res.data);
  });

  /// Back to the school default (or built-in) table; refused like [setPeriods] when a meeting would not fit.
  Future<CourseTimetable> resetPeriods(String cid) => apiCall(() async {
    final res = await _api.dio.delete<Map<String, dynamic>>('/courses/$cid/periods');
    return CourseTimetable.fromJson(res.data);
  });

  /// T-CRS-05: owner only; needs a sign-in within the last 15 minutes (401 `auth.errRecentSignInRequired`).
  Future<void> delete(String cid) => apiCall(() => _api.dio.delete<void>('/courses/$cid'));

  /// Student only (SDD 22.12): leave the course; history is kept and the join code lets them back in.
  Future<void> leave(String cid) => apiCall(() => _api.dio.post<void>('/courses/$cid/leave', data: const <String, Object?>{}));

  /// Owner only, idempotent: the course becomes read-only and leaves the lists, Home and the timetable.
  Future<CourseDetail> archive(String cid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/archive', data: const <String, Object?>{});
    return CourseDetail.fromJson(res.data!);
  });

  /// Owner only, idempotent: back to an active course.
  Future<CourseDetail> unarchive(String cid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/unarchive', data: const <String, Object?>{});
    return CourseDetail.fromJson(res.data!);
  });

  /// SDD §22.34: copy the course into a new one (primary teacher). Resend with the same [key], title and [dates]
  /// until the step has a result: after a 202, and after a timeout.
  Future<CourseCopyStep> copyCourse(String cid, {required String key, required String title, Map<String, Object?> dates = const {}}) =>
      apiCall(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(
          '/courses/$cid/copy',
          data: {'title': title, ...dates},
          // One request copies up to 100 files / 200 MB: longer than the usual 20 s.
          options: Options(extra: {idempotencyKey: key}, receiveTimeout: const Duration(seconds: 90)),
        );
        return CourseCopyStep.fromJson(res.data!);
      });

  /// T-CRS-07: copies [activityIds] of [sourceCourseId] into [cid] as drafts; returns the new activity ids.
  Future<List<String>> copyActivities(String cid, {required String sourceCourseId, required List<String> activityIds, String? folderId}) =>
      apiCall(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(
          '/courses/$cid/copy-activities',
          data: {'source_course_id': sourceCourseId, 'activity_ids': activityIds, 'folder_id': folderId},
        );
        return [for (final r in _results(res.data)) r['id'] as String];
      });

  /// T-CRS-07 / T-EXAM-08 (SDD §22.31): the user's other staff courses of the same school that questions
  /// may be copied from (archived ones included).
  Future<List<QuestionSource>> questionSources(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/question-sources');
    return [for (final r in _results(res.data)) QuestionSource.fromJson(r)];
  });

  /// T-EXAM-08: a snapshot of the picked items of [sourceCourseId] as editor input (pictures already copied
  /// into [cid]); nothing is saved until the exam is.
  Future<List<ActivityItem>> pickQuestions(String cid, {required String sourceCourseId, required List<String> itemIds}) =>
      apiCall(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(
          '/courses/$cid/question-picks',
          data: {'source_course_id': sourceCourseId, 'item_ids': itemIds},
        );
        return [for (final i in res.data!['items'] as List<dynamic>) ActivityItem.fromJson(Map<String, dynamic>.from(i as Map))];
      });

  /// New code (also re-enables a disabled one).
  Future<String> resetJoinCode(String cid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/join-code');
    return res.data!['join_code'] as String;
  });

  Future<void> disableJoinCode(String cid) => apiCall(() => _api.dio.delete<void>('/courses/$cid/join-code'));

  /// S-CRS-01. Returns the course id (also when already a member). [studentNo] lets the server spot that the teacher
  /// already invited this student under their school address (`courses.errClaimInvitation`, SDD §22.37).
  Future<String> join(String code, {String? studentNo}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/join',
      data: {'code': code, if (studentNo != null && studentNo.isNotEmpty) 'student_no': studentNo},
    );
    return res.data!['course_id'] as String;
  });

  Future<List<Folder>> folders(String cid) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/courses/$cid/folders');
    return _results(res.data).map(Folder.fromJson).toList();
  });

  /// [idempotencyKey]: the panel's key (D30), reused on a manual retry so it cannot create twice.
  Future<Folder> createFolder(String cid, {required String name, int? sort, String? idempotencyKey}) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>(
      '/courses/$cid/folders',
      data: {'name': name, 'sort': ?sort},
      options: idempotentCreateOptions(idempotencyKey),
    );
    return Folder.fromJson(res.data!);
  });

  Future<Folder> updateFolder(String fid, {String? name, int? sort}) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>('/folders/$fid', data: {'name': ?name, 'sort': ?sort});
    return Folder.fromJson(res.data!);
  });

  Future<void> deleteFolder(String fid) => apiCall(() => _api.dio.delete<void>('/folders/$fid'));
}

final coursesRepositoryProvider = Provider<CoursesRepository>(
  (ref) => CoursesRepository(ref.watch(apiClientProvider), ref.watch(clockProvider)),
);

/// The course list `GET /me/home?courses=1` brings along while the list is not loaded yet, so the first page that shows it asks
/// for nothing. Used once: whatever reloads the list afterwards asks for it.
class BroughtCourses {
  (String, Future<List<CourseSummary>?>)? _coming;

  /// Home puts the list in place itself, before any page wants it.
  bool _placing = false;

  /// Home asked for it; null in the end = it did not come (an older server, a failed read).
  void expect(String userId, Future<List<CourseSummary>?> list) => _coming = (userId, list);

  Future<List<CourseSummary>?>? _take(String userId) {
    final coming = _coming;
    _coming = null;
    return coming?.$1 == userId ? coming!.$2 : null;
  }

  /// Loads the list from what came: from here on it is a loaded list, which every change of a course drops.
  void place(Ref ref) {
    _placing = true;
    try {
      ref.read(coursesProvider);
    } finally {
      _placing = false;
    }
  }
}

final broughtCoursesProvider = Provider<BroughtCourses>((ref) => BroughtCourses());

/// A brought list first looked at later than this shows at once and is read again.
const broughtCoursesMaxAge = Duration(minutes: 1);

/// How old the course list must be before showing it again after app resume or Home socket reconnect re-reads it.
const coursesRefreshMaxAge = Duration(minutes: 1);

/// Tracks when the course list was last read and whether the app resumed or the Home socket reconnected since.
/// Makes no request itself: [CourseListPage] consumes the flag only when it is actually on screen, so covered
/// pages and other tabs never fetch unseen.
class CoursesFreshness extends ChangeNotifier {
  CoursesFreshness(this._clock) {
    _lifecycle = AppLifecycleListener(onResume: markSignal);
  }

  final DateTime Function() _clock;
  late final AppLifecycleListener _lifecycle;
  DateTime? _lastReadAt;
  bool _signalPending = false;

  void recordRead(DateTime at) {
    _lastReadAt = at;
    _signalPending = false;
  }

  void clearSignal() => _signalPending = false;

  void markSignal() {
    if (_lastReadAt == null) return;
    _signalPending = true;
    notifyListeners();
  }

  /// Consumes any pending resume / reconnect signal while the list is on screen; returns true when the last read
  /// is older than [coursesRefreshMaxAge] and should be read again.
  bool consumeStale() {
    if (!_signalPending) return false;
    _signalPending = false;
    final last = _lastReadAt;
    return last != null && _clock().difference(last) > coursesRefreshMaxAge;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }
}

final coursesFreshnessProvider = Provider<CoursesFreshness>((ref) {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  final freshness = CoursesFreshness(ref.watch(clockProvider));
  ref.onDispose(freshness.dispose);
  return freshness;
});

/// The course list as last read, for pages that only want a detail of it (which region a course is in): watching this asks for
/// nothing and does not count as looking at the list. Null until something has read it.
final knownCoursesProvider = NotifierProvider<KnownCourses, List<CourseSummary>?>(KnownCourses.new);

class KnownCourses extends Notifier<List<CourseSummary>?> {
  @override
  List<CourseSummary>? build() {
    ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    return null;
  }

  void read(List<CourseSummary> list) => state = list;
}

/// My courses; refetched when the signed-in account changes (another account's list is never reused).
final coursesProvider = AccountFutureProvider<List<CourseSummary>>((ref) async {
  final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  // Signed out (or the session not yet restored): nothing to ask for; asking would only end in a 401.
  if (userId == null) return const <CourseSummary>[];
  final repo = ref.watch(coursesRepositoryProvider);
  final clock = ref.read(clockProvider);
  final freshness = ref.read(coursesFreshnessProvider);
  final brought = ref.read(broughtCoursesProvider);
  final cache = ref.read(pageCacheProvider);
  // For the next start (`shownCoursesProvider`). A list that comes with Home is kept by Home. Not for a read that a newer one overtook.
  void keep(Map<String, dynamic> json) {
    if (ref.mounted) unawaited(cache.write(userId, CacheEntry.courses, json));
  }

  final coming = brought._take(userId);
  if (coming == null) {
    final at = clock();
    final list = await repo.list(onAnswer: keep);
    if (ref.mounted) {
      freshness.recordRead(at);
      ref.read(knownCoursesProvider.notifier).read(list);
    }
    return list;
  }
  var seen = !brought._placing;
  final at = clock();
  if (!seen) {
    ref.onAddListener(() {
      if (seen || brought._placing) return;
      seen = true;
      if (clock().difference(at) < broughtCoursesMaxAge) return;
      freshness.clearSignal();
      scheduleMicrotask(() {
        if (ref.mounted) ref.invalidateSelf();
      });
    });
  }
  final list = await coming;
  if (list == null && !seen && ref.mounted) {
    // It did not come and nobody has looked yet: the first page that does asks for it.
    ref.invalidateSelf();
    throw StateError('no course list came with Home');
  }
  if (list != null) {
    if (ref.mounted) {
      freshness.recordRead(at);
      ref.read(knownCoursesProvider.notifier).read(list);
    }
    return list;
  }
  final readAt = clock();
  final fetched = await repo.list(onAnswer: keep);
  if (ref.mounted) {
    freshness.recordRead(readAt);
    ref.read(knownCoursesProvider.notifier).read(fetched);
  }
  return fetched;
}, retry: noRetry);

/// Whether a course this account takes is marked "student". Being a student is the usual case and goes unsaid; it is told
/// apart only for a teacher account that has opened a course of its own (the sample does not count). The list is asked for
/// only for such an account, and only while nothing has read it yet.
final marksStudentRoleProvider = Provider.autoDispose<bool>((ref) {
  if (!ref.watch(authStateProvider.select((a) => a is SignedIn && a.canCreateCourses))) return false;
  final courses = ref.watch(knownCoursesProvider) ?? ref.watch(coursesProvider).value;
  return courses?.any((c) => c.role == CourseRole.owner && !c.isSample) ?? false;
});

/// Archived ones, asked for by the archive page and a past term of the timetable; per account like [coursesProvider].
final archivedCoursesProvider = AccountFutureProvider<List<CourseSummary>>((ref) {
  final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  if (userId == null) return const <CourseSummary>[];
  return ref.watch(coursesRepositoryProvider).listArchived();
}, retry: noRetry);

/// Local midnight (epoch ms): "today" as the student sees it.
int startOfToday() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day).millisecondsSinceEpoch;
}

/// When each course was last read, for a return to the App while it is open (the course frame). Per person, and kept: signing out
/// and in again as the same one does not read [courseProvider] again, so what is recorded here must stay.
final courseFreshnessProvider = Provider.family<PageFreshness<CourseDetail>, (String?, String)>((ref, _) => PageFreshness());

/// One course. Its first read, as the course page opens (no tab counts read yet), brings the counts and a socket
/// ticket along; a reload while the page is open (after an edit) is the detail alone.
final courseProvider = AccountFutureProvider.family<CourseDetail, String>((ref, cid) {
  // Read again for another account: the role, the socket ticket and a student's own exam times are the person's. Until that answers
  // there is no `value` ([AccountFutureProvider]). Signing out alone asks for nothing.
  final auth = ref.read(authStateProvider);
  final me = auth is SignedIn ? auth.userId : null;
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : me));
  final repo = ref.watch(coursesRepositoryProvider);
  // ignore: deprecated_member_use
  final open = !ref.exists(courseBadgesProvider(cid));
  final cache = ref.read(pageCacheProvider);
  final forgotten = ref.read(_forgottenProvider);
  final before = forgotten[(me, cid)];
  // For the next start (`shownCourseProvider`). Not for a read that a newer one overtook, nor for one asked before this person was
  // out of the course.
  void keep(Map<String, dynamic> json) {
    if (me != null && ref.mounted && forgotten[(me, cid)] == before) unawaited(cache.write(me, CacheEntry.course(cid), json));
  }

  // Removed from the course, or it is gone.
  bool refused(Object e) => e is AppError && (e.status == 403 || e.status == 404);
  return ref
      .read(courseFreshnessProvider((me, cid)))
      .read(
        ref,
        ref.read(clockProvider)(),
        () => ref.read(hintLedgerProvider((cid, 'course'))).during(() async {
          try {
            return await repo.get(cid, open: open, onAnswer: keep);
          } on AppError catch (e) {
            // Nothing of it stays on this device.
            if (refused(e) && me != null && ref.mounted) unawaited(cache.remove(me, CacheEntry.course(cid)));
            rethrow;
          }
        }),
        // A refusal is about the page itself and shows.
        keeps: (e) => !refused(e),
      );
}, retry: noRetry);

/// The signed-in person is no longer in [cid] (left, removed, deleted): its copy goes without waiting for a refused read. [read]:
/// of a ref or a container.
void forgetSavedCourse(T Function<T>(ProviderListenable<T> provider) read, String cid) {
  final auth = read(authStateProvider);
  if (auth is! SignedIn) return;
  read(_forgottenProvider).update((auth.userId, cid), (n) => n + 1, ifAbsent: () => 1);
  unawaited(read(pageCacheProvider).remove(auth.userId, CacheEntry.course(cid)));
}

/// How often [forgetSavedCourse] ran, per user and course: an answer on its way from before does not bring the copy back, while a
/// read after joining again is kept.
final _forgottenProvider = Provider<Map<(String?, String), int>>((ref) => {});

/// The clock of a course (its region's); Taiwan's until the course is read, or when it cannot be.
final courseZoneProvider = Provider.family<CourseZone, String>(
  (ref, cid) => CourseZone.of(ref.watch(courseProvider(cid).select((c) => c.value?.region))),
);

/// The opened course is archived (read-only): staff create/open actions hide. False until it has loaded.
final courseArchivedProvider = Provider.family<bool, String>(
  (ref, cid) => ref.watch(courseProvider(cid).select((c) => c.value?.isArchived ?? false)),
);

/// A course questions may be copied from (T-CRS-07, T-EXAM-08).
class QuestionSource {
  const QuestionSource({required this.id, required this.title, this.semester, this.archived = false});

  factory QuestionSource.fromJson(Map<String, dynamic> j) => QuestionSource(
    id: j['id'] as String,
    title: j['title'] as String? ?? '',
    semester: j['semester'] as String?,
    archived: j['archived'] == true,
  );

  final String id;
  final String title;
  final String? semester;
  final bool archived;
}

final foldersProvider = AccountFutureProvider.family<List<Folder>, String>((ref, cid) {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  final repo = ref.watch(coursesRepositoryProvider);
  return ref.read(hintLedgerProvider((cid, 'folders'))).during(() => repo.folders(cid));
}, retry: noRetry);

/// T-CRS-07 / T-EXAM-08: courses the user may copy questions from into [cid] (same school, staff there).
final questionSourcesProvider = FutureProvider.autoDispose.family<List<QuestionSource>, String>(
  (ref, cid) => ref.watch(coursesRepositoryProvider).questionSources(cid),
  retry: noRetry,
);
