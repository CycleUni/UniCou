import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/storage/page_cache.dart';
import '../../shared/widgets/saved_copy.dart';
import 'course_models.dart';
import 'courses_repository.dart';

/// One course as its frame draws it: [courseProvider]'s, else the copy. The copy has no join code, so nothing may be said about
/// it, and its role only chooses what to draw: whatever writes waits for [courseProvider].
final shownCourseProvider = Provider.autoDispose.family<Shown<CourseDetail>, String>((ref, cid) {
  final server = ref.watch(courseProvider(cid));
  final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  final copy = userId == null ? null : ref.watch(pageCacheProvider).read(userId, CacheEntry.course(cid));
  return shownOf(server, copy, CourseDetail.fromJson);
});
