import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../math/math_text.dart';
import '../ui/ui.dart';
import 'class_panels.dart';

/// Given by the frame around a page the class is on together: nothing of the frame is left on screen, and [onBack] leads out
/// to it (the course's other pages, or the page before).
class ClassFocus extends InheritedWidget {
  const ClassFocus({super.key, required this.name, required this.onBack, required super.child});

  /// What the page is called while it has nothing of its own to say ([ClassPage.around]).
  final String name;

  final VoidCallback onBack;

  static ClassFocus? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ClassFocus>();

  @override
  bool updateShouldNotify(ClassFocus oldWidget) => true;
}

/// A page the class is on together: a line of where one is, one large sentence, what the class is doing, and at the foot the
/// one thing to press. No tabs, no cards of other things.
///
/// The foot stays under the thumb on a phone. Where there is no thumb or no room (a wide window, a phone on its side), it
/// follows the page.
class ClassPage extends StatelessWidget {
  const ClassPage({
    super.key,
    required this.name,
    this.state,
    this.notices = const [],
    required this.children,
    this.foot,
    this.links,
    this.scroll,
  }) : whole = null;

  /// Something with a layout of its own, under the same head.
  const ClassPage.around({super.key, required Widget this.whole})
    : name = null,
      state = null,
      notices = const [],
      children = const [],
      foot = null,
      links = null,
      scroll = null;

  /// What this is, next to the way back.
  final String? name;

  /// How it stands: the time left, "answers shown".
  final Widget? state;

  /// Only what went wrong or cannot wait, under the head.
  final List<Widget> notices;
  final List<Widget> children;
  final Widget? foot;

  /// Small ways on, at the very end.
  final ClassLinks? links;
  final ScrollController? scroll;
  final Widget? whole;

  static const _low = 480.0;
  static const _wide = 600.0;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final size = MediaQuery.sizeOf(context);
    final pinned = size.height >= _low && size.width < _wide;
    final links = this.links == null || this.links!.links.isEmpty ? null : this.links;
    final foot = this.foot == null && links == null
        ? null
        : UKeepClear(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                ClassMetrics.side,
                pinned ? AppSpacing.md : AppSpacing.xl,
                ClassMetrics.side,
                math.max(links == null ? ClassMetrics.foot : ClassMetrics.footLinks, MediaQuery.paddingOf(context).bottom + AppSpacing.sm),
              ),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [?this.foot, ?links]),
            ),
          );
    return ColoredBox(
      color: c.paper,
      child: SafeArea(
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: ClassMetrics.width),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Head(name: name ?? ClassFocus.maybeOf(context)?.name ?? '', state: state),
                Expanded(
                  child:
                      whole ??
                      SingleChildScrollView(
                        controller: scroll,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [...notices, ...children, if (!pinned) ?foot],
                        ),
                      ),
                ),
                if (pinned) ?foot,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Head extends StatelessWidget {
  const _Head({required this.name, required this.state});

  final String name;
  final Widget? state;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final focus = ClassFocus.maybeOf(context);
    return SelectionContainer.disabled(
      child: LayoutBuilder(
        builder: (context, box) => ConstrainedBox(
          constraints: const BoxConstraints(minHeight: ClassMetrics.head),
          child: Row(
            children: [
              if (focus == null)
                const SizedBox(width: ClassMetrics.textSide)
              else
                UTappable(
                  key: const ValueKey('class-back'),
                  onTap: focus.onBack,
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  builder: (context, _) => SizedBox(
                    width: 44,
                    height: 48,
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(start: ClassMetrics.headInset),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Icon(AppIcons.chevronLeft, size: 26, color: c.ink),
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.numeralStyle(17, c.ink, height: 1.4),
                  ),
                ),
              ),
              if (state != null) ...[
                const SizedBox(width: 12),
                // Large text on a small phone turns the line instead of running off the page.
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth / 2),
                  child: DefaultTextStyle.merge(
                    textAlign: TextAlign.end,
                    style: AppTypography.textTheme(c.palette).bodyMedium!.copyWith(fontSize: 15, color: c.muted),
                    child: state!,
                  ),
                ),
              ],
              const SizedBox(width: ClassMetrics.side),
            ],
          ),
        ),
      ),
    );
  }
}

/// The one large sentence of a [ClassPage], in the heading serif. A long question steps down in size, and past a few lines
/// is set as text to be read.
class ClassTitle extends StatelessWidget {
  const ClassTitle(
    this.text, {
    super.key,
    this.textKey,
    this.size = 34,
    this.side = ClassMetrics.textSide,
    this.question = false,
    this.largest = 33,
  });

  final String text;
  final Key? textKey;
  final double size;
  final double side;

  /// What the teacher typed, of any length and with formulas, rather than one of the app's own lines.
  final bool question;

  /// A question among others is not the page's headline.
  final double largest;

  /// By how much room the text takes: a Latin letter is about half as wide as a Chinese character.
  static double sizeOf(String text) => switch (text.runes.fold(0.0, (n, r) => n + (r < 0x2e80 ? 0.55 : 1))) {
    <= 22 => 33,
    <= 40 => 27,
    <= 72 => 22,
    _ => 18,
  };

  // Corner, double corner, round, double angle, angle and square brackets, and the double quote.
  static const _openers = '\u300c\u300e\uff08\u300a\u3008\u3010\u201c';
  // Comma, full stop, semicolon, colon, question and exclamation mark, and the comma of a list.
  static final _pause = RegExp('[\uff0c\u3002\uff1b\uff1a\uff1f\uff01\u3001]');

