import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/ui_metrics.dart';
import 'overlay_depth.dart';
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
/// 2px accent ring. [busy] swaps the icon for a spinner and ignores taps. A handler that returns a Future (an
/// `async` callback) does the same on its own until the Future completes, so a request cannot be started twice.
class UButton extends StatefulWidget {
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

  final FutureOr<void> Function()? onPressed;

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
  State<UButton> createState() => _UButtonState();
}

class _UButtonState extends State<UButton> {
  bool _running = false;

  @override
  void initState() {
    super.initState();
    overlayDepth.addListener(_overlayChanged);
  }

  @override
  void dispose() {
    overlayDepth.removeListener(_overlayChanged);
    super.dispose();
  }

  void _overlayChanged() {
    if (_running && mounted) setState(() {});
  }

  void _tap() {
    final r = widget.onPressed?.call();
    if (r is! Future) return;
    setState(() => _running = true);
    unawaited(
      r.whenComplete(() {
        if (mounted) setState(() => _running = false);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    // A dialog or sheet opened by the handler covers this page: the button waits quietly under it, spinning again only
    // if it is still waiting once the page is back in front.
    final covered = overlayDepth.value > 0;
    final busy = w.busy || (_running && !covered);
    final c = context.appColors;
    final ui = context.ui;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme.labelLarge!.copyWith(fontSize: 15, height: 1.2);
    final quiet = w.variant == UButtonVariant.quiet || w.variant == UButtonVariant.dangerQuiet;
    return UTappable(
      onTap: w.busy || _running || w.onPressed == null ? null : _tap,
      semanticLabel: w.semanticLabel,
      focusNode: w.focusNode,
      autofocus: w.autofocus,
      builder: (context, s) {
        final disabled = s.contains(WidgetState.disabled) && !w.busy && !_running;
        final active = s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered);
        final (Color ground, Color fg, BorderSide side) = switch (w.variant) {
          _ when disabled && !quiet => (c.line, c.muted, BorderSide.none),
          _ when disabled => (Colors.transparent, c.muted, BorderSide.none),
          UButtonVariant.primary => (active ? c.accentInk : c.accent, c.onAccent, BorderSide.none),
          // onError is white on the light danger and paper on the lifted dark one; pressing moves the ground
          // towards the ink (darker in light, lighter in dark), so the label only gains contrast.
          UButtonVariant.danger => (
            active ? Color.alphaBlend(c.ink.withValues(alpha: 0.26), c.danger) : c.danger,
            scheme.onError,
            BorderSide.none,
          ),
          UButtonVariant.secondary => (
            active ? c.accentSoft : c.card,
            c.ink,
            BorderSide(color: active ? c.accent : c.lineStrong, width: ui.lineWidth),
          ),
          UButtonVariant.quiet => (active ? c.accentSoft : Colors.transparent, active ? c.accentInk : c.accent, BorderSide.none),
          UButtonVariant.dangerQuiet => (active ? c.dangerContainer : Colors.transparent, c.danger, BorderSide.none),
        };
        final focused = s.contains(WidgetState.focused);
        final height = w.compact ? 36.0 : ui.minTarget;
        final lead = busy
            ? USpinner(size: 16, color: fg, strokeWidth: 2)
            : w.icon == null
            ? null
            : Icon(w.icon, size: 18, color: fg);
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
                mainAxisSize: w.expand ? MainAxisSize.max : MainAxisSize.min,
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
                        child: w.label,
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
        if (w.compact) {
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
class UIconButton extends StatefulWidget {
  const UIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.color,
    this.size = 24,
    this.selected = false,
    this.filled = false,
    this.compact = false,
    this.focusNode,
  });

  final IconData icon;
  final FutureOr<void> Function()? onPressed;
  final String tooltip;
  final Color? color;
  final double size;
  final bool selected;

  /// Accent-soft ground at rest (a quiet emphasis, e.g. "add friend").
  final bool filled;

  /// 36 px instead of the full touch target.
  final bool compact;
  final FocusNode? focusNode;

  @override
  State<UIconButton> createState() => _UIconButtonState();
}

class _UIconButtonState extends State<UIconButton> {
  bool _running = false;

  @override
  void initState() {
    super.initState();
    overlayDepth.addListener(_overlayChanged);
  }

  @override
  void dispose() {
    overlayDepth.removeListener(_overlayChanged);
    super.dispose();
  }

  void _overlayChanged() {
    if (_running && mounted) setState(() {});
  }

  void _tap() {
    final r = widget.onPressed?.call();
    if (r is! Future) return;
    setState(() => _running = true);
    unawaited(
      r.whenComplete(() {
        if (mounted) setState(() => _running = false);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final covered = overlayDepth.value > 0;
    final c = context.appColors;
    final box = w.compact ? 36.0 : context.ui.minTarget;
    return UTappable(
      onTap: _running || w.onPressed == null ? null : _tap,
      tooltip: w.tooltip,
      selected: w.selected ? true : null,
      focusNode: w.focusNode,
      builder: (context, s) {
        final disabled = s.contains(WidgetState.disabled) && !_running;
        final active = s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered);
        final fg = disabled ? c.muted : (w.selected ? c.accent : (w.color ?? IconTheme.of(context).color ?? c.ink));
        final ground = active || w.selected || w.filled ? c.accentSoft : Colors.transparent;
        Widget body = SizedBox.square(
          dimension: box,
          child: DecoratedBox(
            decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(box / 2)),
            child: Center(
              child: _running && !covered ? USpinner(size: w.size * 0.7, color: fg, strokeWidth: 2) : Icon(w.icon, size: w.size, color: fg),
            ),
          ),
        );
        if (s.contains(WidgetState.focused)) body = _FocusRing(radius: box / 2, child: body);
        return body;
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
