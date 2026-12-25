import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../exam/exam_models.dart';

bool _composing(TextEditingController c) => c.value.composing.isValid && !c.value.composing.isCollapsed;

/// The keyboard of one row to grade. Enter / Shift+Enter in its score ask [onStep] for the next / previous score, and so does
/// Tab (where [tabSteps]). The row's other controls (an image, "full marks") are left out of that round, so they are reached
/// with ← and → from the ends of the score, as in the cells of a table.
class ScoreRow extends StatefulWidget {
  const ScoreRow({
    super.key,
    required this.id,
    required this.controller,
    required this.rows,
    required this.tabSteps,
    required this.onStep,
    required this.child,
  });

  final String id;
  final TextEditingController controller;

  /// The rows built right now, by response id; this one adds and removes itself.
  final Map<String, ScoreRowState> rows;
  final bool tabSteps;

  /// False when there is no score that way ([back]: before this one).
  final bool Function(String id, {required bool back, required bool enter}) onStep;
  final Widget child;

  static ScoreRowState of(BuildContext context) => context.findAncestorStateOfType<ScoreRowState>()!;

  @override
  State<ScoreRow> createState() => ScoreRowState();
}

class ScoreRowState extends State<ScoreRow> {
  final row = FocusNode(debugLabel: 'ScoreRow', canRequestFocus: false, skipTraversal: true);
  final score = FocusNode(debugLabel: 'ScoreRow score');
  final full = FocusNode(debugLabel: 'ScoreRow full marks', skipTraversal: true);

  @override
  void initState() {
    super.initState();
    widget.rows[widget.id] = this;
  }

  @override
  void didUpdateWidget(ScoreRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id == widget.id) return;
    if (oldWidget.rows[oldWidget.id] == this) oldWidget.rows.remove(oldWidget.id);
    widget.rows[widget.id] = this;
  }

  @override
  void dispose() {
    if (widget.rows[widget.id] == this) widget.rows.remove(widget.id);
    row.dispose();
    score.dispose();
    full.dispose();
    super.dispose();
  }

  /// Puts the cursor in the score with its text selected, ready to be typed over.
  void take() {
    final c = widget.controller;
    c.selection = TextSelection(baseOffset: 0, extentOffset: c.text.length);
    score.requestFocus();
  }

  void enter() {
    // This Enter picks a word of the input method.
    if (_composing(widget.controller)) return;
    widget.onStep(widget.id, back: HardwareKeyboard.instance.isShiftPressed, enter: true);
  }

  /// What can have the focus in this row, in reading order. An answer's text is there to be read, not a stop.
  List<FocusNode> get _stops =>
      [
        for (final n in row.descendants)
          if (n.canRequestFocus && n.context != null && (!n.skipTraversal || n == full)) n,
      ]..sort(
        (a, b) => a.rect.top == b.rect.top || a.rect.overlaps(b.rect.translate(a.rect.left - b.rect.left, 0))
            ? a.rect.left.compareTo(b.rect.left)
            : a.rect.top.compareTo(b.rect.top),
      );

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = HardwareKeyboard.instance;
    if (k.isControlPressed || k.isMetaPressed || k.isAltPressed) return KeyEventResult.ignored;
    final c = widget.controller;
    final typing = score.hasFocus;
    final key = e.logicalKey;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      // Holding Enter is one Enter; the first one comes through the field's own action.
      return typing && e is KeyRepeatEvent ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    // The input method uses these keys too: they are its own, not the page's.
    if (typing && _composing(c)) {
      return key == LogicalKeyboardKey.tab ? KeyEventResult.skipRemainingHandlers : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.tab && widget.tabSteps) {
      final back = k.isShiftPressed;
      if (!typing) {
        // From a control before (after) the score, the next (previous) score is this row's own.
        final stops = _stops;
        final before = stops.indexWhere((n) => n.hasFocus) < stops.indexOf(score);
        if (before != back) {
          take();
          return KeyEventResult.handled;
        }
      }
      return widget.onStep(widget.id, back: back, enter: false) ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if ((key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.arrowLeft) && !k.isShiftPressed) {
      final right = key == LogicalKeyboardKey.arrowRight;
      if (typing && (!c.selection.isCollapsed || c.selection.baseOffset != (right ? c.text.length : 0))) return KeyEventResult.ignored;
      final stops = _stops;
      final at = stops.indexWhere((n) => n.hasFocus);
      final to = at + (right ? 1 : -1);
      if (at < 0 || to < 0 || to >= stops.length) return KeyEventResult.ignored;
      stops[to] == score ? take() : stops[to].requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Focus(focusNode: row, onKeyEvent: _onKey, child: widget.child);
}

/// The score of a [ScoreRow] and its "full marks" button. Typing rebuilds this alone.
class ScoreField extends StatelessWidget {
  const ScoreField({
    super.key,
    required this.id,
    required this.who,
    required this.controller,
    required this.points,
    required this.enabled,
    required this.last,
    required this.onChanged,
    this.serverError,
  });

  final String id;

  /// Names the button for screen readers: a list of students has one on every row.
  final String who;
  final TextEditingController controller;
  final double? points;
  final bool enabled;

  /// No score after this one: the phone keyboard says "done" instead of "next".
  final bool last;

  /// Validation key of the server.
  final String? serverError;

  /// The teacher set this score (by typing or with the button).
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final row = ScoreRow.of(context);
    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 120,
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final error = parseScore(controller.text, max: points).error ?? serverError;
              return UTextField(
                key: ValueKey('grade-$id'),
                controller: controller,
                focusNode: row.score,
                enabled: enabled,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                textInputAction: last ? TextInputAction.done : TextInputAction.next,
                onEditingComplete: row.enter,
                suffixText: '/ ${formatScore(points)}',
                error: error == null ? null : ErrorCodeMapper.field(l10n, error),
                onChanged: (_) => onChanged(),
              );
            },
          ),
        ),
        // Words, not the double check (that icon is "mark all read" elsewhere).
        UButton.quiet(
          key: ValueKey('grade-full-$id'),
          compact: true,
          focusNode: row.full,
          semanticLabel: who,
          onPressed: !enabled || points == null
              ? null
              : () {
                  controller.text = formatScore(points);
                  onChanged();
                  // Pressed with the keyboard: back to the score, so that Enter goes on from there.
                  if (row.full.hasPrimaryFocus) row.take();
                },
          label: Text(l10n.gradingFullMarks),
        ),
      ],
    );
  }
}
