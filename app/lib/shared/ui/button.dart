import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/theme/ui_metrics.dart';
import '../../core/update/last_route.dart' show frontLocation;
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
/// 2px accent ring, set off from a filled face. [busy] swaps the icon for a spinner and ignores taps. A handler that returns a Future (an
/// `async` callback) does the same on its own until the Future completes, so a request cannot be started twice.
class UButton extends StatefulWidget {
  const UButton({
    super.key,
    required this.onPressed,
    required this.label,
    this.variant = UButtonVariant.primary,
    this.icon,
    this.mark,
    this.iconAtStart = false,
    this.iconAbove = false,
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
    this.mark,
    this.iconAtStart = false,
    this.iconAbove = false,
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
  }) : variant = UButtonVariant.quiet,
       mark = null,
       iconAbove = false,
       iconAtStart = false;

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
  }) : variant = UButtonVariant.danger,
       mark = null,
       iconAbove = false,
       iconAtStart = false;

  final FutureOr<void> Function()? onPressed;

  /// Usually a [Text]; any widget works.
  final Widget label;
  final UButtonVariant variant;
  final IconData? icon;

  /// A brand mark in the icon's place (a logo is not an [IconData]); it draws itself in the [IconTheme]'s color and size.
  final Widget? mark;

  /// With [expand]: the icon or mark at the start edge and the label in the middle of the button, so the icons of buttons
  /// under one another line up (the ways to sign in). Otherwise the icon stands right before the label.
  final bool iconAtStart;

  /// The icon over the label, for a few buttons sharing the width of a phone.
  final bool iconAbove;
  final bool busy;

  /// Fill the available width.
  final bool expand;

  /// 36 px tall instead of the full touch target (toolbars, table rows); the tap area stays the full
  /// touch target (48, or 56 in projector mode).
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
    // Read first: the handler may have moved on by the time it returns.
    final delegate = GoRouter.maybeOf(context)?.routerDelegate;
    final here = _front(delegate);
    final r = widget.onPressed?.call();
    if (r is! Future) return;
    setState(() => _running = true);
    void done() {
      if (mounted) setState(() => _running = false);
    }

    final stop = _onReturn(delegate, here, done);
    unawaited(
      r.whenComplete(() {
        stop();
        done();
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
    final text = Theme.of(context).textTheme.buttonLabel;
    final quiet = w.variant == UButtonVariant.quiet || w.variant == UButtonVariant.dangerQuiet;
    return UTappable(
      onTap: w.onPressed == null ? null : _tap,
      // The button draws the focus ring around its face below; the default ring would double it.
      focusRing: false,
      busy: w.busy || _running,
      semanticLabel: w.semanticLabel,
      focusNode: w.focusNode,
      autofocus: w.autofocus,
      builder: (context, s) {
        final disabled = s.contains(WidgetState.disabled) && !w.busy && !_running;
        final hovered = s.contains(WidgetState.hovered);
        final pressed = s.contains(WidgetState.pressed);
        final active = hovered || pressed;
        // Pressed is one step deeper than hovered (D43): the hover ground blended towards the ink.
        Color deep(Color ground) => pressed ? uPressedGround(ground, c.ink) : ground;
        final (Color ground, Color fg, BorderSide side) = switch (w.variant) {
          // A disabled secondary keeps its frame (D45): the outline is what says "button" when the
          // fill and label have gone quiet.
          _ when disabled && w.variant == UButtonVariant.secondary => (c.card, c.muted, BorderSide(color: c.line, width: ui.lineWidth)),
          _ when disabled && !quiet => (c.line, c.muted, BorderSide.none),
          _ when disabled => (Colors.transparent, c.muted, BorderSide.none),
          UButtonVariant.primary => (deep(active ? c.accentInk : c.accent), c.onAccent, BorderSide.none),
          // onError is white on the light danger and paper on the lifted dark one; pressing moves the ground
          // towards the ink (darker in light, lighter in dark), so the label only gains contrast.
          UButtonVariant.danger => (
            pressed
                ? Color.alphaBlend(c.ink.withValues(alpha: 0.26), c.danger)
                : hovered
                ? Color.alphaBlend(c.ink.withValues(alpha: 0.12), c.danger)
                : c.danger,
            scheme.onError,
            BorderSide.none,
          ),
          UButtonVariant.secondary => (
            deep(active ? c.accentSoft : c.card),
            c.ink,
            BorderSide(color: active ? c.accent : c.lineStrong, width: ui.lineWidth),
          ),
          UButtonVariant.quiet => (deep(active ? c.accentSoft : Colors.transparent), active ? c.accentInk : c.accent, BorderSide.none),
          UButtonVariant.dangerQuiet => (deep(active ? c.dangerContainer : Colors.transparent), c.danger, BorderSide.none),
        };
        final focused = s.contains(WidgetState.focused);
        final height = w.compact ? 36.0 : ui.minTarget;
        final lead = busy
            ? USpinner(size: AppIconSize.xs, color: fg, strokeWidth: 2)
            : w.mark != null
            ? IconTheme.merge(
                data: IconThemeData(color: fg, size: AppIconSize.sm),
                child: w.mark!,
              )
            : w.icon == null
            ? null
            : Icon(w.icon, size: AppIconSize.sm, color: fg);
        final apart = w.iconAtStart && w.expand && lead != null;
        Widget body = DecoratedBox(
          decoration: BoxDecoration(
            color: ground,
            borderRadius: BorderRadius.circular(AppRadius.button),
            border: side == BorderSide.none ? null : Border.fromBorderSide(side),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height, minWidth: quiet ? ui.minTarget : 64),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: quiet ? AppSpacing.md : AppSpacing.lg),
              child: w.iconAbove && lead != null
                  ? _above(lead, w.label, text.tinted(fg))
                  : Row(
                      mainAxisSize: w.expand ? MainAxisSize.max : MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (lead != null) ...[lead, const SizedBox(width: 8)],
                        Flexible(
                          fit: apart ? FlexFit.tight : FlexFit.loose,
                          child: DefaultTextStyle(
                            style: text.tinted(fg),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            child: IconTheme.merge(
                              data: IconThemeData(color: fg, size: AppIconSize.sm),
                              child: w.label,
                            ),
                          ),
                        ),
                        // As wide as the icon and its gap: the label is in the middle of the button, not of what is left.
                        if (apart) const SizedBox(width: AppIconSize.sm + 8),
                      ],
                    ),
            ),
          ),
        );
        if (focused) {
          body = UFocusRing(solid: w.variant == UButtonVariant.primary || w.variant == UButtonVariant.danger, child: body);
        }
        // Compact buttons keep a full touch-target tap area around the smaller face (56 in projector mode).
        if (w.compact) {
          body = ConstrainedBox(
            constraints: BoxConstraints(minHeight: ui.minTarget, minWidth: ui.minTarget),
            child: Center(widthFactor: 1, child: body),
          );
        }
        // Button labels are controls, not content: no I-beam cursor, never part of a text selection.
        // UTappable's FocusableActionDetector already sets the click cursor.
        return SelectionContainer.disabled(child: body);
      },
    );
  }

  Widget _above(Widget lead, Widget label, TextStyle style) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // As high with the spinner in the icon's place.
        SizedBox(
          height: AppIconSize.sm,
          child: Center(child: lead),
        ),
        const SizedBox(height: 4),
        DefaultTextStyle(style: style, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, child: label),
      ],
    ),
  );
}

