import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/skeleton.dart';
import 'course_models.dart';
import 'courses_repository.dart';

/// Builds a course page that depends on the viewer's role, and only once the role is known: a skeleton while the
/// course loads, an error with a retry if it failed (never a guess, so a student is not shown teacher entries
/// meanwhile). A copy already loaded is kept when a refresh fails.
class CourseRoleGate extends ConsumerWidget {
  const CourseRoleGate({super.key, required this.courseId, required this.builder, this.loading});
  final String courseId;
  final Widget Function(CourseRole role) builder;

  /// Shown while loading; defaults to a list skeleton.
  final Widget? loading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final course = ref.watch(courseProvider(courseId));
    final loaded = course.value;
    if (loaded != null) return builder(loaded.role);
    return AsyncView<CourseDetail>(
      value: course,
      loading: loading ?? const SkeletonList(),
      onRetry: () => ref.invalidate(courseProvider(courseId)),
      describeError: ErrorCodeMapper.describe,
      data: (c) => builder(c.role),
    );
  }
}
