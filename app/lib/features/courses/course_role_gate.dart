import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/skeleton.dart';
import 'course_models.dart';
import 'courses_repository.dart';
import 'shown_course.dart';

/// Builds a course page that depends on the viewer's role, and only once the role is known: a skeleton while the
/// course loads, an error with a retry if it failed (never a guess, so a student is not shown teacher entries
/// meanwhile). A course already loaded is kept when a refresh fails.
class CourseRoleGate extends ConsumerWidget {
  const CourseRoleGate({super.key, required this.courseId, required this.builder, this.loading, this.fromCopy = false});
  final String courseId;
  final Widget Function(CourseRole role) builder;

  /// Shown while loading; defaults to a list skeleton.
  final Widget? loading;

  /// The page only leads to others and needs nothing but the role: the saved copy's will do until the server has answered. Any other
  /// page waits: its buttons open and start things, and it reads whether the course is archived and in which time zone it is.
  final bool fromCopy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final course = ref.watch(courseProvider(courseId));
    final loaded = course.value;
    if (loaded != null) return builder(loaded.role);
    if (fromCopy) {
      final saved = ref.watch(shownCourseProvider(courseId)).value.value;
      if (saved != null) return builder(saved.role);
    }
    return AsyncView<CourseDetail>(
      value: course,
      loading: loading ?? const SkeletonList(),
      onRetry: () => ref.invalidate(courseProvider(courseId)),
      describeError: ErrorCodeMapper.describe,
      data: (c) => builder(c.role),
    );
  }
}
