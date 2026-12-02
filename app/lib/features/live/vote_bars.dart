import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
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

  /// Row size knob: above the default (projector) the text and padding grow.
  final double barHeight;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final lw = context.ruleWidth;
    final big = barHeight > 28;
    final vpad = 10 + (barHeight - 28) / 2;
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
              final chosen = mine.contains(o.id);
              final pct = answered == 0 ? 0 : (n * 100 / answered).round();
              final letter = Text(
                optionLetter(i),
                style: (big ? theme.textTheme.headlineSmall : theme.textTheme.titleMedium)?.copyWith(color: chosen ? c.accent : c.ink),
              );
              // One ruled row, no card: a thin line above, the share as a 4px bar below.
              return DecoratedBox(
                key: ValueKey('bar-$i'),
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(color: c.line, width: lw),
                    bottom: i == options.length - 1 ? BorderSide(color: c.line, width: lw) : BorderSide.none,
                  ),
                ),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // The viewer's own choice: a 3px accent line on the left.
                      SizedBox(width: 3, child: ColoredBox(color: chosen ? c.accent : Colors.transparent)),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(chosen ? 9 : 12, vpad, 12, vpad),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: big ? 52 : 36,
                                    child: Align(
                                      alignment: AlignmentDirectional.centerStart,
                                      child: correct
                                          ? RedPenCircle(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3), child: letter)
                                          : letter,
                                    ),
                                  ),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        if (optionText(o.label, i) case final text?)
                                          Text(
                                            text,
                                            style: (big ? theme.textTheme.titleLarge : theme.textTheme.bodyLarge)?.copyWith(
                                              color: chosen ? c.accent : c.ink,
                                            ),
                                          ),
                                        if (chosen || correct)
                                          Wrap(
                                            spacing: 12,
                                            crossAxisAlignment: WrapCrossAlignment.center,
                                            children: [
                                              if (chosen)
                                                Text(l10n.liveYourChoice, style: theme.textTheme.labelLarge?.copyWith(color: c.accent)),
                                              // Correct is marked with a circled letter, an icon and a label, never by colour alone.
                                              if (correct)
                                                Text.rich(
                                                  TextSpan(
                                                    children: [
                                                      WidgetSpan(
                                                        alignment: PlaceholderAlignment.middle,
                                                        child: Icon(
                                                          AppIcons.circleCheck,
                                                          key: ValueKey('correct-$i'),
                                                          size: 18,
                                                          color: c.success,
                                                        ),
                                                      ),
                                                      TextSpan(text: ' ${l10n.liveCorrectAnswer}'),
                                                    ],
                                                  ),
                                                  style: theme.textTheme.labelLarge?.copyWith(color: c.onSuccessContainer),
                                                ),
                                            ],
                                          ),
                                      ],
                                    ),
                                  ),
                                  // Grows with the text scale (projector) instead of wrapping.
                                  Padding(
                                    padding: const EdgeInsetsDirectional.only(start: 12),
                                    child: Text(
                                      l10n.liveVotes(n, pct),
                                      key: ValueKey('bar-count-$i'),
                                      textAlign: TextAlign.end,
                                      softWrap: false,
                                      style: theme.textTheme.titleMedium?.copyWith(
                                        fontFamily: null,
                                        fontWeight: FontWeight.w700,
                                        fontSize: big ? 20 : 15,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              SizedBox(
                                height: 4,
                                child: Stack(
                                  children: [
                                    Positioned.fill(child: ColoredBox(color: c.line)),
                                    Positioned.fill(
                                      child: FractionallySizedBox(
                                        alignment: AlignmentDirectional.centerStart,
                                        widthFactor: answered == 0 ? 0 : (n / answered).clamp(0.0, 1.0),
                                        child: ColoredBox(color: c.ink),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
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
