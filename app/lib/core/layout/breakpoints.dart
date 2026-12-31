import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Material 3 window size classes (SDD §16.5). The only place breakpoint numbers live.
enum WindowSize {
  compact,
  medium,
  expanded,
  large;

  static WindowSize ofWidth(double width) {
    if (width < 600) return compact;
    if (width < 840) return medium;
    if (width < 1200) return expanded;
    return large;
  }

  static WindowSize of(BuildContext context) => ofWidth(MediaQuery.sizeOf(context).width);

  bool get isCompact => this == compact;

  /// The navigation rail shows its labels beside the icons (200 dp instead of 80) only from this width: the near-square
  /// inner screen of a foldable (about 850–880 dp) needs the space for its two panes.
  /// A browser window is no foldable and keeps its labels from `expanded` up.
  static const labelledRailMinWidth = kIsWeb ? 840.0 : 960.0;

  /// Two panes side by side from `expanded` up (home, timetable, consoles…).
  bool get showsTwoPanes => index >= expanded.index;

  /// Two columns under a head, in one scroll view (the teacher's consoles): also needs height. A folded foldable or a big phone
  /// on its side is over 840 dp wide but about 440 high, where the head alone fills the screen; there it is one column.
  static bool fitsPanesUnderHead(BuildContext context) =>
      of(context).showsTwoPanes &&
      MediaQuery.sizeOf(context).height >= _paneMinHeight * (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, 1.5);

  static const _paneMinHeight = 480.0;

  /// List + detail (core/layout/list_detail.dart) stand side by side from this width: beside the 80 dp rail
  /// [listDetailMinList] for the list and 320 for the detail, the width of a small phone. In a narrower window titles, status and counts would be crammed into a strip.
  static const listDetailMinWidth = 680.0;

  /// The list pane is not narrower than this, unless that is more than half of the space.
  static const listDetailMinList = 280.0;

  /// Above [listDetailMinList] the list pane takes at most this share of the available width, at every size
  /// class. The cap keeps the detail pane from narrowing at the 840 breakpoint, where the fixed list width
  /// would otherwise replace the proportional width used just below it.
  static const listDetailMaxListFraction = 0.4;

  /// Where this share of the width is more than the list's own width, the list grows with the window.
  static const listDetailWideFraction = 0.25;

  /// The widest tables (statistics, a dozen columns) stand their columns well apart only from this width. In a smaller desktop
  /// window, such as the Mac app's first one (1200), the last columns would be cut off for it.
  static const roomyTableMinWidth = 1440.0;
}
