import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/ui_metrics.dart';
import 'menu.dart';
import 'tappable.dart';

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
    labelText: label,
    hintText: hint,
    helperText: helper,
    helperMaxLines: helperMaxLines ?? 3,
    errorText: error,
    errorMaxLines: 3,
    prefixIcon: prefixIcon == null ? null : Icon(prefixIcon, size: 20),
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
    labelStyle: text.bodyMedium!.copyWith(color: c.inkSoft),
    floatingLabelStyle: text.bodyMedium!.copyWith(color: c.accent),
    hintStyle: text.bodyMedium!.copyWith(color: c.muted),
    helperStyle: text.bodySmall!.copyWith(color: c.muted),
    errorStyle: text.bodySmall!.copyWith(color: c.danger),
    prefixIconColor: c.inkSoft,
    suffixIconColor: c.inkSoft,
    prefixStyle: text.bodyLarge!.copyWith(color: c.inkSoft),
    suffixStyle: text.bodyMedium!.copyWith(color: c.inkSoft),
    counterStyle: text.bodySmall!.copyWith(color: c.muted),
    hoverColor: Colors.transparent,
    focusColor: Colors.transparent,
  );
}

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

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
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
      ),
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      textCapitalization: textCapitalization,
      obscureText: obscureText,
      autocorrect: autocorrect,
      enableSuggestions: enableSuggestions,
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
      style: style ?? Theme.of(context).textTheme.bodyLarge!.copyWith(color: c.ink),
      cursorColor: c.accent,
      cursorWidth: 2,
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
          suffixIcon: Icon(AppIcons.chevronDown, color: enabled ? c.inkSoft : c.muted),
        ).copyWith(enabled: enabled),
        child: current == null
            ? null
            : Text(
                current.short ?? current.label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: enabled ? c.ink : c.muted),
              ),
      ),
    );
  }
}
