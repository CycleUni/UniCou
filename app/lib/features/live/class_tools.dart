import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paper/section_heading.dart';
import '../../shared/ui/ui.dart';
import '../attendance/attendance_shortcut.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider;
import 'class_feedback.dart';
import 'class_row.dart' show lineWidth;
import 'draws.dart';
import 'pulse.dart';
import 'qa_wall.dart';
import 'quick_question.dart';
import 'ready_questions.dart';
import 'running_tools.dart';

/// What a teacher does again and again in class, one press away. Nothing on an archived course.
class ClassStart extends ConsumerStatefulWidget {
  const ClassStart({super.key, required this.courseId, this.draw = true, this.onLeave});
  final String courseId;

  /// Off where the page has its own draw button, which knows the open question.
  final bool draw;

  /// Before going to what was just started.
  final VoidCallback? onLeave;

  @override
  ConsumerState<ClassStart> createState() => _ClassStartState();
}

class _ClassStartState extends ConsumerState<ClassStart> {
  static const _gap = 8.0;

  /// Of the main button, and of those beside it.
  static const _height = 56.0;

  /// Around the label of a button: its icon and padding, and a little for rounding.
  static const _around = 32.0 + AppIconSize.sm + 8 + 2;

  bool _busy = false;
  Object? _error;

  Future<void> _run(Future<void> Function() start) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await start();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _quick() => _run(() async {
    final router = GoRouter.of(context);
    final id = await startQuickQuestion(context, ref, widget.courseId);
    if (id == null || !mounted) return;
    widget.onLeave?.call();
    router.go('/courses/${widget.courseId}/live/$id');
  });

  Future<void> _attendance() => _run(() => startAttendance(context, ref, widget.courseId, onLeave: widget.onLeave));

  @override
  Widget build(BuildContext context) {
    if (ref.watch(courseArchivedProvider(widget.courseId))) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    // One sheet at a time: while it is open its card stands above instead.
    final attendanceOpen = ref.watch(liveProvider(widget.courseId).select((s) => s.openAttendance != null));
    final others = [
      if (!attendanceOpen)
        (
          l10n.attStart,
          UButton.secondary(
            key: const ValueKey('live-start-attendance'),
            onPressed: _busy ? null : _attendance,
            icon: AppIcons.userCheck,
            label: Text(l10n.attStart),
          ),
        ),
      if (widget.draw)
        (
          l10n.drawTitle,
          UButton.secondary(
            key: const ValueKey('draw-open'),
            onPressed: () => showDrawDialog(context, ref, widget.courseId),
            icon: AppIcons.dices,
            label: Text(l10n.drawTitle),
          ),
        ),
    ];
    final large = Theme.of(context).textTheme.titleMedium;
    // D21: the page's one primary action, and the largest; the prepared questions keep their own play buttons.
    final quick = UButton(
      key: const ValueKey('quick-question'),
      onPressed: _busy ? null : _quick,
      mark: const Icon(AppIcons.zap, size: AppIconSize.md),
      // The size alone: the button gives the color.
      label: Text(l10n.liveQuickTitle, style: TextStyle(fontSize: large?.fontSize)),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final style = Theme.of(context).textTheme.labelLarge;
              final needs = [for (final (label, _) in others) lineWidth(context, label, style) + _around];
              final buttons = [for (final (_, button) in others) button];
              final share = (box.maxWidth - _gap * others.length) / (others.length + 2);
              final first = ConstrainedBox(
                constraints: const BoxConstraints(minHeight: _height),
                child: quick,
              );
              // Twice as wide as the others beside it; on a phone above them.
              if (needs.every((w) => w <= share)) {
                return Row(
                  spacing: _gap,
                  children: [
                    Expanded(flex: 2, child: first),
                    for (final b in buttons)
                      Expanded(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: _height),
                          child: b,
                        ),
                      ),
                  ],
                );
              }
              final fits = needs.fold(_gap * (needs.length - 1), (a, w) => a + w) <= box.maxWidth;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: _gap,
                children: [
                  first,
                  fits ? UFitRow(children: buttons) : UFitRow.stack(children: buttons),
                ],
              );
            },
          ),
          if (_error != null) ErrorBanner(key: const ValueKey('class-start-error'), error: _error),
        ],
      ),
    );
  }
}

