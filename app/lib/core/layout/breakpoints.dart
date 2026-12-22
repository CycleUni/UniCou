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

  /// Two panes side by side from `expanded` up (home, timetable, consoles…).
  bool get showsTwoPanes => index >= expanded.index;

  /// List + detail (core/layout/list_detail.dart) side by side from `medium` up: a foldable opened, a tablet upright.
  bool get showsListDetail => index >= medium.index;

  /// The list pane of a list + detail layout takes at most this share of the available width, at every size
  /// class. The cap keeps the detail pane from narrowing at the 840 breakpoint, where the fixed list width
  /// would otherwise replace the proportional width used just below it.
  static const listDetailMaxListFraction = 0.4;
}
