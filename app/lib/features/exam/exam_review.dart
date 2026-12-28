import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import 'exam_room.dart';

/// The last look before handing in, inside the [ExamRoom]: which numbers are unanswered or marked (each a way back), and
/// that a hand-in is final. It only tells; [handIn] is the button that hands in.
class ExamReview extends StatelessWidget {
  const ExamReview({
    super.key,
    required this.focus,
    required this.questions,
    this.sections = const [],
    this.uploading = const [],
    required this.onQuestion,
    required this.handIn,
    required this.message,
  });

  /// On the heading: opening the review puts the focus here.
  final FocusNode focus;
  final List<ExamRoomQuestion> questions;

  /// As [ExamRoom.sections].
  final List<String?> sections;

  /// Questions (index in the paper) whose picture is not up yet: handing in now goes without it.
  final List<int> uploading;

  /// Null while the paper is being sent.
  final ValueChanged<int>? onQuestion;

  /// What the button answered, or what will become of the paper: just above it.
  final Widget message;
  final Widget handIn;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final missing = [
      for (final (i, q) in questions.indexed)
        if (!q.answered) i,
    ];
    final marked = [
      for (final (i, q) in questions.indexed)
        if (q.marked) i,
    ];
    Widget group(String name, IconData icon, Color color, String title, List<int> numbers) => Padding(
      key: ValueKey('exam-review-$name'),
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: text.titleSmall)),
            ],
          ),
          const SizedBox(height: 8),
          ExamQuestionTiles(
            numbers: numbers,
            sections: sections,
            tile: (i) => ExamQuestionTile(
              key: ValueKey('exam-review-$name-$i'),
              number: i + 1,
              question: questions[i],
              onTap: onQuestion == null ? null : () => onQuestion!(i),
            ),
          ),
        ],
      ),
    );
    return Column(
      key: const ValueKey('exam-review'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExamLanding(
          focus: focus,
          child: Text(l10n.examReviewTitle, style: text.headlineSmall),
        ),
        const SizedBox(height: 4),
        Text(l10n.examSubmitAnswered(questions.length - missing.length, questions.length), style: text.titleMedium),
        if (missing.isEmpty && marked.isEmpty && uploading.isEmpty)
          Padding(
            key: const ValueKey('exam-review-clear'),
            padding: const EdgeInsets.only(top: 20),
            child: Row(
              children: [
                Icon(AppIcons.circleCheck, size: 20, color: c.success),
                const SizedBox(width: 8),
                Expanded(child: Text(l10n.examReviewClear)),
              ],
            ),
          )
        else ...[
          if (uploading.isNotEmpty)
            group('uploading', AppIcons.circleAlert, c.caution, l10n.examReviewUploading(uploading.length), uploading),
          if (missing.isNotEmpty) group('missing', AppIcons.circleAlert, c.caution, l10n.examSubmitMissing(missing.length), missing),
          if (marked.isNotEmpty) group('marked', AppIcons.flag, c.ink, l10n.examReviewMarked(marked.length), marked),
          const SizedBox(height: 8),
          Text(l10n.examReviewHint, style: text.bodyMedium?.copyWith(color: c.inkSoft)),
        ],
        const SizedBox(height: 24),
        Text(l10n.examSubmitFinal),
        const SizedBox(height: 12),
        message,
        const SizedBox(height: 12),
        handIn,
      ],
    );
  }
}

/// One label/value line on [ExamReceipt].
typedef ExamReceiptRow = ({String label, String value, String? note});

/// The first thing on a paper that is handed in. Only for one the server has: a hand-in still on this device is told by
/// its outbox notice.
class ExamReceipt extends StatelessWidget {
  const ExamReceipt({
    super.key,
    required this.focus,
    required this.heading,
    required this.examTitle,
    this.rows = const [],
    this.earlyLabel,
    this.earlyScore,
    this.earlyPending,
    this.footer = const [],
  });

  /// On the whole receipt: handing in puts the focus here.
  final FocusNode focus;
  final String heading;
  final String examTitle;
  final List<ExamReceiptRow> rows;
  final String? earlyLabel;
  final String? earlyScore;
  final String? earlyPending;
  final List<Widget> footer;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    return UCard(
      key: const ValueKey('submitted-receipt'),
      padding: const EdgeInsets.all(20),
      // One live-region node, read as a whole.
      child: Semantics(
        container: true,
        liveRegion: true,
        child: Focus(
          focusNode: focus,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Green only as an accent: a check mark in a small soft-success circle.
              ExcludeSemantics(
                child: Center(
                  child: SizedBox.square(
                    dimension: 40,
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: c.successContainer, shape: BoxShape.circle),
                      child: Icon(AppIcons.check, size: AppIconSize.md, color: c.success),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(heading, key: const ValueKey('exam-submitted'), textAlign: TextAlign.center, style: text.headlineSmall),
              if (examTitle.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  examTitle,
                  textAlign: TextAlign.center,
                  style: text.titleMedium?.copyWith(color: c.inkSoft),
                ),
              ],
              if (rows.isNotEmpty) ...[
                const RuleDivider(height: AppSpacing.xl),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacing.sm,
                  children: [
                    for (final row in rows)
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: AppSpacing.md,
                        runSpacing: AppSpacing.xs,
                        children: [
                          Text(row.label, style: text.bodyMedium?.copyWith(color: c.muted)),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(row.value, style: text.titleSmall),
                              if (row.note != null) Text(row.note!, style: text.bodySmall),
                            ],
                          ),
                        ],
                      ),
                  ],
                ),
              ],
              if (earlyScore != null) ...[
                const RuleDivider(height: AppSpacing.xl),
                if (earlyLabel != null) ...[
                  Text(earlyLabel!, style: text.labelLarge?.copyWith(color: c.muted)),
                  const SizedBox(height: AppSpacing.xs),
                ],
                Text(earlyScore!, key: const ValueKey('exam-early-score'), style: text.headlineMedium?.numerals),
                if (earlyPending != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    earlyPending!,
                    key: const ValueKey('exam-early-pending'),
                    style: text.bodyMedium?.copyWith(color: c.inkSoft),
                  ),
                ],
              ],
              if (footer.isNotEmpty) ...[
                const RuleDivider(height: AppSpacing.xl),
                DefaultTextStyle.merge(
                  style: text.bodyMedium?.copyWith(color: c.muted),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: AppSpacing.xs, children: footer),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
