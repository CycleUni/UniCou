import 'dart:async';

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

/// Everything a UniCou field draws around its text: a label above, a 1px ruled line underneath (2px accent
/// when focused, danger on error) or, [boxed], a 1px frame; helper or error text below. Built from the tokens
/// directly, never from the engine's default input look.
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
  bool boxed = false,
  bool dense = false,
  bool showCounter = true,
  int? helperMaxLines,
  bool required = false,
}) {
  final c = context.appColors;
  final lw = context.ui.lineWidth;
  final text = Theme.of(context).textTheme;
  InputBorder edge(Color color, double w) => boxed
      ? OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.input),
          borderSide: BorderSide(color: color, width: w),
        )
      : UnderlineInputBorder(
          borderSide: BorderSide(color: color, width: w),
        );
  return InputDecoration(
    // D51: a required field's label carries the asterisk mark (URequiredLabel). The label is
    // chrome, so it is a widget wrapped out of the text selection (labelText could not be);
    // the decorator still applies labelStyle / floatingLabelStyle to it.
    label: label == null
        ? null
        : required
        ? URequiredLabel(label)
        : SelectionContainer.disabled(child: Text(label)),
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
    isDense: dense,
    filled: boxed,
    fillColor: boxed ? c.card : null,
    contentPadding: boxed
        ? EdgeInsets.symmetric(horizontal: 12, vertical: dense ? 10 : 14)
        : EdgeInsets.symmetric(vertical: dense ? 8 : 12),
    border: edge(c.lineStrong, lw),
    enabledBorder: edge(c.lineStrong, lw),
    focusedBorder: edge(c.accent, lw * 2),
    errorBorder: edge(c.danger, lw * 2),
    focusedErrorBorder: edge(c.danger, lw * 2),
    disabledBorder: edge(c.line, lw),
    // On error the label itself turns danger (D45), resting and floating, not only the line and
    // the message below: the label is what the eye lands on when scanning a form for the fault.
    labelStyle: text.bodyMedium!.tinted(error != null ? c.danger : c.inkSoft),
    floatingLabelStyle: text.bodyMedium!.tinted(error != null ? c.danger : c.accent),
    hintStyle: text.bodyMedium!.tinted(c.muted),
    helperStyle: text.bodyMedium!.tinted(c.muted),
    errorStyle: text.bodyMedium!.tinted(c.danger),
    prefixIconColor: error != null ? c.danger : c.inkSoft,
    suffixIconColor: c.inkSoft,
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
    this.boxed = false,
    this.dense = false,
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
  final bool boxed;
  final bool dense;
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
    return TextField(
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
        boxed: boxed,
        dense: dense,
        showCounter: showCounter,
        helperMaxLines: helperMaxLines,
        required: required,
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
      style: style ?? Theme.of(context).textTheme.bodyLarge!.tinted(c.ink),
      cursorColor: error != null ? c.danger : c.accent,
      // The cursor is a line like the others: it thickens with ui.lineWidth in projector mode (D45).
      cursorWidth: context.ui.lineWidth + 1,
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
    this.boxed = false,
    this.dense = false,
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
  final bool boxed;
  final bool dense;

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
      semanticLabel: [?label, ?current?.label].join(', '),
      excludeChildSemantics: true,
      builder: (context, s) => InputDecorator(
        isFocused: s.contains(WidgetState.focused),
        isHovering: s.contains(WidgetState.hovered),
        isEmpty: current == null,
        decoration: uFieldDecoration(
          context,
          label: label,
          hint: hint,
          error: error,
          helper: helper,
          boxed: boxed,
          dense: dense,
          required: required,
          suffixIcon: Icon(AppIcons.chevronDown, size: AppIconSize.md, color: enabled ? c.inkSoft : c.muted),
        ).copyWith(enabled: enabled),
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
