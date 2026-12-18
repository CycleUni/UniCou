import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// The press / hover / focus behaviour every UniCou control shares, without any Material ink: [builder] gets
/// the current [WidgetState]s and draws the control itself. Enter and Space activate it when focused. An [onTap]
/// that returns a Future (an `async` callback) is not run again until that Future completes.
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

  @override
  State<UTappable> createState() => _UTappableState();
}

class _UTappableState extends State<UTappable> {
  var _hover = false;
  var _pressed = false;
  var _focus = false;
  var _running = false;

  void _tap() {
    if (_running) return;
    final r = widget.onTap?.call();
    if (r is! Future) return;
    _running = true;
    unawaited(
      r.whenComplete(() {
        _running = false;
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
    final states = <WidgetState>{
      if (!enabled) WidgetState.disabled,
      if (enabled && _hover) WidgetState.hovered,
      if (enabled && _pressed) WidgetState.pressed,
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
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        // No haptic on every tap: the pressed fill is the feedback. Confirming actions (submit, check in)
        // buzz on their own with HapticFeedback.lightImpact.
        onTap: widget.onTap == null ? null : _tap,
        onLongPress: widget.onLongPress,
        onTapDown: enabled ? (_) => _press(true) : null,
        onTapUp: enabled ? (_) => _press(false) : null,
        onTapCancel: enabled ? () => _press(false) : null,
        child: widget.builder(context, states),
      ),
    );
    child = Semantics(
      container: true,
      button: widget.button,
      enabled: enabled,
      selected: widget.selected,
      toggled: widget.toggled,
      label: widget.semanticLabel,
      tooltip: widget.tooltip,
      excludeSemantics: widget.excludeChildSemantics,
      onTap: widget.onTap == null ? null : _tap,
      onLongPress: widget.onLongPress,
      child: child,
    );
    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) child = UTooltip(message: widget.tooltip!, child: child);
    return child;
  }
}

/// A small ink-on-paper label shown on hover (pointer) or long press (touch). Screen readers get the text from
/// the control's own semantics, so this one stays out of the semantics tree.
class UTooltip extends StatefulWidget {
  const UTooltip({super.key, required this.message, required this.child});

  final String message;
  final Widget child;

  @override
  State<UTooltip> createState() => _UTooltipState();
}

class _UTooltipState extends State<UTooltip> {
  final _portal = OverlayPortalController();
  final _link = LayerLink();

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
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (_) => Positioned(
          left: 0,
          top: 0,
          child: CompositedTransformFollower(
            link: _link,
            targetAnchor: Alignment.bottomCenter,
            followerAnchor: Alignment.topCenter,
            offset: const Offset(0, 6),
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: DecoratedBox(
                  decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(4)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text(widget.message, style: theme.textTheme.labelMedium?.copyWith(color: onInk)),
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
      ),
    );
  }
}
