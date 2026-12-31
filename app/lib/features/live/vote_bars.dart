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
                style: (big ? theme.textTheme.headlineSmall : theme.textTheme.titleMedium)?.copyWith(color: chosen ? c.accent : c.ink),
              );
              // One ruled row, no card: a thin line above, the share as a 4px bar below. A screen reader gets one
              // label per row ("A. text, 3 · 42%, your choice, correct"); the bar and the count are drawn, not read.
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
                    // A Stack, not IntrinsicHeight: a typeset formula cannot be asked for its intrinsic height.
                    child: Stack(
                      children: [
                        // The viewer's own choice: a 3px accent line on the left.
                        if (chosen) PositionedDirectional(start: 0, top: 0, bottom: 0, width: 3, child: ColoredBox(color: c.accent)),
                        Padding(
                          padding: EdgeInsetsDirectional.fromSTEB((chosen ? 9 : 12) + 3, vpad, 12, vpad),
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
                                              color: chosen ? c.accent : c.ink,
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
                                                      Text(
                                                        l10n.liveYourChoice,
                                                        style: theme.textTheme.labelLarge?.copyWith(color: c.accent),
                                                      ),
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
                                  // Grows with the text scale (projector); wraps only where it would take over a narrow row.
                                  Container(
                                    constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.45),
                                    padding: const EdgeInsetsDirectional.only(start: 12),
                                    child: Text(
                                      l10n.liveVotes(n, pct),
                                      key: ValueKey('bar-count-$i'),
                                      textAlign: TextAlign.end,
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
                      ],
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
