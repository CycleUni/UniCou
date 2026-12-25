import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'exam_room.dart';

/// The last look before handing in, inside the [ExamRoom]: which numbers are unanswered or marked (each a way back), and
/// that a hand-in is final. It only tells; [handIn] is the button that hands in.
class ExamReview extends StatelessWidget {
  const ExamReview({
    super.key,
    required this.focus,
    required this.questions,
    this.uploading = const [],
    required this.onQuestion,
    required this.handIn,
    required this.message,
  });

  /// On the heading: opening the review puts the focus here.
  final FocusNode focus;
  final List<ExamRoomQuestion> questions;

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
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final i in numbers)
                ExamQuestionTile(
                  key: ValueKey('exam-review-$name-$i'),
                  number: i + 1,
                  question: questions[i],
                  onTap: onQuestion == null ? null : () => onQuestion!(i),
                ),
            ],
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

/// The first thing on a paper that is handed in. Only for one the server has: a hand-in still on this device is told by
/// its outbox notice. [facts]: how much was handed in and what follows, one line each.
class ExamReceipt extends StatelessWidget {
  const ExamReceipt({super.key, required this.focus, required this.title, required this.facts});

  /// On the whole receipt: handing in puts the focus here.
  final FocusNode focus;
  final String title;
  final List<Widget> facts;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      key: const ValueKey('submitted-receipt'),
      decoration: BoxDecoration(
        color: c.successContainer,
        borderRadius: BorderRadius.circular(AppRadius.object),
        border: Border.all(color: c.success),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // One node, read as a whole.
            Semantics(
              container: true,
              liveRegion: true,
              child: Focus(
                focusNode: focus,
                child: DefaultTextStyle.merge(
                  textAlign: TextAlign.center,
                  style: text.bodyLarge?.copyWith(color: c.onSuccessContainer),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 8,
                    children: [
                      Icon(AppIcons.circleCheckBig, size: 40, color: c.success),
                      Text(
                        title,
                        key: const ValueKey('exam-submitted'),
                        style: text.headlineSmall?.copyWith(color: c.onSuccessContainer),
                      ),
                      ...facts,
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
