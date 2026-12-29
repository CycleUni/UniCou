import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../math/math_text.dart';
import '../ui/ui.dart';
import 'class_dots.dart';

/// The button at the foot of a class page: round, as large as a thumb. Filled in orange it is the one thing to do now;
/// [ClassButton.outline] is a way on when there is nothing left to do.
class ClassButton extends StatelessWidget {
  const ClassButton({super.key, required this.label, required this.onPressed, this.busy = false, this.height = ClassMetrics.button})
    : filled = true;

  const ClassButton.outline({super.key, required this.label, required this.onPressed, this.height = ClassMetrics.buttonLow})
    : filled = false,
      busy = false;

  final String label;
  final FutureOr<void> Function()? onPressed;

  /// On its way: the label says so, and presses are ignored.
  final bool busy;
  final double height;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return UTappable(
      onTap: onPressed,
      busy: busy,
      focusRing: false,
      builder: (context, states) {
        final off = onPressed == null;
        final ground = !filled
            ? c.paper
            : off
            ? c.card
            : c.you;
        final ink = !filled
            ? c.ink
            : off
            ? c.muted
            : AppTokens.onYou;
        final face = Container(
          constraints: BoxConstraints(minHeight: height),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          decoration: BoxDecoration(
            color: states.contains(WidgetState.pressed) || states.contains(WidgetState.hovered) ? uPressedGround(ground, ink) : ground,
            borderRadius: BorderRadius.circular(height / 2),
            border: filled ? null : Border.all(color: c.lineStrong, width: 1.5),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: AppTypography.numeralStyle(
              filled
                  ? height > 60
                        ? 20
                        : 19
                  : 17,
              ink,
            ),
          ),
        );
        return states.contains(WidgetState.focused) ? UFocusRing(radius: height / 2, solid: true, child: face) : face;
      },
    );
  }
}

/// A round button beside a [ClassButton], for what the student may want at any time.
class ClassRoundButton extends StatelessWidget {
  const ClassRoundButton({super.key, required this.icon, required this.tooltip, required this.onPressed, this.size = 60});

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return UTappable(
      onTap: onPressed,
      tooltip: tooltip,
      focusRing: false,
      builder: (context, states) {
        final face = Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: states.contains(WidgetState.pressed) || states.contains(WidgetState.hovered) ? uPressedGround(c.paper, c.ink) : null,
            border: Border.all(color: c.lineStrong, width: 1.5),
          ),
          child: Icon(icon, size: AppIconSize.xl, color: c.ink),
        );
        return states.contains(WidgetState.focused) ? UFocusRing(radius: size / 2, child: face) : face;
      },
    );
  }
}

/// Small ways on under the last button, side by side in the middle.
class ClassLinks extends StatelessWidget {
  const ClassLinks({super.key, required this.links});

  final List<({Key key, String label, VoidCallback? onPressed})> links;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      children: [
        for (final l in links)
          UTappable(
            key: l.key,
            onTap: l.onPressed,
            builder: (context, _) => ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(l.label, style: AppTypography.numeralStyle(15, context.appColors.ink, height: 1.4)),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// An option's text in two parts: what stands in brackets at its end is the smaller second line.
({String text, String? gloss}) splitGloss(String label) {
  // Round brackets, full and half width.
  final m = RegExp('^(.*\\S)\\s*[\uff08(]([^\uff08\uff09()]+)[)\uff09]\$').firstMatch(label.trim());
  return m == null || mayHaveMath(label) ? (text: label.trim(), gloss: null) : (text: m[1]!, gloss: m[2]);
}

/// One option of a question: its letter in a ring on a panel. Chosen, the panel turns white and the letter's ring fills.
/// Where several can be chosen the ring is a square.
class ClassOption extends StatelessWidget {
  const ClassOption({
    super.key,
    required this.letter,
    required this.text,
    required this.spoken,
    required this.selected,
    required this.multi,
    required this.onTap,
    this.picture,
  });

  final String letter;

  /// Null when the option is only its letter.
  final String? text;
  final String spoken;
  final bool selected;
  final bool multi;
  final VoidCallback? onTap;
  final Widget? picture;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final parts = splitGloss(text ?? '');
    final ink = selected ? c.onAccent : c.ink;
    final soft = selected ? AppTokens.light.muted : c.muted;
    final long = parts.text.runes.length > 24;
    return Padding(
      padding: const EdgeInsets.only(bottom: ClassMetrics.panelGap),
      child: Semantics(
        container: true,
        inMutuallyExclusiveGroup: multi ? null : true,
        checked: selected,
        child: UTappable(
          button: false,
          onTap: onTap,
          semanticLabel: spoken,
          excludeChildSemantics: true,
          focusRing: false,
          builder: (context, states) {
            final ground = selected ? c.ink : c.card;
            final face = AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.fast,
              constraints: const BoxConstraints(minHeight: ClassMetrics.panelHeight),
              padding: const EdgeInsets.symmetric(horizontal: ClassMetrics.panelSide, vertical: 12),
              decoration: BoxDecoration(
                color: states.contains(WidgetState.pressed) ? uPressedGround(ground, ink) : ground,
                borderRadius: BorderRadius.circular(ClassMetrics.panel),
              ),
              child: Row(
                children: [
                  Container(
                    width: ClassMetrics.letter,
                    height: ClassMetrics.letter,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected ? c.you : null,
                      borderRadius: BorderRadius.circular(multi ? AppRadius.card : ClassMetrics.letter / 2),
                      border: selected ? null : Border.all(color: c.lineStrong, width: 2),
                    ),
                    child: Text(
                      letter,
                      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                      style: AppTypography.numeralStyle(17, selected ? AppTokens.onYou : c.ink, height: 1),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (parts.text.isNotEmpty)
                          MathText(parts.text, style: AppTypography.numeralStyle(long ? 17 : 19, ink, height: long ? 1.35 : 1.25)),
                        if (parts.gloss != null)
                          Text(parts.gloss!, style: AppTypography.textTheme(c.palette).bodyMedium!.copyWith(color: soft, height: 1.3)),
                      ],
                    ),
                  ),
                  if (picture != null) ...[const SizedBox(width: 12), picture!],
                ],
              ),
            );
            return states.contains(WidgetState.focused) ? UFocusRing(radius: ClassMetrics.panel, child: face) : face;
          },
        ),
      ),
    );
  }
}

