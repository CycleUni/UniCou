import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/theme/ui_metrics.dart';
import '../../l10n/gen/app_localizations.dart';
import 'menu.dart';
import 'selection.dart';
import 'tappable.dart';

/// D51: the required-field mark: the label followed by a danger-coloured asterisk. Screen readers
/// hear the label plus the localized "required" instead of the asterisk. Used by every field with
/// `required: true`, and directly above custom controls that are not fields.
class URequiredLabel extends StatelessWidget {
  const URequiredLabel(this.label, {super.key, this.style});

  final String label;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    // A field label is chrome, not content: never selectable, never I-beam.
    return SelectionContainer.disabled(
      child: Semantics(
        label: l10n == null ? label : '$label, ${l10n.formRequired}',
        excludeSemantics: true,
        child: Text.rich(
          TextSpan(
            text: label,
            children: [
              TextSpan(
                text: ' *',
                style: TextStyle(color: c.danger, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          style: style,
        ),
      ),
    );
  }
}

/// Where the text of a field starts and ends: its value, label, helper, counter and error. Labels of controls that are not
/// boxes and the rows of a form keep to it too.
const uFieldIndent = AppSpacing.md;

/// The label of a field, a switch in a form and a segmented control.
TextStyle uFieldLabelStyle(BuildContext context, {bool error = false, bool focused = false, bool enabled = true}) {
  final c = context.appColors;
  return Theme.of(context).textTheme.bodyMedium!.tinted(
    error
        ? c.danger
        : !enabled
        ? c.muted
        : focused
        ? c.accent
        : c.ink,
  );
}

/// The decorator draws a floating label at this scale.
const _labelScale = 0.75;
const _labelLine = 1.3;

/// Room for the half of the label that stands above the box: the decorator paints it outside its own bounds, where it would
/// touch what is above or be cut by a scroll view.
class UFieldLabelRoom extends StatelessWidget {
  const UFieldLabelRoom({super.key, required this.label, required this.child});

  final String? label;
  final Widget child;

  @override
  Widget build(BuildContext context) => label == null
      ? child
      : Padding(
          padding: EdgeInsets.only(
            top: (MediaQuery.textScalerOf(context).scale(Theme.of(context).textTheme.bodyMedium!.fontSize!) * _labelLine / 2)
                .ceilToDouble(),
          ),
          child: child,
        );
}

/// Everything a UniCou field draws around its text, one look for every kind: a box as high as a button, 1px frame (2px accent
/// when focused, danger on error), the label always on its top line, helper, counter or error text below. Built from the
/// tokens directly, never from the engine's default input look.
InputDecoration uFieldDecoration(
  BuildContext context, {
  String? label,
  String? hint,
  String? helper,
  String? error,
  IconData? prefixIcon,
  Widget? suffixIcon,
  String? prefixText,
  String? suffixText,
  bool showCounter = true,
  int? helperMaxLines,
  bool required = false,
  bool enabled = true,
}) {
  final c = context.appColors;
  final lw = context.ui.lineWidth;
  final text = Theme.of(context).textTheme;
  OutlineInputBorder edge(Color color, double w) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(AppRadius.input),
    borderSide: BorderSide(color: color, width: w),
  );
  TextStyle labelStyle(Set<WidgetState> s) {
    final style = uFieldLabelStyle(context, error: error != null, focused: s.contains(WidgetState.focused), enabled: enabled);
    return style.copyWith(fontSize: style.fontSize! / _labelScale, height: _labelLine);
  }

  // One line of text makes the box exactly as high as a touch target.
  final line = text.bodyLarge!.fontSize! * text.bodyLarge!.height!;
  return InputDecoration(
    // D51: a required field's label carries the asterisk mark (URequiredLabel). The label is
    // chrome, so it is a widget wrapped out of the text selection (labelText could not be);
    // the decorator still applies floatingLabelStyle to it. One line, smaller where the box is too narrow for it.
    label: label == null
        ? null
        : FittedBox(
            fit: BoxFit.scaleDown,
            child: required ? URequiredLabel(label) : SelectionContainer.disabled(child: Text(label, maxLines: 1)),
          ),
    floatingLabelBehavior: FloatingLabelBehavior.always,
    enabled: enabled,
    hintText: hint,
    helperText: helper,
    helperMaxLines: helperMaxLines ?? 3,
    errorText: error,
    errorMaxLines: 3,
    prefixIcon: prefixIcon == null ? null : Icon(prefixIcon, size: AppIconSize.md),
    suffixIcon: suffixIcon,
    prefixText: prefixText,
    suffixText: suffixText,
    counterText: showCounter ? null : '',
    isDense: false,
    filled: true,
    fillColor: enabled ? c.card : c.paper,
    // The border adds its gap (4) to the sides.
    contentPadding: EdgeInsets.symmetric(
      horizontal: uFieldIndent - 4,
      vertical: math.max(AppSpacing.sm, (context.ui.minTarget - line).floorToDouble() / 2),
    ),
    border: edge(c.lineStrong, lw),
    enabledBorder: edge(c.lineStrong, lw),
    focusedBorder: edge(c.accent, lw * 2),
    errorBorder: edge(c.danger, lw * 2),
    focusedErrorBorder: edge(c.danger, lw * 2),
    disabledBorder: edge(c.line, lw),
    // On error the label itself turns danger (D45), not only the line and the message below: the label is what the eye
    // lands on when scanning a form for the fault.
    labelStyle: WidgetStateTextStyle.resolveWith(labelStyle),
    floatingLabelStyle: WidgetStateTextStyle.resolveWith(labelStyle),
    hintStyle: text.bodyMedium!.tinted(c.muted),
    helperStyle: text.bodyMedium!.tinted(c.muted),
    errorStyle: text.bodyMedium!.tinted(c.danger),
    prefixIconColor: error != null
        ? c.danger
        : enabled
        ? c.inkSoft
        : c.muted,
    suffixIconColor: enabled ? c.inkSoft : c.muted,
    prefixStyle: text.bodyLarge!.tinted(c.inkSoft),
    suffixStyle: text.bodyMedium!.tinted(c.inkSoft),
    counterStyle: text.bodySmall!.tinted(c.muted),
    hoverColor: Colors.transparent,
    focusColor: Colors.transparent,
  );
}

/// The answers of an exam paper are typed without the system's help: under this widget every [UTextField] has no
/// autocorrection, spell check or smart punctuation, the keyboard learns nothing from it, and its menu only edits (no look-up,
/// translation, web search, sharing or other apps' text actions). Suggestions stay allowed: Android has no switch for them
/// that keeps Chinese input methods working (`enableSuggestions: false` turns the field into a visible password).
class ExamTextInput extends InheritedWidget {
  const ExamTextInput({super.key, required super.child});

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ExamTextInput>() != null;

  static const _editing = {
    ContextMenuButtonType.cut,
    ContextMenuButtonType.copy,
    ContextMenuButtonType.paste,
    ContextMenuButtonType.selectAll,
  };

  static Widget menu(BuildContext context, EditableTextState field) {
    if (SystemContextMenu.isSupportedByField(field)) {
      return SystemContextMenu.editableText(
        editableTextState: field,
        items: const [
          IOSSystemContextMenuItemCut(),
          IOSSystemContextMenuItemCopy(),
          IOSSystemContextMenuItemPaste(),
          IOSSystemContextMenuItemSelectAll(),
        ],
      );
    }
    return uSelectionMenu(
      context,
      anchors: field.contextMenuAnchors,
      items: [
        for (final b in field.contextMenuButtonItems)
          if (_editing.contains(b.type)) b,
      ],
    );
  }

  @override
  bool updateShouldNotify(ExamTextInput oldWidget) => false;
}

/// The menu for the text selected in a field: the system's own where it can be shown.
Widget _fieldMenu(BuildContext context, EditableTextState field) => SystemContextMenu.isSupportedByField(field)
    ? SystemContextMenu.editableText(editableTextState: field)
    : uSelectionMenu(context, anchors: field.contextMenuAnchors, items: field.contextMenuButtonItems);

/// The UniCou text field. Editing, selection and the platform's text handles come from the engine; the look
/// comes from [uFieldDecoration].
class UTextField extends StatelessWidget {
  const UTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.label,
    this.hint,
    this.helper,
    this.error,
    this.prefixIcon,
    this.suffixIcon,
    this.prefixText,
    this.suffixText,
    this.showCounter = true,
    this.keyboardType,
    this.textInputAction,
    this.textCapitalization = TextCapitalization.none,
    this.obscureText = false,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.autofocus = false,
    this.readOnly = false,
    this.enabled,
    this.maxLength,
    this.maxLines = 1,
    this.minLines,
    this.expands = false,
    this.inputFormatters,
    this.autofillHints,
    this.onChanged,
    this.onSubmitted,
    this.onEditingComplete,
    this.onTap,
    this.style,
    this.textAlign = TextAlign.start,
    this.helperMaxLines,
    this.required = false,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? label;
  final String? hint;
  final String? helper;
  final String? error;
  final IconData? prefixIcon;
  final Widget? suffixIcon;
  final String? prefixText;
  final String? suffixText;
  final bool showCounter;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final TextCapitalization textCapitalization;
  final bool obscureText;
  final bool autocorrect;
  final bool enableSuggestions;
  final bool autofocus;
  final bool readOnly;
  final bool? enabled;
  final int? maxLength;
  final int? maxLines;
  final int? minLines;
  final bool expands;
  final List<TextInputFormatter>? inputFormatters;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onEditingComplete;
  final GestureTapCallback? onTap;
  final TextStyle? style;
  final TextAlign textAlign;
  final int? helperMaxLines;

  /// D51: marks the label with the required asterisk. Validation itself stays with the form
  /// (see UFormValidation for the shared timing).
  final bool required;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final exam = ExamTextInput.of(context);
    final on = enabled ?? true;
    return UFieldLabelRoom(
      label: label,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        decoration: uFieldDecoration(
          context,
          label: label,
          hint: hint,
          helper: helper,
          error: error,
          prefixIcon: prefixIcon,
          suffixIcon: suffixIcon,
          prefixText: prefixText,
          suffixText: suffixText,
          showCounter: showCounter,
          helperMaxLines: helperMaxLines,
          required: required,
          enabled: on,
        ),
        keyboardType: keyboardType,
        textInputAction: textInputAction,
        textCapitalization: textCapitalization,
        obscureText: obscureText,
        autocorrect: autocorrect && !exam,
        enableSuggestions: enableSuggestions,
        smartDashesType: exam ? SmartDashesType.disabled : null,
        smartQuotesType: exam ? SmartQuotesType.disabled : null,
        spellCheckConfiguration: exam ? const SpellCheckConfiguration.disabled() : null,
        enableIMEPersonalizedLearning: !exam,
        contextMenuBuilder: exam ? ExamTextInput.menu : _fieldMenu,
        autofocus: autofocus,
        readOnly: readOnly,
        enabled: enabled,
        maxLength: maxLength,
        maxLines: obscureText ? 1 : maxLines,
        minLines: minLines,
        expands: expands,
        inputFormatters: inputFormatters,
        autofillHints: autofillHints,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        onEditingComplete: onEditingComplete,
        onTap: onTap,
        textAlign: textAlign,
        style: (style ?? Theme.of(context).textTheme.bodyLarge!.tinted(c.ink)).copyWith(color: on ? null : c.muted),
        cursorColor: error != null ? c.danger : c.accent,
        // The cursor is a line like the others: it thickens with ui.lineWidth in projector mode (D45).
        cursorWidth: context.ui.lineWidth + 1,
      ),
    );
  }
}

