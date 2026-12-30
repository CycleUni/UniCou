import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_controller.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'class_feedback.dart';
import 'class_row.dart' show lineWidth;
import 'qa_wall.dart';

/// A tool that is on, or a closed wall that still holds questions: its name and the one number to watch.
typedef _Running = ({Key key, Key openKey, IconData icon, String name, String status, bool on, VoidCallback open});

/// The Q&A wall and class feedback while they are on. The page only says so and how they stand; projecting, closing and the rest
/// are one press on. [column]: rows in the column of tools, where feedback unfolds in place and stays in view during class. Else
/// one line of two tiles, and feedback opens in a sheet, so nothing on the page moves; with [unfold] it opens under the tiles.
class RunningTools extends ConsumerStatefulWidget {
  const RunningTools({super.key, required this.courseId, this.column = false, this.unfold = false, this.wallOff, this.feedbackOff});
  final String courseId;
  final bool column;
  final bool unfold;

  /// In a [column]: the row that starts each of them, in its place while it is off.
  final Widget? wallOff;
  final Widget? feedbackOff;

  @override
  ConsumerState<RunningTools> createState() => _RunningToolsState();
}

class _RunningToolsState extends ConsumerState<RunningTools> {
  bool _unfolded = false;

  static const _gap = 8.0;

  /// Around the words of a tile: padding, icon, chevron and the gaps between.
  static const _around = 12.0 + AppIconSize.sm + 8 + 4 + AppIconSize.xs + 8 + 2;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cid = widget.courseId;
    final (:qa, :feedback) = ref.watch(liveProvider(cid).select((s) => (qa: s.qa, feedback: s.feedback)));
    final inPlace = widget.column || widget.unfold;
    final questions = l10n.qaQuestions(qa.questions.values.where((q) => !q.hidden).length);
    final tools = <_Running>[
      if (qaShown(qa))
        (
          key: const ValueKey('qa-strip'),
          openKey: const ValueKey('qa-view'),
          icon: AppIcons.messageCircleQuestion,
          name: l10n.qaTitle,
          status: qa.open ? questions : '${l10n.actStatusClosed} · $questions',
          on: qa.open,
          open: () => context.push('/courses/$cid/live/qa'),
        ),
      if (feedback.open)
        (
          key: const ValueKey('feedback-strip'),
          openKey: const ValueKey('feedback-expand'),
          icon: AppIcons.messageCircleHeart,
          name: l10n.feedbackTitle,
          // Those who are lost are what a teacher acts on; how many answered stands with the shares.
          status: feedback.responders == 0 ? l10n.feedbackResponders(0) : l10n.feedbackLostCount(feedback.count('lost')),
          on: true,
          open: () => inPlace ? setState(() => _unfolded = !_unfolded) : showFeedbackSheet(context, cid),
        ),
    ];
    final panel = inPlace && _unfolded && feedback.open
        ? Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: FeedbackPanel(courseId: cid),
          )
        : null;
    bool? unfolded(_Running t) => inPlace && t.openKey == const ValueKey('feedback-expand') ? _unfolded : null;
    if (widget.column) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!qaShown(qa)) ?widget.wallOff,
          for (final t in tools) _row(context, t, unfolded(t)),
          if (!feedback.open) ?widget.feedbackOff,
          ?panel,
        ],
      );
    }
    if (tools.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: LayoutBuilder(
            builder: (context, box) {
              final text = Theme.of(context).textTheme;
              final width = math.min(box.maxWidth, UWidePrimary.maxWidth * tools.length);
              final share = (width - _gap * (tools.length - 1)) / tools.length - _around;
              final fits = tools.every(
                (t) => lineWidth(context, t.name, text.titleSmall) <= share && lineWidth(context, t.status, text.bodySmall) <= share,
              );
              final tiles = [for (final t in tools) _tile(context, t, unfolded(t))];
              return Align(
                alignment: AlignmentDirectional.centerStart,
                child: SizedBox(
                  width: width,
                  child: fits
                      ? Row(
                          spacing: _gap,
                          children: [for (final t in tiles) Expanded(child: t)],
                        )
                      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: _gap, children: tiles),
                ),
              );
            },
          ),
        ),
        ?panel,
      ],
    );
  }

  IconData _arrow(bool? unfolded) => switch (unfolded) {
    null => AppIcons.chevronRight,
    true => AppIcons.chevronUp,
    false => AppIcons.chevronDown,
  };

  String _spoken(AppLocalizations l10n, _Running t) => [t.name, if (t.on) l10n.toolOn, t.status].join(l10n.listSeparator);

  /// Outlined like a button, but read from the left: it says how something stands.
  Widget _tile(BuildContext context, _Running t, bool? unfolded) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    return KeyedSubtree(
      key: t.key,
      child: UTappable(
        key: t.openKey,
        onTap: t.open,
        semanticLabel: _spoken(AppLocalizations.of(context), t),
        excludeChildSemantics: true,
        builder: (context, states) => DecoratedBox(
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: BorderRadius.circular(AppRadius.button),
            border: Border.all(color: c.lineStrong, width: context.ui.lineWidth),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: context.ui.minTarget),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
              child: Row(
                children: [
                  Icon(t.icon, size: AppIconSize.sm, color: t.on ? c.accent : c.inkSoft),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(t.name, style: text.titleSmall),
                        Text(t.status, style: text.bodySmall?.copyWith(color: c.inkSoft)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(_arrow(unfolded), size: AppIconSize.xs, color: c.inkSoft),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, _Running t, bool? unfolded) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    return KeyedSubtree(
      key: t.key,
      child: URow(
        key: t.openKey,
        leading: Icon(t.icon, color: t.on ? c.accent : null),
        title: Text(t.name),
        // In words as well: the color alone does not say it.
        subtitle: Text(t.on ? '${l10n.toolOn} · ${t.status}' : t.status),
        trailing: Icon(_arrow(unfolded), size: AppIconSize.md),
        onTap: t.open,
      ),
    );
  }
}
