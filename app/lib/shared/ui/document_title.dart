import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'browser_title_stub.dart' if (dart.library.js_interop) 'browser_title_web.dart';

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

  /// For `MaterialApp.onGenerateTitle`: what the tab says already (web/splash.js puts a reloaded page's title back before
  /// the App starts), so neither start-up nor a rebuild of the App resets it to the brand.
  static String get current => _last ??= _atStart();

  static String _atStart() {
    final title = browserTitle() ?? '';
    return title.isEmpty ? brand : title;
  }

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
  static bool _named = false;

  static void _apply() {
    _UDocumentTitleState? best;
    var bestDepth = -1;
    for (final s in _live) {
      // State.mounted stays true while an element is deactivated but not yet disposed (route teardown,
      // reparenting), and ancestor lookups on a deactivated element throw. context.mounted is false in
      // that window. Short-circuit order matters: reading context after dispose asserts.
      if (!s.mounted || !s.context.mounted || s.widget.title == null || !s._showing()) continue;
      final depth = s._depth;
      if (depth > bestDepth) {
        best = s;
        bestDepth = depth;
      }
    }
    final title = best == null ? brand : '${best.widget.title} · $brand';
    // Nothing has named the tab yet (the session is still being checked): leave it as it is.
    if (best == null && !_named) return;
    _named = true;
    if (title == _last) return;
    _last = title;
    SystemChrome.setApplicationSwitcherDescription(ApplicationSwitcherDescription(label: title, primaryColor: best?._primaryColorValue));
  }

  @override
  State<UDocumentTitle> createState() => _UDocumentTitleState();
}

class _UDocumentTitleState extends State<UDocumentTitle> {
  // Cached while the element is active (didChangeDependencies, build) for the post-frame callback,
  // which may run after this element is deactivated, when ancestor lookups throw. Route objects are
  // cached, not their isCurrent values, so _showing still reads live route state at apply time.
  bool _tickerEnabled = true;
  List<ModalRoute<dynamic>> _routes = const [];
  int? _primaryColorValue;
  int _depth = 0;

  @override
  void initState() {
    super.initState();
    UDocumentTitle._live.add(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Rebuilt when this route stops or starts being the top one, the branch switches, or the language changes.
    // The lookups below also register the dependencies that trigger this rebuild; Theme is included so a
    // theme change refreshes the cached switcher color.
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _primaryColorValue = Theme.of(context).colorScheme.primary.toARGB32();
    _routes = [];
    BuildContext? c = context;
    while (c != null) {
      final route = ModalRoute.of<dynamic>(c);
      if (route == null) break;
      _routes.add(route);
      c = route.navigator?.context;
    }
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
    // The pending callback is shared by every live title, so it is not canceled here: removing this
    // state first makes it safe, and refresh lets the next showing page rename the tab.
    UDocumentTitle.refresh();
    super.dispose();
  }

  // No ancestor lookups here: this runs from the post-frame callback. An empty route chain (no route
  // above this page) counts as showing, matching the previous walk.
  bool _showing() => _tickerEnabled && _routes.every((route) => route.isCurrent);

  @override
  Widget build(BuildContext context) {
    // Measured here, while the element is active, for the post-frame callback; see the cache note above.
    var depth = 0;
    context.visitAncestorElements((_) {
      depth++;
      return true;
    });
    _depth = depth;
    return widget.child;
  }
}
