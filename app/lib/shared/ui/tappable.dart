import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';

/// The pressed ground (D43): one step deeper than the hover ground it is derived from, in whichever
/// direction [ink] lies (darker on light paper, lighter on dark), so press never reads as hover.
Color uPressedGround(Color ground, Color ink) => Color.alphaBlend(ink.withValues(alpha: 0.12), ground);

/// The one focus ring (D43): a 2px accent outline drawn outside the control, so focus looks the same
/// on buttons, chips, menu rows and navigation and never shifts layout. Controls clipped by their
/// parent (segmented cells, full-width rows) draw the same accent as an inset frame or ground instead.
/// Around a [solid] face the ring stands 2px off it: touching a face of its own color, it would not be seen.
class UFocusRing extends StatelessWidget {
  const UFocusRing({super.key, required this.child, this.radius = AppRadius.button, this.solid = false});

  final Widget child;
  final double radius;

  /// The face is filled with the accent or another strong color. The ring then needs 4px of room, not 2.
  final bool solid;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius + 2),
      // Past strokeAlignOutside (1) the line leaves the edge: at 3 it runs from 2 to 4px outside it.
      border: Border.all(color: context.appColors.accent, width: 2, strokeAlign: solid ? 3 : BorderSide.strokeAlignOutside),
    ),
    child: child,
  );
}

/// The press / hover / focus behavior every UniCou control shares, without any Material ink: [builder] gets
/// the current [WidgetState]s and draws the control itself. Enter and Space activate it when focused. An [onTap]
/// that returns a Future (an `async` callback) is not run again until that Future completes; while it runs
/// (or while [busy] is set from outside) the control reports [WidgetState.disabled] to its builder and
/// announces itself as disabled and busy to assistive technology, without losing keyboard focus.
class UTappable extends StatefulWidget {
  const UTappable({
    super.key,
    required this.onTap,
    required this.builder,
    this.onLongPress,
    this.semanticLabel,
    this.tooltip,
    this.button = true,
    this.selected,
    this.toggled,
    this.focusNode,
    this.autofocus = false,
    this.excludeChildSemantics = false,
    this.busy = false,
    this.busySemanticLabel,
    this.focusRing = true,
    this.excludeFromSelection = true,
  });

  final FutureOr<void> Function()? onTap;
  final VoidCallback? onLongPress;
  final Widget Function(BuildContext context, Set<WidgetState> states) builder;
  final String? semanticLabel;

  /// Announced by screen readers and shown on hover (desktop) or long press.
  final String? tooltip;
  final bool button;
  final bool? selected;
  final bool? toggled;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool excludeChildSemantics;

  /// Work is running (set by the owner, e.g. a button's spinner): taps are ignored and the busy state
  /// is exposed to the builder and to assistive technology. An async [onTap] sets this on its own.
  final bool busy;

  /// Announced as the control's value while busy (localized by the caller); null announces only the
  /// disabled state.
  final String? busySemanticLabel;

  /// Draw the shared [UFocusRing] around the control while it has keyboard focus. This is the default, so a
  /// control built directly on [UTappable] is never focusable without a visible focus indicator. A control
  /// that draws the same ring itself (a button) passes false to avoid a second ring.
  final bool focusRing;

  /// Control text never joins the page text selection and never shows the I-beam: the builder's
  /// result is wrapped in [SelectionContainer.disabled], so the click cursor stands. Set false only
  /// for a tappable container whose inner text is real content the reader may copy (a tappable
  /// announcement card's body); the container then keeps the I-beam over that text on purpose.
  final bool excludeFromSelection;

  @override
  State<UTappable> createState() => _UTappableState();
}

class _UTappableState extends State<UTappable> {
  var _hover = false;
  var _pressed = false;
  var _focus = false;
  var _running = false;

  bool get _busy => widget.busy || _running;

