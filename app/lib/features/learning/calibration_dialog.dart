import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/date_text.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import 'learning_repository.dart';
import 'student_rounds.dart';

/// How often each confidence level turned out right, over the whole course (staff).
Future<void> showCourseCalibration(BuildContext context, WidgetRef ref, String courseId) {
  final repo = ref.read(learningRepositoryProvider);
  return _show(context, AppLocalizations.of(context).learnClassTitle, () => repo.course(courseId), mine: false);
}

/// The student's own, with what to look at again.
Future<void> showMyCalibration(BuildContext context, WidgetRef ref, String courseId) {
  final repo = ref.read(learningRepositoryProvider);
  return _show(context, AppLocalizations.of(context).learnMine, () => repo.mine(courseId), mine: true);
}

Future<void> _show(BuildContext context, String title, Future<Calibration> Function() read, {required bool mine}) {
  var load = read();
  return showUDialog<void>(
    context: context,
    builder: (context) => UDialog(
      title: Text(title),
      scrollable: true,
      content: StatefulBuilder(
        builder: (context, setState) => FutureBuilder<Calibration>(
          future: load,
          builder: (context, s) {
            if (s.connectionState != ConnectionState.done) return const ULoading();
            if (s.hasError) {
              return ErrorBanner(
                error: s.error,
                onRetry: () => setState(() {
                  load = read();
                }),
              );
            }
            return CalibrationView(data: s.requireData, mine: mine);
          },
        ),
      ),
      actions: [UButton.secondary(onPressed: () => Navigator.of(context).pop(), label: Text(AppLocalizations.of(context).liveDone))],
    ),
  );
}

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
                padding: const EdgeInsets.only(bottom: 12),
                child: UObjectRow(
                  key: ValueKey('overconfident-$i'),
                  threeLine: true,
                  title: Text(o.concepts.isEmpty ? o.title : o.concepts.join(l10n.listSeparator)),
                  subtitle: Text('${l10n.learnSureWrongShare((o.share * 100).round())} · ${o.prompt.isEmpty ? o.title : o.prompt}'),
                ),
              ),
        ] else if (data.reviews.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(l10n.learnReviewTitle, style: text.titleSmall),
          const SizedBox(height: 4),
          for (final (i, r) in data.reviews.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: UObjectRow(
                key: ValueKey('review-$i'),
                threeLine: true,
                title: Text(r.title),
                subtitle: Text(
                  '${r.reason == 'sure_wrong' ? l10n.learnReviewSureWrong : l10n.learnReviewUnsureRight} · '
                  '${l10n.learnReviewDue(dateText(l10n, DateTime.fromMillisecondsSinceEpoch(r.dueAt)))}',
                ),
              ),
            ),
        ],
      ],
    );
  }
}
