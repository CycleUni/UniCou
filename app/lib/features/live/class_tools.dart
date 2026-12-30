import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paper/section_heading.dart';
import '../../shared/ui/ui.dart';
import '../attendance/attendance_shortcut.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider;
import 'class_feedback.dart';
import 'draws.dart';
import 'pulse.dart';
import 'qa_wall.dart';
import 'quick_question.dart';
import 'ready_questions.dart';

/// The two things a class starts with, each with a line on what it does. Nothing on an archived course.
class ClassStart extends ConsumerStatefulWidget {
  const ClassStart({super.key, required this.courseId, this.onLeave});
  final String courseId;

  /// Before going to what was just started.
  final VoidCallback? onLeave;

  @override
  ConsumerState<ClassStart> createState() => _ClassStartState();
}

class _ClassStartState extends ConsumerState<ClassStart> {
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
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(color: context.appColors.inkSoft);
    // One sheet at a time: while it is open its card stands above instead.
    final attendanceOpen = ref.watch(liveProvider(widget.courseId).select((s) => s.openAttendance != null));
    Widget choice(Widget button, String hint) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: button),
        const SizedBox(height: 4),
        Text(hint, style: style),
      ],
    );
    final choices = [
      choice(
        // D21: the page's one primary action; the prepared questions keep their own play buttons.
        UButton(
          key: const ValueKey('quick-question'),
          expand: true,
          onPressed: _busy ? null : _quick,
          icon: AppIcons.zap,
          label: Text(l10n.liveQuickTitle),
        ),
        l10n.classQuickHint,
      ),
      if (!attendanceOpen)
        choice(
          UButton.secondary(
            key: const ValueKey('live-start-attendance'),
            expand: true,
            onPressed: _busy ? null : _attendance,
            icon: AppIcons.userCheck,
            label: Text(l10n.attStart),
          ),
          l10n.classAttendanceHint,
        ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (WindowSize.of(context).isCompact)
            for (final (i, c) in choices.indexed) ...[if (i > 0) const SizedBox(height: 12), c]
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, c) in choices.indexed) ...[
                  if (i > 0) const SizedBox(width: 16),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: UWidePrimary.maxWidth),
                      child: c,
                    ),
                  ),
                ],
              ],
            ),
          if (_error != null) ErrorBanner(key: const ValueKey('class-start-error'), error: _error),
        ],
      ),
    );
  }
}

/// The other class tools as tiles, two or more beside each other, each with what it does. One that is already on has its strip instead.
class ClassTools extends ConsumerWidget {
  const ClassTools({super.key, required this.courseId, this.draw = true, this.onLeave, this.onTurnedOn});
  final String courseId;

  /// Off where the page has its own draw button, which knows the open question.
  final bool draw;

  /// Before going to a tool's page.
  final VoidCallback? onLeave;

  /// Once a tool was switched on.
  final VoidCallback? onTurnedOn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(courseArchivedProvider(courseId))) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final (:qa, :feedback, :pulse) = ref.watch(
      liveProvider(courseId).select((s) => (qa: s.qa.open, feedback: s.feedback.open, pulse: s.pulse.endsAt != null)),
    );
    VoidCallback open(String page) => () {
      final router = GoRouter.of(context);
      onLeave?.call();
      router.push('/courses/$courseId/live/$page');
    };
    // Started first: closing the sheet it stands in ends this context.
    VoidCallback turnOn(Future<void> Function(BuildContext, WidgetRef, String) start) => () {
      start(context, ref, courseId);
      onTurnedOn?.call();
    };
    final tools = [
      if (draw)
        _Tool(
          icon: AppIcons.dices,
          name: l10n.drawTitle,
          hint: l10n.classDrawHint,
          action: l10n.drawTitle,
          actionKey: 'draw-open',
          onPressed: () => showDrawDialog(context, ref, courseId),
        ),
      if (!qa)
        _Tool(
          icon: AppIcons.messageCircleQuestion,
          name: l10n.qaTitle,
          hint: l10n.classQaHint,
          action: l10n.classQaOpen,
          actionKey: 'tool-qa',
          onPressed: turnOn(openQa),
        ),
      if (!feedback)
        _Tool(
          icon: AppIcons.messageCircleHeart,
          name: l10n.feedbackTitle,
          hint: l10n.classFeedbackHint,
          action: l10n.classFeedbackOpen,
          actionKey: 'tool-feedback',
          onPressed: turnOn(openFeedback),
        ),
      if (!pulse)
        _Tool(
          icon: AppIcons.timer,
          name: l10n.pulseButton,
          hint: l10n.classPulseHint,
          action: l10n.classPulseStart,
          actionKey: 'pulse-start',
          onPressed: turnOn(startPulse),
        ),
      _Tool(
        icon: AppIcons.smartphone,
        name: l10n.remoteEntry,
        hint: l10n.classRemoteHint,
        action: l10n.classRemoteOpen,
        actionKey: 'live-remote',
        onPressed: open('remote'),
      ),
      if (ref.watch(appConfigProvider).slidesEnabled)
        _Tool(
          key: const ValueKey('tool-slides'),
          icon: AppIcons.fileText,
          name: l10n.slidesEntry,
          hint: l10n.classSlidesHint,
          action: l10n.classSlidesOpen,
          actionKey: 'live-slides',
          onPressed: open('slides'),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(l10n.classTools, padding: const EdgeInsets.fromLTRB(16, 24, 16, 12)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: LayoutBuilder(
            builder: (context, box) {
              // A tile holds its icon, a name of a few words and a short line: as many beside each other as stay readable.
              final n = (box.maxWidth / MediaQuery.textScalerOf(context).scale(170)).floor().clamp(1, 3);
              return Column(
                children: [
                  for (var i = 0; i < tools.length; i += n) ...[
                    if (i > 0) const SizedBox(height: 8),
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Two beside each other: a last one by itself takes the whole row.
                          for (var j = i; j < (n == 2 ? math.min(i + n, tools.length) : i + n); j++) ...[
                            if (j > i) const SizedBox(width: 8),
                            Expanded(child: j < tools.length ? tools[j] : const SizedBox.shrink()),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool({
    super.key,
    required this.icon,
    required this.name,
    required this.hint,
    required this.action,
    required this.actionKey,
    required this.onPressed,
  });

  final IconData icon;
  final String name;
  final String hint;
  final String action;
  final String actionKey;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final c = context.appColors;
    return UObjectCard(
      key: ValueKey(actionKey),
      shadow: false,
      padding: const EdgeInsets.all(12),
      onTap: onPressed,
      // What a press does, for a screen reader: the name alone does not say it.
      semanticLabel: [name, if (action != name) action, hint].join(', '),
      child: ExcludeSemantics(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: AppIconSize.md, color: c.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: theme.titleSmall),
                  const SizedBox(height: 4),
                  Text(hint, style: theme.bodySmall?.copyWith(color: c.inkSoft)),
                ],
              ),
            ),
          ],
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
  const _ClassToolsSheet({required this.courseId, required this.draw});
  final String courseId;
  final bool draw;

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
          ClassStart(courseId: courseId, onLeave: close),
          ClassTools(courseId: courseId, draw: draw, onLeave: close, onTurnedOn: close),
          ReadyQuestions(courseId: courseId, onOpened: close),
        ],
      ),
    );
  }
}
