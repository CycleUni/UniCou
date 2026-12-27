import 'package:material_ui/material_ui.dart';

import '../../core/l10n/date_text.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'question_set_models.dart';

/// The rounds of practice of a set, newest first: a few, and all of them on request (SDD §22.99).
class PracticeHistory extends StatefulWidget {
  const PracticeHistory(this.rounds, {super.key});

  final List<PracticeRound> rounds;

  static const shown = 3;

  @override
  State<PracticeHistory> createState() => _PracticeHistoryState();
}

class _PracticeHistoryState extends State<PracticeHistory> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final rounds = widget.rounds;
    return Column(
      key: const ValueKey('qset-history'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppSpacing.lg),
        Semantics(header: true, child: Text(l10n.qsetHistory, style: Theme.of(context).textTheme.titleMedium)),
        const SizedBox(height: AppSpacing.sm),
        for (final (i, r) in (_all ? rounds : rounds.take(PracticeHistory.shown)).indexed)
          UListRow(
            key: ValueKey('qset-round-${r.id}'),
            first: i == 0,
            dense: true,
            title: Text(l10n.qsetHistoryScore(r.right, r.scored, r.percent)),
            subtitle: Text(
              [
                dateTimeText(l10n, DateTime.fromMillisecondsSinceEpoch(r.at)),
                if (r.onlyWrong) l10n.qsetHistoryOnlyWrong,
                if (r.viaAi) l10n.qsetHistoryViaAi,
              ].join(' · '),
            ),
          ),
        if (rounds.length > PracticeHistory.shown)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: UButton.quiet(
              key: const ValueKey('qset-history-all'),
              onPressed: () => setState(() => _all = !_all),
              label: Text(_all ? l10n.qsetHistoryLess : l10n.qsetHistoryAll(rounds.length)),
            ),
          ),
      ],
    );
  }
}
