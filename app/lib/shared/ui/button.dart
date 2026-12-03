import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/ui_metrics.dart';
import 'progress.dart';
import 'tappable.dart';

enum UButtonVariant {
  /// Blue-ink fill: the one main action of a screen or dialog.
  primary,

  /// 1px frame on the card: the other actions.
  secondary,

  /// Text only, in accent: cancel, minor links, actions inside rows.
  quiet,

  /// Danger fill: delete, leave, remove.
  danger,

  /// Danger text only.
  dangerQuiet,
}

/// The UniCou button. Flat, 6px corners, no ripple: hover and press darken or tint the ground; focus draws a
/// 2px accent ring. [busy] swaps the icon for a spinner and ignores taps.
class UButton extends StatelessWidget {
  const UButton({
    super.key,
    required this.onPressed,
    required this.label,
    this.variant = UButtonVariant.primary,
    this.icon,
    this.busy = false,
    this.expand = false,
    this.compact = false,
    this.semanticLabel,
    this.focusNode,
    this.autofocus = false,
  });

  /// [UButtonVariant.secondary].
  const UButton.secondary({
    super.key,
    required this.onPressed,
    required this.label,
    this.icon,
    this.busy = false,
    this.expand = false,
    this.compact = false,
    this.semanticLabel,
    this.focusNode,
    this.autofocus = false,
  }) : variant = UButtonVariant.secondary;

  /// [UButtonVariant.quiet].
  const UButton.quiet({
    super.key,
    required this.onPressed,
    required this.label,
    this.icon,
    this.busy = false,
    this.expand = false,
    this.compact = false,
    this.semanticLabel,
    this.focusNode,
    this.autofocus = false,
  }) : variant = UButtonVariant.quiet;

  /// [UButtonVariant.danger].
  const UButton.danger({
    super.key,
    required this.onPressed,
    required this.label,
    this.icon,
    this.busy = false,
    this.expand = false,
    this.compact = false,
    this.semanticLabel,
    this.focusNode,
    this.autofocus = false,
  }) : variant = UButtonVariant.danger;

  final VoidCallback? onPressed;

  /// Usually a [Text]; any widget works.
  final Widget label;
  final UButtonVariant variant;
  final IconData? icon;
  final bool busy;

  /// Fill the available width.
  final bool expand;

  /// 36 px tall instead of the full touch target (toolbars, table rows); the tap area stays 48.
  final bool compact;
  final String? semanticLabel;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final ui = context.ui;
    final text = Theme.of(context).textTheme.labelLarge!.copyWith(fontSize: 15, height: 1.2);
    final quiet = variant == UButtonVariant.quiet || variant == UButtonVariant.dangerQuiet;
    return UTappable(
      onTap: busy ? null : onPressed,
      semanticLabel: semanticLabel,
      focusNode: focusNode,
      autofocus: autofocus,
      builder: (context, s) {
        final disabled = s.contains(WidgetState.disabled) && !busy;
        final active = s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered);
        final (Color ground, Color fg, BorderSide side) = switch (variant) {
          _ when disabled && !quiet => (c.line, c.muted, BorderSide.none),
          _ when disabled => (Colors.transparent, c.muted, BorderSide.none),
          UButtonVariant.primary => (active ? c.accentInk : c.accent, c.onAccent, BorderSide.none),
          UButtonVariant.danger => (active ? Color.alphaBlend(Colors.black26, c.danger) : c.danger, Colors.white, BorderSide.none),
          UButtonVariant.secondary => (
            active ? c.accentSoft : c.card,
            c.ink,
            BorderSide(color: active ? c.accent : c.lineStrong, width: ui.lineWidth),
          ),
          UButtonVariant.quiet => (active ? c.accentSoft : Colors.transparent, active ? c.accentInk : c.accent, BorderSide.none),
          UButtonVariant.dangerQuiet => (active ? c.dangerContainer : Colors.transparent, c.danger, BorderSide.none),
        };
        final focused = s.contains(WidgetState.focused);
        final height = compact ? 36.0 : ui.minTarget;
        final lead = busy
            ? USpinner(size: 16, color: fg, strokeWidth: 2)
            : icon == null
            ? null
            : Icon(icon, size: 18, color: fg);
        Widget body = DecoratedBox(
          decoration: BoxDecoration(
            color: ground,
            borderRadius: BorderRadius.circular(AppRadius.button),
            border: side == BorderSide.none ? null : Border.fromBorderSide(side),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height, minWidth: quiet ? 48 : 64),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: quiet ? 12 : 18),
              child: Row(
                mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (lead != null) ...[lead, const SizedBox(width: 8)],
                  Flexible(
                    child: DefaultTextStyle(
                      style: text.copyWith(color: fg),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      child: IconTheme.merge(
                        data: IconThemeData(color: fg, size: 18),
                        child: label,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        if (focused) body = _FocusRing(child: body);
        // Compact buttons keep a 48 px tall tap area around the smaller face.
        if (compact) {
          body = ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Center(widthFactor: 1, child: body),
          );
        }
        return body;
      },
    );
  }
}

/// A square icon-only button: transparent until hovered or pressed. [tooltip] is required for screen readers.
class UIconButton extends StatelessWidget {
  const UIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.color,
    this.size = 24,
    this.selected = false,
    this.filled = false,
    this.compact = false,
    this.focusNode,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final Color? color;
  final double size;
  final bool selected;

