import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';

/// Horizontal vote chart for a choice item (T-LIVE-04/05): one bar per option, count and share of the
/// people who answered the item. Correct options are marked only when [showCorrect] (T-LIVE-07).
class VoteBars extends StatelessWidget {
  const VoteBars({
    super.key,
    required this.options,
    required this.counts,
    required this.answered,
    this.showCorrect = false,
    this.mine = const {},
    this.barHeight = 28,
  });

  final List<ActivityOption> options;

  /// option id → votes.
  final Map<String, int> counts;

  /// Respondents of the item (the denominator; multi-choice shares can sum past 100 %).
  final int answered;
  final bool showCorrect;

  /// Options the viewer chose (student view after reveal).
  final Set<String> mine;
  final double barHeight;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final max = counts.values.fold<int>(0, (m, v) => v > m ? v : m);
    return Column(
      key: const ValueKey('vote-bars'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < options.length; i++)
          Builder(
            builder: (context) {
              final o = options[i];
              final n = counts[o.id] ?? 0;
              final correct = showCorrect && o.isCorrect == true;
              final pct = answered == 0 ? 0 : (n * 100 / answered).round();
              final color = correct ? Colors.green.shade600 : scheme.primary;
              return Padding(
                key: ValueKey('bar-$i'),
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('${optionLetter(i)}. ', style: theme.textTheme.titleMedium),
                        Expanded(child: Text(o.label, style: theme.textTheme.bodyLarge)),
                        if (mine.contains(o.id))
                          Padding(
                            padding: const EdgeInsetsDirectional.only(start: 4),
                            child: Chip(label: Text(l10n.liveYourChoice), visualDensity: VisualDensity.compact),
                          ),
                        if (correct)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(start: 4),
                            child: Icon(Icons.check_circle, key: ValueKey('correct-$i'), color: Colors.green.shade600),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: SizedBox(
                              height: barHeight,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  ColoredBox(color: scheme.surfaceContainerHighest),
                                  FractionallySizedBox(
                                    alignment: AlignmentDirectional.centerStart,
                                    widthFactor: max == 0 ? 0 : n / max,
                                    child: ColoredBox(color: color),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        // Grows with the text scale (projector) instead of wrapping.
                        ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 96),
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(start: 12),
                            child: Text(
                              l10n.liveVotes(n, pct),
                              key: ValueKey('bar-count-$i'),
                              textAlign: TextAlign.end,
                              softWrap: false,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}

/// "A, C" / the text of an answer, as shown in answer lists.
String answerSummary(Answer a, ActivityItem? item) {
  if (a.text != null) return a.text!;
  final opts = item?.options ?? const <ActivityOption>[];
  final letters = <String>[];
  for (var i = 0; i < opts.length; i++) {
    if (a.options.contains(opts[i].id)) letters.add(optionLetter(i));
  }
  return letters.isEmpty ? '–' : letters.join(', ');
}