typedef _Tool = ({
  String key,
  IconData icon,
  bool screen,
  String name,
  String hint,
  String action,
  Future<void> Function(BuildContext, WidgetRef, String)? start,
  String? page,
});

/// The other class tools. One that is already on has its own line on the page instead.
List<_Tool> _otherTools(BuildContext context, WidgetRef ref, String courseId) {
  final l10n = AppLocalizations.of(context);
  final (:qa, :feedback, :pulse) = ref.watch(
    liveProvider(courseId).select((s) => (qa: qaShown(s.qa), feedback: s.feedback.open, pulse: s.pulse.endsAt != null)),
  );
  return [
    if (!qa)
      (
        key: 'tool-qa',
        icon: AppIcons.messageCircleQuestion,
        screen: false,
        name: l10n.qaTitle,
        hint: l10n.classQaHint,
        action: l10n.classQaOpen,
        start: openQa,
        page: null,
      ),
    if (!feedback)
      (
        key: 'tool-feedback',
        icon: AppIcons.messageCircleHeart,
        screen: false,
        name: l10n.feedbackTitle,
        hint: l10n.classFeedbackHint,
        action: l10n.classFeedbackOpen,
        start: openFeedback,
        page: null,
      ),
    if (!pulse)
      (
        key: 'pulse-start',
        icon: AppIcons.timer,
        screen: false,
        name: l10n.pulseButton,
        hint: l10n.classPulseHint,
        action: l10n.classPulseStart,
        start: startPulse,
        page: null,
      ),
    (
      key: 'live-remote',
      icon: AppIcons.smartphone,
      screen: true,
      name: l10n.remoteEntry,
      hint: l10n.classRemoteHint,
      action: l10n.classRemoteOpen,
      start: null,
      page: 'remote',
    ),
    if (ref.watch(appConfigProvider).slidesEnabled)
      (
        key: 'live-slides',
        icon: AppIcons.fileText,
        screen: true,
        name: l10n.slidesEntry,
        hint: l10n.classSlidesHint,
        action: l10n.classSlidesOpen,
        start: null,
        page: 'slides',
      ),
  ];
}

/// The other class tools in their sheet, each with what it does: what the students say, then the projector.
class ClassTools extends ConsumerWidget {
  const ClassTools({super.key, required this.courseId, this.only, this.onLeave, this.onTurnedOn});
  final String courseId;

  /// The one tool asked for by its name; null = all.
  final String? only;

  /// Before going to a tool's page.
  final VoidCallback? onLeave;

  /// Once a tool was switched on.
  final VoidCallback? onTurnedOn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(courseArchivedProvider(courseId))) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context).textTheme;
    final c = context.appColors;
    final tools = _otherTools(context, ref, courseId).where((t) => only == null || t.key == only);
    void press(_Tool t) {
      if (t.start case final start?) {
        // Started first: closing the sheet it stands in ends this context.
        start(context, ref, courseId);
        onTurnedOn?.call();
        return;
      }
      final router = GoRouter.of(context);
      onLeave?.call();
      router.push('/courses/$courseId/live/${t.page}');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final screen in [false, true])
          if (tools.where((t) => t.screen == screen).toList() case final group when group.isNotEmpty) ...[
            if (only == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Semantics(
                  header: true,
                  child: Text(screen ? l10n.classToolsScreen : l10n.classToolsHear, style: theme.labelLarge?.copyWith(color: c.inkSoft)),
                ),
              ),
            for (final t in group)
              URow(
                key: ValueKey(t.key),
                leading: Icon(t.icon),
                threeLine: true,
                title: Text(t.name),
                subtitle: Text(t.hint),
                // The press does it at once: the word says what.
                trailing: Text(t.action, style: theme.labelLarge?.copyWith(color: c.accent)),
                onTap: () => press(t),
              ),
          ],
      ],
    );
  }
}

