import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/ui_metrics.dart';
import 'tappable.dart';

/// How keyboard focus is drawn on a [UInsetGround].
enum UInsetFocusStyle {
  /// The shared [UFocusRing] outside the ground, at the ground's radius. Needs room for its
  /// outside stroke inside the row (the default inset leaves it); the row language (`URow`).
  ring,

  /// An accent frame on the ground itself, twice the line width. For grounds clipped by their
  /// parent, where an outside ring would be cut off (menu rows inside the menu's clip, D43).
  frame,

  /// No ring or frame: focus shows as the ground alone, like hover. For rows whose caller
  /// already suppresses the tappable's ring and takes the tint as the focus cue (course hub).
  ground,
}

/// The inset rounded ground behind a selected / hovered / pressed / focused row: one design
/// language for list rows, menu rows and hub entries, instead of each painting its own
/// accent-soft band. The painted ground sits [inset] inside the row's edges with [radius]
/// corners — never a square full-bleed band — so a row reads as a rounded object in the same
/// language as the cards beside it. Content position and the touch target belong to the
/// caller; only the painted ground is inset.
///
/// Defaults are the row language: inset 8 horizontally / 2 vertically, [AppRadius.dialog]
/// corners, accent-soft ground while selected, hovered or focused, and the pressed ground one
/// step deeper (D43). Selection carries no frame — the ground plus accent text/icon mark it;
/// a frame means keyboard focus alone. A ground nested in a smaller floating surface passes its concentric inset
/// and radius instead (a menu row: inset 4, [AppRadius.card] corners inside the menu's
/// [AppRadius.dialog] frame — same center, radius shrunk by the inset).
///
/// Two ways to place it: wrap the row's content as [child] (menu row, hub entry), or leave
/// [child] null and lay it behind the content in a Stack (URow, whose content padding is
/// wider than the ground's inset); a childless ground fills the tight box it is given.
/// [states] comes from the caller's UTappable builder; a row that is selected without being
/// tappable passes [selected] with empty states.
class UInsetGround extends StatelessWidget {
  const UInsetGround({
    super.key,
    required this.states,
    this.selected = false,
    this.inset = const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    this.radius = AppRadius.dialog,
    this.ground,
    this.pressedGround,
    this.idleGround,
    this.selectedFrame = false,
    this.frameColor,
    this.focusStyle = UInsetFocusStyle.ring,
    this.child,
  });

  /// Interaction states from the caller's UTappable builder (hovered / pressed / focused /
  /// selected). Empty for a row that is not tappable.
  final Set<WidgetState> states;

  /// Selected row: the ground stays on (no frame by default; see [selectedFrame]).
  /// Also honoured from [states] when the tappable reports it there.
  final bool selected;

  /// How far the painted ground sits inside the row's edges.
  final EdgeInsetsGeometry inset;

  /// Corner radius of the ground (and of the focus ring, when [focusStyle] is ring).
  final double radius;

  /// Ground while selected, hovered or focused; null takes the accent-soft tint.
  final Color? ground;

  /// Ground while pressed; null deepens [ground] one step (D43, [uPressedGround]).
  final Color? pressedGround;

  /// Ground at rest (not selected, hovered, focused or pressed); null paints nothing, so the
  /// surface behind the row shows through.
  final Color? idleGround;

  /// Draw the accent frame while selected. Rows that mark selection another way (a menu's
  /// tick, a hub entry that is never selected) turn it off.
  final bool selectedFrame;

  /// Frame color, selected and focused alike; null takes the accent.
  final Color? frameColor;

  final UInsetFocusStyle focusStyle;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final lw = context.ui.lineWidth;
    final pressed = states.contains(WidgetState.pressed);
    final focused = states.contains(WidgetState.focused);
    final active = pressed || focused || states.contains(WidgetState.hovered);
    final isSelected = selected || states.contains(WidgetState.selected);
    final base = ground ?? c.accentSoft;
    final frame = frameColor ?? c.accent;
    // Pressed deepens the tint one step (D43); selected / hover / focus take the tint alone,
    // at rest nothing is painted. A focused frame (twice the line width, inside the clip)
    // outranks the selected frame when both apply.
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: pressed ? (pressedGround ?? uPressedGround(base, c.ink)) : (isSelected || active ? base : idleGround),
        borderRadius: BorderRadius.circular(radius),
        border: focused && focusStyle == UInsetFocusStyle.frame
            ? Border.all(color: frame, width: lw * 2)
            : isSelected && selectedFrame
            ? Border.all(color: frame, width: lw)
            : null,
      ),
      child: child,
    );
    return Padding(
      padding: inset,
      // The ring is drawn here at the ground's radius, not UTappable's button radius; the
      // inset leaves room for its outside stroke inside the row.
      child: focused && focusStyle == UInsetFocusStyle.ring ? UFocusRing(radius: radius, child: box) : box,
    );
  }
}
