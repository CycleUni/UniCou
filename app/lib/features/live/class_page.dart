import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/ui/ui.dart';
import '../courses/course_menu_notice.dart';
import 'class_tools.dart';
import 'ready_questions.dart';

/// The teacher's class page while no question is on screen (SDD §22.111), always in this order: what is running ([header]),
/// the two start buttons, the prepared questions, and the other tools with a line each on what they do.
class ClassPage extends StatefulWidget {
  const ClassPage({super.key, required this.courseId, this.header = const []});
  final String courseId;

  /// What is running, scrolling with the page.
  final List<Widget> header;

  @override
  State<ClassPage> createState() => _ClassPageState();
}

class _ClassPageState extends State<ClassPage> {
  final _scroll = ScrollController();
  Timer? _still;

  /// What now runs stands at the top of the page. The page moves under the finger, so for a moment it takes no presses: the
  /// second press of a double one would open whatever question is there now to the whole class.
  void _turnedOn() {
    _scroll.jumpTo(0);
    _still?.cancel();
    setState(() => _still = Timer(const Duration(milliseconds: 500), () => setState(() => _still = null)));
  }

  @override
  void dispose() {
    _still?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  // Not a lazy list: the sections keep their state when they scroll away.
  @override
  Widget build(BuildContext context) => AbsorbPointer(
    absorbing: _still != null,
    child: SingleChildScrollView(
      key: const ValueKey('class-page'),
      controller: _scroll,
      padding: const EdgeInsets.only(bottom: 24).clearOfBottom(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const CourseMenuNotice(),
          ...widget.header,
          ClassStart(courseId: widget.courseId),
          ReadyQuestions(courseId: widget.courseId),
          ClassTools(courseId: widget.courseId, onTurnedOn: _turnedOn),
        ],
      ),
    ),
  );
}
