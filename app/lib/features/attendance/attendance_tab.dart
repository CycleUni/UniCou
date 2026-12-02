import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/ui/ui.dart';

import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import 'attendance_console.dart';
import 'check_in_page.dart';

/// Course "attendance" tab: the console for staff, check-in for students.
class AttendanceTab extends ConsumerWidget {
  const AttendanceTab({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(courseProvider(courseId)).value?.role;
    // Tab pages sit in the shell's nested navigator: give the rows a paper ground of their own.
    return ColoredBox(
      color: context.appColors.paper,
      child: role == null ? const ULoading() : (role.isStaff ? AttendanceConsole(courseId: courseId) : CheckInPage(courseId: courseId)),
    );
  }
}
