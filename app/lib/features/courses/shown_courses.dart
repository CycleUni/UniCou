import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/storage/page_cache.dart';
import '../../shared/widgets/saved_copy.dart';
import 'course_models.dart';
import 'courses_repository.dart';

/// The course list as the course list page draws it: [coursesProvider]'s, else the copy. A copy without courses counts as none:
/// it would say "no courses yet" to someone who may have joined one elsewhere.
final shownCoursesProvider = Provider.autoDispose<Shown<List<CourseSummary>>>((ref) {
  final shown = ref.watch(shownTimetableCoursesProvider);
  if (shown.savedAt == null || shown.value.requireValue.isNotEmpty) return shown;
  return (value: ref.watch(coursesProvider), savedAt: null, offline: false);
});

/// The same for the timetable, which has hand-added classes too: a copy without courses is one, and the page decides what an
/// empty week says.
final shownTimetableCoursesProvider = Provider.autoDispose<Shown<List<CourseSummary>>>(
  (ref) => shownOf(ref.watch(coursesProvider), _copy(ref), coursesFromJson),
);

/// The courses for a page that only wants a detail of them, like [knownCoursesProvider], and like it asking for nothing: as last
/// read (`savedAt` null), else the copy, else null.
final shownKnownCoursesProvider = Provider.autoDispose<({List<CourseSummary> courses, DateTime? savedAt})?>((ref) {
  final known = ref.watch(knownCoursesProvider);
  if (known != null) return (courses: known, savedAt: null);
  final copy = _copy(ref);
  if (copy == null) return null;
  try {
    return (courses: coursesFromJson(copy.data), savedAt: copy.savedAt);
  } on Object {
    // Not one this version can read.
    return null;
  }
});

CachedPage? _copy(Ref ref) {
  final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  return userId == null ? null : ref.watch(pageCacheProvider).read(userId, CacheEntry.courses);
}
