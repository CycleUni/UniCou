import 'package:material_ui/material_ui.dart';

import '../../shared/ui/ui.dart';
import 'class_tools.dart';
import 'ready_questions.dart';

/// The teacher's class page while no question is on screen (SDD §22.111), always in this order: what is running ([header]),
/// the two start buttons, the prepared questions, and the other tools with a line each on what they do.
class ClassPage extends StatelessWidget {
  const ClassPage({super.key, required this.courseId, this.header = const []});
  final String courseId;

  /// What is running, scrolling with the page (empty where the caller keeps it above the page).
  final List<Widget> header;

  // Not a lazy list: the sections keep their state when they scroll away.
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    key: const ValueKey('class-page'),
    padding: const EdgeInsets.only(bottom: 24).clearOfBottom(context),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...header,
        ClassStart(courseId: courseId),
        ReadyQuestions(courseId: courseId),
        ClassTools(courseId: courseId),
      ],
    ),
  );
}
