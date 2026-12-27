part of '../demo_world.dart';

/// Courses and the people in them: made, joined, copied, archived; students, staff and groups.
class _CourseDesk {
  _CourseDesk(this.w);
  final DemoWorld w;

  late final Map<String, DemoHandler> routes = {};
}
