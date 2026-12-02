import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// The browser tab's (and app switcher's) title follows the page in front: "`page` · UniCou".
///
/// Every [UPage] with a text title holds one of these. After each frame in which a page appeared, changed or
/// the location moved, the deepest page that is actually showing names the tab. "Showing" means its route and
/// every route above it (nested navigators) is the top one, and its shell branch is the selected one
/// (go_router turns tickers off in the other branches, which stay mounted).
class UDocumentTitle extends StatefulWidget {
  const UDocumentTitle({super.key, required this.title, required this.child});

  final String? title;
  final Widget child;

  static const brand = 'UniCou';

  /// Recomputes the title after the next frame (also called on every location change).
  static void refresh() {
    if (_scheduled) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _apply();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  static final _live = <_UDocumentTitleState>{};
  static bool _scheduled = false;
  static GoRouter? _router;
  static String? _last;

  static void _apply() {
    _UDocumentTitleState? best;
    var bestDepth = -1;
    for (final s in _live) {
      if (!s.mounted || s.widget.title == null || !s._showing()) continue;
      final depth = s._depth();
      if (depth > bestDepth) {
        best = s;
        bestDepth = depth;
      }
    }
    final title = best == null ? brand : '${best.widget.title} · $brand';
    if (title == _last) return;
    _last = title;
    final color = best == null ? null : Theme.of(best.context).colorScheme.primary;
    SystemChrome.setApplicationSwitcherDescription(ApplicationSwitcherDescription(label: title, primaryColor: color?.toARGB32()));
  }

  @override
  State<UDocumentTitle> createState() => _UDocumentTitleState();
}

class _UDocumentTitleState extends State<UDocumentTitle> {
  @override
  void initState() {
    super.initState();
    UDocumentTitle._live.add(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Rebuilt when this route stops or starts being the top one, the branch switches, or the language changes.
    ModalRoute.of(context);
    TickerMode.valuesOf(context).enabled;
    final router = GoRouter.maybeOf(context);
    if (router != null && !identical(router, UDocumentTitle._router)) {
      UDocumentTitle._router?.routeInformationProvider.removeListener(UDocumentTitle.refresh);
      UDocumentTitle._router = router..routeInformationProvider.addListener(UDocumentTitle.refresh);
    }
    UDocumentTitle.refresh();
  }

  @override
  void didUpdateWidget(UDocumentTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.title != widget.title) UDocumentTitle.refresh();
  }

  @override
  void dispose() {
    UDocumentTitle._live.remove(this);
    UDocumentTitle.refresh();
    super.dispose();
  }

  bool _showing() {
    if (!TickerMode.valuesOf(context).enabled) return false;
    BuildContext? c = context;
    while (c != null) {
      final route = ModalRoute.of(c);
      if (route == null) return true;
      if (!route.isCurrent) return false;
      c = route.navigator?.context;
    }
    return true;
  }

  int _depth() {
    var n = 0;
    context.visitAncestorElements((_) {
      n++;
      return true;
    });
    return n;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
