import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../shared/ui/ui.dart';
import 'class_tools.dart';
import 'pulse.dart';
import 'ready_questions.dart';
import 'running_tools.dart';

/// The teacher's class page while no question is on screen (SDD §22.111), always in this order: what is running ([header]),
/// what a class starts with, the prepared questions, and the way to the other tools.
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

  /// Keeps the list when the window changes to one column.
  final _questions = GlobalKey();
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
      child: Align(
        alignment: AlignmentDirectional.topStart,
        // No wider than this: a button stays by the words it belongs to.
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: LayoutBuilder(
            builder: (context, box) {
              final questions = ReadyQuestions(key: _questions, courseId: widget.courseId);
              final beside = box.maxWidth >= MediaQuery.textScalerOf(context).scale(720);
              final tools = ClassToolsEntry(courseId: widget.courseId, names: beside, onTurnedOn: _turnedOn);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...widget.header,
                  PulseStrip(courseId: widget.courseId),
                  if (!beside) RunningTools(courseId: widget.courseId),
                  ClassStart(courseId: widget.courseId),
                  if (beside)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 2, child: questions),
                        Expanded(child: tools),
                      ],
                    )
                  else ...[
                    questions,
                    tools,
                  ],
                ],
              );
            },
          ),
        ),
      ),
    ),
  );
}