  void _tap() {
    if (_busy) return;
    final r = widget.onTap?.call();
    if (r is! Future) return;
    // Rebuild so the builder and the semantics see the busy state while the Future runs.
    setState(() => _running = true);
    unawaited(
      r.whenComplete(() {
        if (mounted) setState(() => _running = false);
      }),
    );
  }

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  void _press(bool v) {
    if (_pressed != v && mounted) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _enabled;
    final busy = _busy;
    final states = <WidgetState>{
      if (!enabled || busy) WidgetState.disabled,
      if (enabled && !busy && _hover) WidgetState.hovered,
      if (enabled && !busy && _pressed) WidgetState.pressed,
      if (enabled && _focus) WidgetState.focused,
      if (widget.selected ?? widget.toggled ?? false) WidgetState.selected,
    };
    Widget child = FocusableActionDetector(
      enabled: enabled,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onShowHoverHighlight: (v) => setState(() => _hover = v),
      onShowFocusHighlight: (v) => setState(() => _focus = v),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _tap();
            return null;
          },
        ),
        // In a browser Enter arrives as this intent, not as [ActivateIntent] (WidgetsApp.defaultShortcuts).
        ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
          onInvoke: (_) {
            _tap();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        // No haptic on every tap: the pressed fill is the feedback. Confirming actions (submit, check in)
        // buzz on their own with HapticFeedback.lightImpact.
        onTap: widget.onTap == null || busy ? null : _tap,
        onLongPress: busy ? null : widget.onLongPress,
        onTapDown: enabled && !busy ? (_) => _press(true) : null,
        onTapUp: enabled && !busy ? (_) => _press(false) : null,
        onTapCancel: enabled && !busy ? () => _press(false) : null,
        child: Builder(
          builder: (context) {
            Widget face = widget.builder(context, states);
            if (widget.excludeFromSelection) face = SelectionContainer.disabled(child: face);
            return widget.focusRing && states.contains(WidgetState.focused) ? UFocusRing(child: face) : face;
          },
        ),
      ),
    );
    child = Semantics(
      container: true,
      button: widget.button,
      // Busy reads as disabled to assistive technology, with the busy label as its value and a live
      // region so the change is announced; keyboard focus is kept (see FocusableActionDetector above).
      enabled: enabled && !busy,
      liveRegion: busy,
      value: busy ? widget.busySemanticLabel : null,
      selected: widget.selected,
      toggled: widget.toggled,
      label: widget.semanticLabel,
      tooltip: widget.tooltip,
      excludeSemantics: widget.excludeChildSemantics,
      onTap: widget.onTap == null || busy ? null : _tap,
      onLongPress: busy ? null : widget.onLongPress,
      child: child,
    );
    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) child = UTooltip(message: widget.tooltip!, child: child);
    return child;
  }
}

/// A small ink-on-paper label shown on hover (pointer) or long press (touch): below the control, above it where the window ends
/// there, and always wholly inside the window. Screen readers get the text from the control's own semantics, so this one stays out
/// of the semantics tree.
class UTooltip extends StatefulWidget {
  const UTooltip({super.key, required this.message, required this.child});

  final String message;
  final Widget child;

  @override
  State<UTooltip> createState() => _UTooltipState();
}

class _UTooltipState extends State<UTooltip> {
  final _portal = OverlayPortalController();

  void _show() {
    if (!_portal.isShowing) _portal.show();
  }

  void _hide() {
    if (_portal.isShowing) _portal.hide();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = context.appColors.palette.inverse;
    final onInk = context.appColors.palette.onInverse;
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      // The whole window, not only the pane of a nested navigator: that would cut the label off at its own edge.
      overlayLocation: OverlayChildLocation.rootOverlay,
      overlayChildBuilder: (_, info) => IgnorePointer(
        child: ExcludeSemantics(
          child: SelectionContainer.disabled(
            child: CustomSingleChildLayout(
              delegate: _TooltipPlace(
                target: MatrixUtils.transformRect(info.childPaintTransform, Offset.zero & info.childSize),
                insets: _windowInsets(),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(AppRadius.button)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text(widget.message, style: theme.textTheme.labelMedium?.tinted(onInk)),
                ),
              ),
            ),
          ),
        ),
      ),
      child: MouseRegion(
        onEnter: (_) => _show(),
        onExit: (_) => _hide(),
        child: Listener(
          onPointerUp: (_) => _hide(),
          onPointerCancel: (_) => _hide(),
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            excludeFromSemantics: true,
            onLongPressStart: (_) => _show(),
            onLongPressEnd: (_) => _hide(),
            child: widget.child,
          ),
        ),
      ),
    );
  }

  /// The system's bars at the edges of the window, which a page may already have taken out of its own media query.
  EdgeInsets _windowInsets() =>
      Overlay.of(context, rootOverlay: true).context.getInheritedWidgetOfExactType<MediaQuery>()?.data.padding ?? EdgeInsets.zero;
}

/// Under the middle of [target], over it where there is no room below, and moved sideways to stay clear of the window's edges.
class _TooltipPlace extends SingleChildLayoutDelegate {
  const _TooltipPlace({required this.target, required this.insets});

  final Rect target;
  final EdgeInsets insets;

  static const _margin = AppSpacing.sm;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) => constraints.loosen().deflate(insets + const EdgeInsets.all(_margin));

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final room = (insets + const EdgeInsets.all(_margin)).deflateRect(Offset.zero & size);
    final below = target.bottom + _margin;
    final above = target.top - _margin - childSize.height;
    final fitsBelow = below + childSize.height <= room.bottom;
    return Offset(
      _within(target.center.dx - childSize.width / 2, room.left, room.right - childSize.width),
      _within(fitsBelow || above < room.top && target.center.dy < room.center.dy ? below : above, room.top, room.bottom - childSize.height),
    );
  }

  static double _within(double at, double least, double most) => math.max(least, math.min(at, most));

  @override
  bool shouldRelayout(_TooltipPlace old) => old.target != target || old.insets != insets;
}