  /// A short question that needs a second line turns at a space or a pause, not in the middle of a word.
  static String _turned(String text, double width, TextStyle style, TextScaler scaler) {
    double wide(String s) {
      final p = TextPainter(
        text: TextSpan(text: s, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final w = p.width;
      p.dispose();
      return w;
    }

    if (text.contains('\n') || wide(text) <= width || wide(text) > width * 2) return text;
    String? best;
    var least = double.infinity;
    for (var i = 1; i < text.length - 1; i++) {
      final space = text[i] == ' ';
      if (!space && !_pause.hasMatch(text[i])) continue;
      final first = text.substring(0, space ? i : i + 1), rest = text.substring(i + 1).trimLeft();
      if (rest.isEmpty) continue;
      final a = wide(first), b = wide(rest);
      if (a > width || b > width || (a - b).abs() >= least) continue;
      least = (a - b).abs();
      best = '$first\n$rest';
    }
    // One word left over is worse than a turn in the wrong place.
    return best == null || least > width * 0.55 ? text : best;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final size = question ? math.min(largest, sizeOf(text)) : this.size;
    final style = size > 20
        ? AppTypography.serifStyle(size, c.ink, height: question ? 1.35 : 1.25)
        : AppTypography.textTheme(c.palette).bodyLarge!.copyWith(fontSize: size, height: 1.6);
    return Padding(
      padding: EdgeInsets.fromLTRB(side, size > 35 ? AppSpacing.lg : ClassMetrics.titleTop, side, 0),
      child: Semantics(
        header: true,
        child: mayHaveMath(text)
            ? MathText(text, textKey: textKey, style: style)
            : LayoutBuilder(builder: (context, box) => _plain(box.maxWidth, size, style, MediaQuery.textScalerOf(context))),
      ),
    );
  }

  Widget _plain(double width, double size, TextStyle style, TextScaler scaler) {
    if (!question) {
      // One of the app's own short lines stays one line where a little less does it.
      final p = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final fit = width / p.width;
      p.dispose();
      return Text(
        text,
        key: textKey,
        style: fit < 1 && fit >= 0.75 ? style.copyWith(fontSize: (size * fit).floorToDouble()) : style,
      );
    }
    final shown = size > 26 ? _turned(text, width, style, scaler) : text;
    // An opening bracket is half empty: it hangs out, so that the letters below each other line up.
    if (text.isEmpty || size <= 20 || !_openers.contains(text[0])) {
      return Text(shown, key: textKey, style: style, semanticsLabel: shown == text ? null : text);
    }
    final out = scaler.scale(size) * 0.42;
    var turn = shown.indexOf('\n');
    if (turn < 0) {
      final p = TextPainter(
        text: TextSpan(text: shown, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout(maxWidth: width + out);
      turn = p.getLineBoundary(const TextPosition(offset: 0)).end;
      p.dispose();
    }
    final rest = shown.substring(turn).trimLeft();
    return Semantics(
      key: textKey,
      label: text,
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Transform.translate(
            offset: Offset(-out, 0),
            child: Text(shown.substring(0, turn), softWrap: false, overflow: TextOverflow.visible, style: style),
          ),
          if (rest.isNotEmpty) Text(rest, style: style),
        ],
      ),
    );
  }
}

/// The lines under a [ClassTitle].
class ClassLine extends StatelessWidget {
  const ClassLine(this.text, {super.key, this.strong = false, this.center = false, this.top = 0});

  final String text;

  /// White and bold: what the student should take from it.
  final bool strong;
  final bool center;
  final double top;

  static TextStyle style(BuildContext context, {bool strong = false}) {
    final c = context.appColors;
    return AppTypography.textTheme(c.palette).bodyMedium!.copyWith(
      fontSize: strong ? 18 : 16,
      height: 1.4,
      fontWeight: strong ? FontWeight.w700 : FontWeight.w400,
      color: strong ? c.ink : c.muted,
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(ClassMetrics.textSide, top, ClassMetrics.textSide, 0),
    child: Text(
      text,
      textAlign: center ? TextAlign.center : null,
      style: style(context, strong: strong),
    ),
  );
}

/// The gap above the picture of the page, wide where the screen has the height for it.
class ClassGap extends StatelessWidget {
  const ClassGap({super.key});

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    return SizedBox(
      height: height >= 780
          ? 64
          : height >= 680
          ? 40
          : 24,
    );
  }
}

/// Something else the class is asked for while the page is up (a sheet to sign): one line, all of it to press.
class ClassNotice extends StatelessWidget {
  const ClassNotice({super.key, required this.text, required this.action, required this.onPressed, this.buttonKey});

  final String text;
  final String action;
  final VoidCallback onPressed;
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(ClassMetrics.side, 8, ClassMetrics.side, 0),
      child: UTappable(
        key: buttonKey,
        onTap: onPressed,
        focusRing: false,
        builder: (context, states) {
          final face = Container(
            constraints: const BoxConstraints(minHeight: ClassMetrics.buttonLow),
            padding: const EdgeInsets.symmetric(horizontal: ClassMetrics.panelSide, vertical: 12),
            decoration: BoxDecoration(
              color: states.contains(WidgetState.pressed) ? uPressedGround(c.card, c.ink) : c.card,
              borderRadius: BorderRadius.circular(ClassMetrics.panel),
            ),
            child: Row(
              children: [
                Expanded(child: Text(text, style: ClassLine.style(context).copyWith(fontSize: 15))),
                const SizedBox(width: 12),
                Text(action, style: AppTypography.numeralStyle(15, c.ink, height: 1.4)),
                Icon(AppIcons.chevronRight, size: AppIconSize.md, color: c.ink),
              ],
            ),
          );
          return states.contains(WidgetState.focused) ? UFocusRing(radius: ClassMetrics.panel, child: face) : face;
        },
      ),
    );
  }
}
