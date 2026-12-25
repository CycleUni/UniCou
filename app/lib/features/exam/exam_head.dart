import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/ui/ui.dart';

/// A page that holds an exam. Its head has the way back and the [actions]; while the paper is answered, the exam room's
/// own bar (exam_room.dart) carries both beside the exam's name, and the head is not drawn: one bar, not two.
class ExamHeadPage extends StatefulWidget {
  const ExamHeadPage({
    super.key,
    required this.name,
    this.leading,
    this.actions = const [],
    this.automaticallyImplyLeading = true,
    required this.body,
  });

  /// Names the page (browser tab, screen readers); never drawn.
  final String name;
  final Widget? leading;
  final List<Widget> actions;
  final bool automaticallyImplyLeading;
  final Widget body;

  @override
  State<ExamHeadPage> createState() => _ExamHeadPageState();
}

class _ExamHeadPageState extends State<ExamHeadPage> {
  /// The room's bar carries the head.
  final _merged = ValueNotifier(false);

  @override
  void dispose() {
    _merged.dispose();
    super.dispose();
  }

  /// Asked while the room builds or goes away, so it takes effect after the frame.
  void _merge(bool on) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _merged.value = on;
    });
  }

  @override
  Widget build(BuildContext context) {
    final canPop = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    final leading = widget.leading ?? (widget.automaticallyImplyLeading && canPop ? const UBackButton() : null);
    return UPage(
      documentTitle: widget.name,
      topBar: _Head(
        merged: _merged,
        name: widget.name,
        bar: UTopBar(heading: widget.name, automaticallyImplyLeading: false, leading: leading, actions: widget.actions),
      ),
      body: ExamHeadScope(merged: _merged, merge: _merge, leading: leading, actions: widget.actions, child: widget.body),
    );
  }
}

/// The page's head, for the exam room inside it. The room draws [leading] and [actions] only while [taken], so they are
/// never on the page twice.
class ExamHeadScope extends InheritedNotifier<ValueNotifier<bool>> {
  const ExamHeadScope({
    super.key,
    required ValueNotifier<bool> merged,
    required this.merge,
    required this.leading,
    required this.actions,
    required super.child,
  }) : super(notifier: merged);

  final ValueChanged<bool> merge;
  final Widget? leading;
  final List<Widget> actions;

  bool get taken => notifier!.value;

  static ExamHeadScope? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ExamHeadScope>();

  @override
  bool updateShouldNotify(ExamHeadScope oldWidget) =>
      super.updateShouldNotify(oldWidget) || leading != oldWidget.leading || actions != oldWidget.actions;
}

class _Head extends StatelessWidget implements PreferredSizeWidget {
  const _Head({required this.merged, required this.name, required this.bar});
  final ValueNotifier<bool> merged;
  final String name;
  final UTopBar bar;

  @override
  Size get preferredSize => bar.preferredSize;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: merged,
    builder: (context, merged, _) => merged
        // Said, not shown. It takes up some room: a screen reader skips what has no size.
        ? Semantics(
            container: true,
            header: true,
            label: name,
            child: SizedBox(width: double.infinity, height: MediaQuery.paddingOf(context).top + 1),
          )
        : bar,
  );
}