/// The way from the class page to the other tools: one line that names them, or beside the questions ([names]) the names alone.
class ClassToolsEntry extends ConsumerWidget {
  const ClassToolsEntry({super.key, required this.courseId, required this.onTurnedOn, this.names = false});
  final String courseId;
  final VoidCallback onTurnedOn;
  final bool names;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final archived = ref.watch(courseArchivedProvider(courseId));
    final running = ref.watch(liveProvider(courseId).select((s) => qaShown(s.qa) || s.feedback.open));
    // An archived course starts nothing; what is left on it can still be read.
    if (archived && !(names && running)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final tools = _otherTools(context, ref, courseId);
    void open([String? only]) => showUSheet<void>(
      context: context,
      builder: (_) => _ClassToolsSheet(courseId: courseId, only: only, others: true, onTurnedOn: onTurnedOn),
    );
    if (names) {
      Widget? row(String key) {
        final t = archived ? null : tools.where((t) => t.key == key).firstOrNull;
        if (t == null) return null;
        return URow(key: ValueKey('open-$key'), leading: Icon(t.icon), title: Text(t.name), onTap: () => open(key));
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeading(
            l10n.classOtherTools,
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
            action: SizedBox(height: context.ui.minTarget),
          ),
          RunningTools(courseId: courseId, column: true, wallOff: row('tool-qa'), feedbackOff: row('tool-feedback')),
          if (!archived)
            for (final t in tools)
              if (t.key != 'tool-qa' && t.key != 'tool-feedback') ?row(t.key),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: context.appColors.line, width: context.ui.lineWidth),
          ),
        ),
        child: URow(
          key: const ValueKey('class-tools-open'),
          leading: const Icon(AppIcons.wrench),
          threeLine: true,
          title: Text(l10n.classOtherTools),
          subtitle: Text(tools.map((t) => t.name).join(l10n.listSeparator)),
          trailing: const Icon(AppIcons.chevronRight, size: AppIconSize.md),
          onTap: open,
        ),
      ),
    );
  }
}

/// "Other class tools" on a question's console; nothing on an archived course.
class OtherToolsButton extends ConsumerWidget {
  const OtherToolsButton({super.key, required this.courseId, this.draw = false, this.onPressed});
  final String courseId;

  /// Where the console has no draw button of its own.
  final bool draw;

  /// Instead of opening the sheet alone.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ref.watch(courseArchivedProvider(courseId))
      ? const SizedBox.shrink()
      : UButton.secondary(
          key: const ValueKey('live-other-tools'),
          onPressed: onPressed ?? () => showClassTools(context, courseId, draw: draw),
          icon: AppIcons.wrench,
          label: Text(AppLocalizations.of(context).classOtherTools),
        );
}

/// The class page's start buttons, prepared questions and tools over a question that is on screen. Whatever is started from
/// here closes the sheet, so the teacher sees it run.
Future<void> showClassTools(BuildContext context, String courseId, {bool draw = false}) => showUSheet<void>(
  context: context,
  builder: (_) => _ClassToolsSheet(courseId: courseId, draw: draw),
);

class _ClassToolsSheet extends ConsumerWidget {
  const _ClassToolsSheet({required this.courseId, this.draw = false, this.others = false, this.only, this.onTurnedOn});
  final String courseId;
  final bool draw;

  /// Over the class page itself: the tools it does not show.
  final bool others;
  final String? only;
  final VoidCallback? onTurnedOn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final route = ModalRoute.of(context);
    void close() {
      if (route == null || !route.isActive) return;
      // A dialog can stand over it when the course is archived.
      route.isCurrent ? Navigator.of(context).pop() : Navigator.of(context).removeRoute(route);
    }

    if (ref.watch(courseArchivedProvider(courseId))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) close();
      });
    }
    return SingleChildScrollView(
      key: const ValueKey('class-tools-sheet'),
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(
              children: [
                Expanded(child: Text(l10n.classOtherTools, style: Theme.of(context).textTheme.titleMedium)),
                UCloseButton(onPressed: close),
              ],
            ),
          ),
          if (!others) ...[ClassStart(courseId: courseId, draw: draw, onLeave: close), ReadyQuestions(courseId: courseId, onOpened: close)],
          ClassTools(
            courseId: courseId,
            only: only,
            onLeave: close,
            onTurnedOn: () {
              close();
              onTurnedOn?.call();
            },
          ),
        ],
      ),
    );
  }
}
