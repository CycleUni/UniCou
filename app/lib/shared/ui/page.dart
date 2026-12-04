import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/ui_metrics.dart';
import 'button.dart';
import 'document_title.dart';
import 'progress.dart';

/// The bar across the top of a page: serif title on paper, a hairline underneath, no shadow. Shows a back
/// button when the page can go back (unless [automaticallyImplyLeading] is false or a [leading] is given).
class UTopBar extends StatelessWidget implements PreferredSizeWidget {
  const UTopBar({
    super.key,
    this.title,
    this.leading,
    this.actions = const [],
    this.automaticallyImplyLeading = true,
    this.bottom,
    this.backgroundColor,
  });

  final Widget? title;
  final Widget? leading;
  final List<Widget> actions;
  final bool automaticallyImplyLeading;

  /// A strip under the title row (tabs, a filter).
  final PreferredSizeWidget? bottom;
  final Color? backgroundColor;

  static const height = 56.0;

  @override
  Size get preferredSize => Size.fromHeight(height + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final canPop = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    final lead = leading ?? (automaticallyImplyLeading && canPop ? const UBackButton() : null);
    return Semantics(
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: backgroundColor ?? c.paper,
          border: Border(
            bottom: BorderSide(color: c.line, width: context.ui.lineWidth),
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: height,
                child: IconTheme.merge(
                  data: IconThemeData(color: c.ink),
                  child: Row(
                    children: [
                      if (lead != null)
                        Padding(padding: const EdgeInsetsDirectional.only(start: 4), child: lead)
                      else
                        const SizedBox(width: 16),
                      if (lead != null) const SizedBox(width: 8),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: DefaultTextStyle(
                            style: text.titleLarge!.copyWith(fontSize: 20, color: c.ink),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            child: title ?? const SizedBox.shrink(),
                          ),
                        ),
                      ),
                      ...actions,
                      // Desktop: room for the user menu laid over the end of this row (see AdaptiveScaffold).
                      SizedBox(width: 4 + (Theme.of(context).appBarTheme.actionsPadding?.horizontal ?? 0)),
                    ],
                  ),
                ),
              ),
              ?bottom,
            ],
          ),
        ),
      ),
    );
  }
}

/// Back (pops the current route, or runs [onPressed]).
class UBackButton extends StatelessWidget {
  const UBackButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => UIconButton(
    // A plain chevron: neither the platform-specific Android arrow nor the iOS one.
    icon: AppIcons.chevronLeft,
    size: 28,
    tooltip: MaterialLocalizations.of(context).backButtonTooltip,
    onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
  );
}

/// Close (✕) for full-screen pages that were opened like a dialog.
class UCloseButton extends StatelessWidget {
  const UCloseButton({super.key, this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => UIconButton(
    icon: AppIcons.x,
    tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
    onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
  );
}

/// A page: paper ground, an optional [UTopBar] (from [title] / [actions], or a whole [topBar]), the [body],
/// an optional floating action and bottom bar. The engine's scaffold does the layout (keyboard, safe areas).
class UPage extends StatelessWidget {
  const UPage({
    super.key,
    required this.body,
    this.title,
    this.leading,
    this.actions = const [],
    this.automaticallyImplyLeading = true,
    this.topBar,
    this.floatingAction,
    this.bottomBar,
    this.backgroundColor,
    this.resizeToAvoidBottomInset,
    this.documentTitle,
  });

  final Widget body;
  final Widget? title;
  final Widget? leading;
  final List<Widget> actions;
  final bool automaticallyImplyLeading;

  /// Replaces the bar built from [title], [leading] and [actions].
  final PreferredSizeWidget? topBar;
  final Widget? floatingAction;
  final Widget? bottomBar;
  final Color? backgroundColor;
  final bool? resizeToAvoidBottomInset;

  /// Names the browser tab while this page is in front ("<title> · UniCou"). Defaults to the text of [title]
  /// (or of [topBar]'s title); pages without a text title pass it here.
  final String? documentTitle;

  static String? _textOf(Widget? w) => w is Text ? (w.data ?? w.textSpan?.toPlainText()) : null;

  @override
  Widget build(BuildContext context) {
    final bar =
        topBar ??
        (title == null && leading == null && actions.isEmpty
            ? null
            : UTopBar(title: title, leading: leading, actions: actions, automaticallyImplyLeading: automaticallyImplyLeading));
    final top = topBar;
    final name = documentTitle ?? _textOf(title) ?? (top is UTopBar ? _textOf(top.title) : null);
    return UDocumentTitle(
      title: name,
      child: Scaffold(
        appBar: bar,
        body: body,
        floatingActionButton: floatingAction,
        bottomNavigationBar: bottomBar,
        backgroundColor: backgroundColor ?? context.appColors.paper,
        resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      ),
    );
  }
}

/// Pull down to refresh: the engine's gesture, drawn as an ink-blue arc on paper.
class URefresh extends StatelessWidget {
  const URefresh({super.key, required this.onRefresh, required this.child});

  final Future<void> Function() onRefresh;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return RefreshIndicator(onRefresh: onRefresh, color: c.accent, backgroundColor: c.raised, elevation: 0, strokeWidth: 2.5, child: child);
  }
}

/// Centered spinner for a page or panel that is loading.
class ULoading extends StatelessWidget {
  const ULoading({super.key, this.padding = const EdgeInsets.all(32)});

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(padding: padding, child: const USpinner()),
  );
}

/// Scrolling that feels the same on every platform: paper gives a little at the edge and settles back (the
/// rubber band, not Android's stretch or glow), and mouse / trackpad drags scroll on desktop and the web.
class UScrollBehavior extends ScrollBehavior {
  const UScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const BouncingScrollPhysics();

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;

  @override
  Set<PointerDeviceKind> get dragDevices => {...super.dragDevices, PointerDeviceKind.trackpad};
}
