import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import 'live_console.dart';
import 'student_answer.dart';

/// Course "live" tab: the console for staff ([activityId] picks one), answering for students.
class LiveTab extends ConsumerWidget {
  const LiveTab({super.key, required this.courseId, this.activityId});
  final String courseId;
  final String? activityId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(courseProvider(courseId)).value?.role;
    return Material(
      child: role == null
          ? const Center(child: CircularProgressIndicator())
          : (role.isStaff ? LiveConsole(courseId: courseId, activityId: activityId) : StudentLivePage(courseId: courseId)),
    );
  }
}