/// One choice of a [USelect]. [short] is what the closed field shows when the full [label] is long.
class USelectOption<T> {
  const USelectOption(this.value, this.label, {this.short, this.enabled = true});

  final T value;
  final String label;
  final String? short;
  final bool enabled;
}

/// A field that picks one of [options] from a list that opens under it (the dropdown of this app).
class USelect<T> extends StatelessWidget {
  const USelect({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.label,
    this.hint,
    this.error,
    this.helper,
    this.required = false,
  });

  final List<USelectOption<T>> options;
  final T? value;

  /// Null = disabled.
  final ValueChanged<T>? onChanged;
  final String? label;
  final String? hint;
  final String? error;
  final String? helper;

  /// D51: marks the label with the required asterisk.
  final bool required;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final current = options.where((o) => o.value == value).firstOrNull;
    final enabled = onChanged != null;
    return UTappable(
      onTap: !enabled
          ? null
          : () async {
              final box = context.findRenderObject()! as RenderBox;
              final rect = box.localToGlobal(Offset.zero) & box.size;
              final picked = await showUMenuAt<T>(
                context,
                anchor: rect,
                matchWidth: true,
                items: [
                  for (final o in options) UMenuItem<T>(value: o.value, label: o.label, enabled: o.enabled, selected: o.value == value),
                ],
              );
              if (picked != null && picked.value != value) onChanged!(picked.value);
            },
      semanticLabel: [?label, ?(current?.label ?? hint), ?(error ?? helper)].join(', '),
      excludeChildSemantics: true,
      builder: (context, s) => UFieldLabelRoom(
        label: label,
        child: InputDecorator(
          isFocused: s.contains(WidgetState.focused),
          isHovering: s.contains(WidgetState.hovered),
          isEmpty: current == null,
          decoration: uFieldDecoration(
            context,
            label: label,
            hint: hint,
            error: error,
            helper: helper,
            required: required,
            suffixIcon: Icon(AppIcons.chevronDown, size: AppIconSize.md, color: enabled ? c.inkSoft : c.muted),
            enabled: enabled,
          ),
          child: current == null
              ? null
              : Text(
                  current.short ?? current.label,
                  maxLines: 1,
                  softWrap: false,
                  // Ellipsis, not fade: a squeezed select must show that its label continues, not
                  // dissolve it until only the chevron reads as the control.
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyLarge!.tinted(enabled ? c.ink : c.muted),
                ),
        ),
      ),
    );
  }
}

/// Scrolls the first field in error below [root] into view (a field a lazy list has not built yet is not found).
void showFirstFieldError(BuildContext root) {
  Element? found;
  void visit(Element e) {
    if (found != null) return;
    final w = e.widget;
    if (w is InputDecorator && w.decoration.errorText != null) {
      found = e;
      return;
    }
    e.visitChildren(visit);
  }

  (root as Element).visitChildren(visit);
  final at = found;
  if (at != null) unawaited(Scrollable.ensureVisible(at, alignment: 0.2, duration: const Duration(milliseconds: 200)));
}
