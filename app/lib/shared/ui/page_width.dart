import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';

/// How wide the content of a page gets. Only the content: a page's ground, head, lines and scroll view always reach the
/// window's edges, so the limit goes inside the scroll view ([PageInsets], [PageColumn] in it, or `UHeadBody(width:)`).
///
/// On a desktop window (`large`) content starts at the page's left margin, under its title, and uses the room; on a tablet it
/// is a column in the middle.
enum PageWidth {
  /// Lists and records.
  list(840),

  /// Tables, and the pages of one exam or question, which share their navigation.
  table(960),

  /// Two columns of sections.
  columns(1148),

  /// Forms and details, the page margin included.
  form(752, large: 992),

  /// What fills its place on a tablet, and is no wider than a form on a desktop window.
  detail(double.infinity, large: 992),

  /// The settings of one section, a row for each.
  settings(560, large: 992),

  /// Prose to read from top to bottom, or one question at a time: a column in the middle of every window.
  reading(752, large: 752, centred: true),

  /// One thing to do (the presenter's remote control): narrow, in the middle.
  task(560, large: 560, centred: true);

  const PageWidth(this.below, {this.large = double.infinity, this.centred = false});

  final double below;
  final double large;
  final bool centred;

  double limit(BuildContext context) => WindowSize.of(context) == WindowSize.large ? large : below;

  AlignmentGeometry alignment(BuildContext context) =>
      centred || WindowSize.of(context) != WindowSize.large ? Alignment.topCenter : AlignmentDirectional.topStart;

  /// What is left beside the content in a page [room] wide.
  EdgeInsetsDirectional margins(BuildContext context, double room) {
    final rest = math.max(0.0, room - limit(context));
    return alignment(context) == Alignment.topCenter
        ? EdgeInsetsDirectional.symmetric(horizontal: rest / 2)
        : EdgeInsetsDirectional.only(end: rest);
  }
}

/// Builds a scroll view as wide as the page, whose content keeps to [width]: [builder] gives it the padding to use. Works with
/// lazy lists too.
class PageInsets extends StatelessWidget {
  const PageInsets({super.key, this.width = PageWidth.list, this.padding = EdgeInsets.zero, required this.builder});

  final PageWidth width;

  /// The margins of the content itself.
  final EdgeInsets padding;
  final Widget Function(BuildContext context, EdgeInsets padding) builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => builder(context, padding + width.margins(context, box.maxWidth).resolve(Directionality.of(context))),
  );
}

/// The column a page's parts stand in, inside its scroll view: tabs, buttons and lists share their edges. On a phone it is
/// the width of the screen.
class PageColumn extends StatelessWidget {
  const PageColumn({super.key, this.width = PageWidth.list, required this.child}) : _outside = 0;

  /// In a scroll view that brings the page margins (16 on each side) itself.
  const PageColumn.inset({super.key, this.width = PageWidth.list, required this.child}) : _outside = 32;

  final PageWidth width;
  final double _outside;
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: width.alignment(context),
    // As tall as the child where the page gives no height (a page's head).
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: width.limit(context) - _outside),
      // The column is as wide as it may be, whatever stands in it: its edges stay put from page to page.
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}
