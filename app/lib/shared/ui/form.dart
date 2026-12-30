import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import 'choice.dart';
import 'field.dart';
import 'keep_clear.dart';
import 'surfaces.dart';

/// Marks what stands in a [UFormColumn]: switch and check rows there take the label style and the text indent of the fields.
class UFormScope extends InheritedWidget {
  const UFormScope({super.key, required super.child});

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<UFormScope>() != null;

  @override
  bool updateShouldNotify(UFormScope oldWidget) => false;
}

/// Tells the slots of a [UFormColumn] apart without using the child's own key twice.
class _SlotKey extends ValueKey<Key> {
  const _SlotKey(super.value);
}

/// The parts of a form under each other, with the one vertical rhythm of the app: 16 between fields, 24 before and after a
/// [UFormGroup]. Leave a child out instead of passing an empty one, which would still get its gap.
class UFormColumn extends StatelessWidget {
  const UFormColumn({super.key, required this.children});

  final List<Widget> children;

  static bool _row(Widget w) => w is UFormRow;

  static double _gap(Widget above, Widget below) => above is UFormGroup || below is UFormGroup
      ? AppSpacing.xl
      // These rows have a margin of 12 above and below their text.
      : _row(above) && _row(below)
      ? 0
      : _row(above) || _row(below)
      ? AppSpacing.xs
      : AppSpacing.lg;

  double _above(int i) => i == 0 ? 0 : _gap(children[i - 1], children[i]);

  @override
  Widget build(BuildContext context) => UFormScope(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, w) in children.indexed)
          Padding(
            key: w.key == null ? null : _SlotKey(w.key!),
            padding: EdgeInsets.only(top: _above(i)),
            child: w,
          ),
      ],
    ),
  );
}

/// Short fields side by side in equal shares, or one under the other where a share would be narrower than [minWidth].
class UFieldRow extends StatelessWidget {
  const UFieldRow({super.key, this.minWidth = 152, required this.children});

  /// A date and its icon on one line at text scale 1; large text needs more.
  final double minWidth;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final share = (box.maxWidth - AppSpacing.md * (children.length - 1)) / children.length;
      if (share < MediaQuery.textScalerOf(context).scale(minWidth)) return UFormColumn(children: children);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, w) in children.indexed) ...[if (i > 0) const SizedBox(width: AppSpacing.md), Expanded(child: w)],
        ],
      );
    },
  );
}

/// Fields that belong together, under a heading. In a [UFormColumn] it stands 24 clear of what is around it.
class UFormGroup extends StatelessWidget {
  const UFormGroup({super.key, required this.title, this.action, this.hint, this.children = const []});

  final String title;

  /// A quiet button beside the heading (add an attachment).
  final Widget? action;
  final String? hint;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final heading = SelectionContainer.disabled(
      child: Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        UTextAction(text: heading, action: action),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xs),
            child: Text(hint!, style: Theme.of(context).textTheme.bodyMedium!.tinted(context.appColors.muted)),
          ),
        if (children.isNotEmpty) const SizedBox(height: AppSpacing.md),
        if (children.isNotEmpty) UFormColumn(children: children),
      ],
    );
  }
}

/// A control that is not a box of its own (a [USegmented], a stepper, a slider) with the label, helper and error text of a
/// field: same styles, same indent, same gaps.
class UFieldFrame extends StatelessWidget {
  const UFieldFrame({
    super.key,
    this.label,
    this.helper,
    this.helperKey,
    this.help,
    this.error,
    this.errorKey,
    this.note,
    this.required = false,
    this.enabled = true,
    required this.child,
  });

  final String? label;
  final String? helper;
  final Key? helperKey;

  /// In place of [helper] where the text is more than a string.
  final Widget? help;
  final String? error;
  final Key? errorKey;

  /// A second, smaller line below.
  final Widget? note;
  final bool required;
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final below = error ?? helper;
    final style = uFieldLabelStyle(context, error: error != null, enabled: enabled);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(uFieldIndent, 0, uFieldIndent, AppSpacing.xs),
            child: required ? URequiredLabel(label!, style: style) : SelectionContainer.disabled(child: Text(label!, style: style)),
          ),
        child,
        if (below != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(uFieldIndent, AppSpacing.xs, uFieldIndent, 0),
            child: Text(
              below,
              key: error == null ? helperKey : errorKey,
              style: Theme.of(context).textTheme.bodyMedium!.tinted(error == null ? c.muted : c.danger),
            ),
          ),
        if (help != null && error == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(uFieldIndent, AppSpacing.xs, uFieldIndent, 0),
            child: DefaultTextStyle.merge(style: Theme.of(context).textTheme.bodyMedium!.tinted(c.muted), child: help!),
          ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(uFieldIndent, AppSpacing.xs, uFieldIndent, 0),
            child: DefaultTextStyle.merge(style: Theme.of(context).textTheme.bodySmall!.tinted(c.muted), child: note!),
          ),
      ],
    );
  }
}

/// The buttons that end a form, at its end edge: leaving first, the main action last. They wrap where they do not fit.
class UFormActions extends StatelessWidget {
  const UFormActions({super.key, required this.children, this.note});

  final List<Widget> children;

  /// Under the buttons: why one is disabled, what a draft is. Brings its own gap.
  final Widget? note;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Align(
        alignment: AlignmentDirectional.centerEnd,
        heightFactor: 1,
        child: UKeepClear(
          child: Wrap(alignment: WrapAlignment.end, spacing: AppSpacing.sm, runSpacing: AppSpacing.sm, children: children),
        ),
      ),
      ?note,
    ],
  );
}

/// An error of several fields together, under them where the error of one field would be.
class UFormError extends StatelessWidget {
  const UFormError(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: uFieldIndent),
    child: Text(message, style: Theme.of(context).textTheme.bodyMedium!.tinted(context.appColors.danger)),
  );
}
