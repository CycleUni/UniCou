part of '../demo_world.dart';

/// What happens in class: attendance, questions being asked, the question wall, feedback, polls and draws.
class LiveDesk {
  LiveDesk._(this.w);
  final DemoWorld w;

  late final Map<String, DemoHandler> routes = {};
}