  /// Accent-soft ground at rest (a quiet emphasis, e.g. "add friend").
  final bool filled;

  /// 36 px instead of the full touch target.
  final bool compact;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final box = compact ? 36.0 : context.ui.minTarget;
    return UTappable(
      onTap: onPressed,
      tooltip: tooltip,
      selected: selected ? true : null,
      focusNode: focusNode,
      builder: (context, s) {
        final disabled = s.contains(WidgetState.disabled);
        final active = s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered);
        final fg = disabled ? c.muted : (selected ? c.accent : (color ?? IconTheme.of(context).color ?? c.ink));
        final ground = active || selected || filled ? c.accentSoft : Colors.transparent;
        Widget body = SizedBox.square(
          dimension: box,
          child: DecoratedBox(
            decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(box / 2)),
            child: Center(
              child: Icon(icon, size: size, color: fg),
            ),
          ),
        );
        if (s.contains(WidgetState.focused)) body = _FocusRing(radius: box / 2, child: body);
        return body;
      },
    );
  }
}

/// The page's floating main action: a primary [UButton] with an icon, raised off the content by a 1px frame
/// instead of a shadow.
class UFab extends StatelessWidget {
  const UFab({super.key, required this.icon, required this.onPressed, this.label, this.tooltip});

  final IconData icon;
  final VoidCallback? onPressed;

  /// Null for the square icon-only form.
  final Widget? label;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return UTappable(
      onTap: onPressed,
      tooltip: tooltip,
      builder: (context, s) {
        final active = s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered);
        final ground = s.contains(WidgetState.disabled) ? c.line : (active ? c.accentInk : c.accent);
        final body = DecoratedBox(
          decoration: BoxDecoration(
            color: ground,
            borderRadius: BorderRadius.circular(AppRadius.dialog),
            border: Border.all(color: c.paper, width: 2),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: label == null ? 0 : 18),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: c.onAccent),
                  if (label != null) ...[
                    const SizedBox(width: 10),
                    DefaultTextStyle(
                      style: Theme.of(context).textTheme.labelLarge!.copyWith(color: c.onAccent, fontSize: 15),
                      child: label!,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
        return s.contains(WidgetState.focused) ? _FocusRing(radius: AppRadius.dialog, child: body) : body;
      },
    );
  }
}

class _FocusRing extends StatelessWidget {
  const _FocusRing({required this.child, this.radius = AppRadius.button});

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius + 2),
      border: Border.all(color: context.appColors.accent, width: 2, strokeAlign: BorderSide.strokeAlignOutside),
    ),
    child: child,
  );
}