/// A square icon-only button: transparent until hovered or pressed. [tooltip] is required for screen readers.
class UIconButton extends StatefulWidget {
  const UIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.color,
    this.size = AppIconSize.xl,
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

  /// A 36 px face instead of the full touch target; the tap area stays the full touch target.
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
    // Read first: the handler may have moved on by the time it returns.
    final delegate = GoRouter.maybeOf(context)?.routerDelegate;
    final here = _front(delegate);
    final r = widget.onPressed?.call();
    if (r is! Future) return;
    setState(() => _running = true);
    void done() {
      if (mounted) setState(() => _running = false);
    }

    final stop = _onReturn(delegate, here, done);
    unawaited(
      r.whenComplete(() {
        stop();
        done();
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final covered = overlayDepth.value > 0;
    final c = context.appColors;
    final target = context.ui.minTarget;
    final box = w.compact ? 36.0 : target;
    return UTappable(
      onTap: w.onPressed == null ? null : _tap,
      focusRing: false,
      busy: _running,
      tooltip: w.tooltip,
      selected: w.selected ? true : null,
      focusNode: w.focusNode,
      builder: (context, s) {
        final disabled = s.contains(WidgetState.disabled) && !_running;
        final pressed = s.contains(WidgetState.pressed);
        final active = pressed || s.contains(WidgetState.hovered);
        final fg = disabled ? c.muted : (w.selected ? c.accent : (w.color ?? IconTheme.of(context).color ?? c.ink));
        final base = active || w.selected || w.filled ? c.accentSoft : Colors.transparent;
        final ground = pressed ? uPressedGround(base, c.ink) : base;
        Widget body = SizedBox.square(
          dimension: box,
          child: DecoratedBox(
            // D40: no pills. The icon button ground uses the button radius, not a full circle.
            decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(AppRadius.button)),
            child: Center(
              child: _running && !covered ? USpinner(size: w.size * 0.7, color: fg, strokeWidth: 2) : Icon(w.icon, size: w.size, color: fg),
            ),
          ),
        );
        if (s.contains(WidgetState.focused)) body = UFocusRing(child: body);
        // Compact keeps a full touch-target tap area around the 36 px face (D44).
        if (w.compact) {
          body = SizedBox.square(
            dimension: target,
            child: Center(child: body),
          );
        }
        return body;
      },
    );
  }
}

String _front(GoRouterDelegate? delegate) =>
    delegate == null || delegate.currentConfiguration.isEmpty ? '' : '${frontLocation(delegate.currentConfiguration)}';

/// Calls [back] once the app is at [here] again after having left it. A page opened with `context.push` and left with
/// the browser's Back never completes its future: a button waiting for it would spin on.
void Function() _onReturn(GoRouterDelegate? delegate, String here, void Function() back) {
  if (delegate == null) return () {};
  var left = _front(delegate) != here;
  void listener() {
    if (_front(delegate) != here) {
      left = true;
    } else if (left) {
      delegate.removeListener(listener);
      back();
    }
  }

  delegate.addListener(listener);
  return () => delegate.removeListener(listener);
}
