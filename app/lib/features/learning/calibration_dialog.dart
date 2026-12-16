import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/date_text.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'learning_repository.dart';
import 'student_rounds.dart';

/// How often each confidence level turned out right, over the whole course (staff).
Future<void> showCourseCalibration(BuildContext context, WidgetRef ref, String courseId) =>
    _show(context, AppLocalizations.of(context).learnClassTitle, ref.read(learningRepositoryProvider).course(courseId), mine: false);

/// The student's own, with what to look at again.
Future<void> showMyCalibration(BuildContext context, WidgetRef ref, String courseId) =>
    _show(context, AppLocalizations.of(context).learnMine, ref.read(learningRepositoryProvider).mine(courseId), mine: true);

Future<void> _show(BuildContext context, String title, Future<Calibration> load, {required bool mine}) => showUDialog<void>(
  context: context,
  builder: (context) => UDialog(
    title: Text(title),
    scrollable: true,
    content: FutureBuilder<Calibration>(
      future: load,
      builder: (context, s) {
        if (s.hasError) return Text(ErrorCodeMapper.describe(context, s.error!));
        final data = s.data;
        return data == null ? const ULoading() : CalibrationView(data: data, mine: mine);
      },
    ),
    actions: [UButton.secondary(onPressed: () => Navigator.of(context).pop(), label: Text(AppLocalizations.of(context).liveDone))],
  ),
);

class CalibrationView extends StatelessWidget {
  const CalibrationView({super.key, required this.data, required this.mine});

  final Calibration data;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    if (!data.available) return Text(l10n.learnHistoryOff);
    if (data.answered == 0) return Text(l10n.learnNoData, key: const ValueKey('calibration-empty'));
    if (!mine && !data.enough) return Text(l10n.learnTooFew);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final level in data.levels)
          if (level.percentRight case final percent?)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                l10n.learnLevelRight(confidenceLabel(l10n, level.level), percent, level.keyed),
                key: ValueKey('level-${level.level}'),
              ),
            ),
        if (!mine) ...[
          const SizedBox(height: 16),
          Text(l10n.learnOverconfidentTitle, style: text.titleSmall),
          const SizedBox(height: 4),
          if (data.overconfident.isEmpty)
            Text(l10n.learnOverconfidentNone)
          else
            for (final (i, o) in data.overconfident.indexed)
              Padding(
                key: ValueKey('overconfident-$i'),
                padding: const EdgeInsets.only(bottom: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(o.concepts.isEmpty ? o.title : o.concepts.join('、'), style: text.bodyLarge),
                    Text(
                      '${l10n.learnSureWrongShare((o.share * 100).round())} · ${o.prompt.isEmpty ? o.title : o.prompt}',
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ),
        ] else if (data.reviews.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(l10n.learnReviewTitle, style: text.titleSmall),
          const SizedBox(height: 4),
          for (final (i, r) in data.reviews.indexed)
            Padding(
              key: ValueKey('review-$i'),
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(r.title, style: text.bodyLarge),
                  Text(
                    '${r.reason == 'sure_wrong' ? l10n.learnReviewSureWrong : l10n.learnReviewUnsureRight} · '
                    '${l10n.learnReviewDue(dateText(l10n, DateTime.fromMillisecondsSinceEpoch(r.dueAt)))}',
                    style: text.bodySmall,
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}
