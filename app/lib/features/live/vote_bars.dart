import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/math/math_text.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../question_types/numeric.dart';
import '../question_types/ordering.dart';

/// The votes of a choice item (T-LIVE-04/05): one row per option with a dot a vote ([VoteDots]), count and share of the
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
    this.otherCount,
    this.mineOther = false,
  });

  /// Id of the "Other" row in [counts] / [mine] (T-QST-13); never a real option id.
  static const otherId = '__other__';

  final List<ActivityOption> options;

  /// T-QST-13: votes for "Other" (an extra last row); null when the item does not offer it.
  final int? otherCount;

  /// The viewer chose "Other".
  final bool mineOther;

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
    final options = [...this.options, if (otherCount != null) ActivityOption(id: otherId, label: l10n.liveOtherOption)];
    final counts = {...this.counts, otherId: ?otherCount};
    final mine = {...this.mine, if (mineOther) otherId};
    final most = [for (final o in options) counts[o.id] ?? 0].fold(0, math.max);
    return Column(
      key: const ValueKey('vote-bars'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < options.length; i++)
          Builder(
            builder: (context) {
              final o = options[i];
              final isOther = o.id == otherId;
              final n = counts[o.id] ?? 0;
              final correct = showCorrect && o.isCorrect == true;
              final chosen = mine.contains(o.id);
              final pct = answered == 0 ? 0 : (n * 100 / answered).round();
              final letter = Text(
                isOther ? '…' : optionLetter(i),
                style: (big ? theme.textTheme.headlineSmall : theme.textTheme.titleMedium)?.copyWith(color: c.ink),
              );
              // One ruled row, no card: a thin line above, the votes as dots below. A screen reader gets one
              // label per row ("A. text, 3 · 42%, your choice, correct"); the dots and the count are drawn, not read.
              return Semantics(
                container: true,
                label: [
                  isOther
                      ? l10n.liveOtherOption
                      : (optionText(o.label, i) == null ? optionLetter(i) : '${optionLetter(i)}. ${optionText(o.label, i)}'),
                  l10n.liveVotes(n, pct),
                  if (chosen) l10n.liveYourChoice,
                  if (correct) l10n.liveCorrectAnswer,
                ].join(', '),
                child: ExcludeSemantics(
                  child: DecoratedBox(
                    key: ValueKey('bar-$i'),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: c.line, width: lw),
                        bottom: i == options.length - 1 ? BorderSide(color: c.line, width: lw) : BorderSide.none,
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: vpad),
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
                                    // Reserved height: an option without text (image only) keeps one text line,
                                    // and the choice / correct labels keep their line before they appear at
                                    // reveal, so revealing the answer does not push the rows below it.
                                    if (isOther ? o.label : optionText(o.label, i) case final text?)
                                      MathText(
                                        text,
                                        style: (big ? theme.textTheme.titleLarge : theme.textTheme.bodyLarge)?.copyWith(
                                          color: c.ink,
                                          fontWeight: chosen ? FontWeight.w700 : null,
                                        ),
                                      )
                                    else
                                      SizedBox(height: MediaQuery.textScalerOf(context).scale(25)),
                                    ConstrainedBox(
                                      constraints: BoxConstraints(minHeight: MediaQuery.textScalerOf(context).scale(19)),
                                      child: (chosen || correct)
                                          ? Wrap(
                                              spacing: 12,
                                              crossAxisAlignment: WrapCrossAlignment.center,
                                              children: [
                                                if (chosen)
                                                  Text(l10n.liveYourChoice, style: theme.textTheme.labelLarge?.copyWith(color: c.you)),
                                                // Correct is marked with a circled letter, an icon and a label, never by color alone.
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
                                            )
                                          : const SizedBox.shrink(),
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
                          // The reserved label line above already keeps the dots off the text.
                          SizedBox(height: big ? 8 : 4),
                          VoteDots(
                            key: ValueKey('bar-dots-$i'),
                            count: n,
                            most: most,
                            mine: chosen,
                            color: showCorrect && !correct ? c.muted : c.ink,
                            maxDot: big ? 18 : 12,
                            maxHeight: big ? 60 : 44,
                            gather: showCorrect,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// "A, C" / the text of an answer / the localized "Other" label with the student's words (T-QST-13),
/// as shown in answer lists. Callers pass [otherText] from l10n (e.g. `l10n.liveOtherWithText`) so the
/// label follows the interface locale instead of a hardcoded fallback.
String answerSummary(Answer a, ActivityItem? item, {required String Function(String text) otherText}) {
  if (a.text != null) return a.text!;
  if (a.number case final n?) return numberSummary(n, a.vars);
  if (a.order case final order?) {
    final text = {for (final c in item?.cards ?? const <OrderingStep>[]) c.id: c.text};
    return [for (final id in order) text[id] ?? item?.ordering?.textOf(id) ?? '?'].join(' → ');
  }
  if (a.point case final p?) return '(${(p.x * 100).round()}%, ${(p.y * 100).round()}%)';
  if (a.other != null) return otherText(a.other!);
  final opts = item?.options ?? const <ActivityOption>[];
  final letters = <String>[];
  for (var i = 0; i < opts.length; i++) {
    if (a.options.contains(opts[i].id)) letters.add(optionLetter(i));
  }
  return letters.isEmpty ? '–' : letters.join(', ');
}

/// T-QST-13: the free answers given with "Other", folded away until opened (console, projector, review).
/// Texts only — never who wrote them, so anonymous questions stay anonymous (D-05).
class OtherAnswers extends StatefulWidget {
  const OtherAnswers({super.key, required this.texts, this.count, this.initiallyOpen = false, this.large = false});

  final List<String> texts;

  /// The "Other" count from the statistics, shown in the title (the texts may still be loading); else the texts'.
  final int? count;
  final bool initiallyOpen;

  /// Projector size.
  final bool large;

  @override
  State<OtherAnswers> createState() => _OtherAnswersState();
}

class _OtherAnswersState extends State<OtherAnswers> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final style = widget.large ? theme.textTheme.titleLarge : theme.textTheme.bodyLarge;
    return Column(
      key: const ValueKey('other-answers'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: UButton.quiet(
            key: const ValueKey('other-answers-toggle'),
            onPressed: widget.texts.isEmpty ? null : () => setState(() => _open = !_open),
            icon: _open ? AppIcons.chevronUp : AppIcons.chevronDown,
            label: Text(l10n.liveOtherAnswers(widget.count ?? widget.texts.length)),
          ),
        ),
        if (_open)
          for (var i = 0; i < widget.texts.length; i++)
            DecoratedBox(
              key: ValueKey('other-answer-$i'),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: c.line, width: context.ruleWidth),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text(widget.texts[i], style: style),
              ),
            ),
      ],
    );
  }
}