/// One option when the answer is out: how many chose it, a dot each. The right one is the white panel with a check.
class ClassResult extends StatelessWidget {
  const ClassResult({
    super.key,
    required this.letter,
    required this.text,
    required this.spoken,
    required this.count,
    required this.most,
    required this.correct,
    required this.mine,
    required this.yours,
    this.countKey,
    this.correctKey,
  });

  final String letter;
  final String? text;
  final String spoken;
  final int count;

  /// The largest count among the options: the dots of all are the same size.
  final int most;
  final bool correct;
  final bool mine;

  /// "You", beside the count of what the viewer chose.
  final String yours;
  final Key? countKey;
  final Key? correctKey;

  static const _mark = 28.0;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final ink = correct ? c.onAccent : c.ink;
    TextStyle bold(double size, Color color) => AppTypography.numeralStyle(size, color, height: 1.4);
    return Padding(
      padding: const EdgeInsets.only(bottom: ClassMetrics.panelGap),
      child: Semantics(
        container: true,
        label: spoken,
        excludeSemantics: true,
        child: Container(
          padding: const EdgeInsets.fromLTRB(ClassMetrics.panelSide, 16, ClassMetrics.panelSide, ClassMetrics.panelEnd),
          decoration: BoxDecoration(color: correct ? c.ink : c.card, borderRadius: BorderRadius.circular(ClassMetrics.panel)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: _mark,
                    height: correct ? _mark : null,
                    child: correct
                        ? DecoratedBox(
                            key: correctKey,
                            decoration: BoxDecoration(color: c.onAccent, shape: BoxShape.circle),
                            child: Icon(AppIcons.check, size: 18, color: c.ink),
                          )
                        : Center(
                            child: Text(letter, textScaler: TextScaler.noScaling, style: bold(18, c.muted)),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: MathText(text == null ? letter : splitGloss(text!).text, style: bold(18, ink))),
                  if (mine) ...[const SizedBox(width: 8), Text(yours, style: bold(14, correct ? c.onAccent : c.you))],
                  const SizedBox(width: 8),
                  Text('$count', key: countKey, style: bold(18, ink)),
                ],
              ),
              const SizedBox(height: ClassMetrics.panelGap),
              // A row stays where nobody chose it.
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: ClassMetrics.voteDot),
                child: VoteDots(
                  count: count,
                  most: math.max(1, most),
                  mine: mine,
                  color: correct ? c.onAccent : c.muted,
                  maxDot: ClassMetrics.voteDot,
                  maxHeight: ClassMetrics.lineHeight,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The figures of a code as the class's dots: a ring to fill for each, white once it is typed. The next one is the viewer's.
class ClassCode extends StatelessWidget {
  const ClassCode({super.key, required this.text, required this.length});

  final String text;
  final int length;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return LayoutBuilder(
      builder: (context, box) {
        final gap = box.maxWidth < 300 ? 8.0 : 12.0;
        final size = math.min(56.0, (box.maxWidth - gap * (length - 1)) / length);
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: gap,
          children: [
            for (var i = 0; i < length; i++)
              Container(
                key: ValueKey('code-cell-$i'),
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i < text.length ? c.ink : null,
                  border: i < text.length
                      ? null
                      : Border.all(color: i == text.length ? c.you : c.lineStrong, width: i == text.length ? 4 : 2),
                ),
                // Cells only draw what the field over them holds: no selection of their own.
                child: SelectionContainer.disabled(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(i < text.length ? text[i] : ' ', style: AppTypography.numeralStyle(26, c.onAccent, height: 1.2)),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
