import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/error_view.dart';
import 'home_header.dart';
import 'home_models.dart';
import 'home_repository.dart';
import 'home_sections.dart';
import 'home_widgets.dart';

export 'home_sections.dart' show homeLiveRoute;

/// `/home` (SDD §22.10): a greeting, what is open now, today's classes, to-dos and the latest
/// announcements across every course, from one `GET /me/home`. Refreshed by pull, on app resume and
/// every 30 s while visible.
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  static const refreshEvery = Duration(seconds: 30);

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  late final AppLifecycleListener _lifecycle;
  Timer? _timer;
  bool _visible = false;
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
  }

  /// Visible = ticking: hidden branches of the top-level shell and pages covered by a course page are
  /// built with TickerMode off, so no polling happens behind them.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible == _visible) return;
    _visible = visible;
    _timer?.cancel();
    _timer = null;
    if (!visible) return;
    _timer = Timer.periodic(HomePage.refreshEvery, (_) => _refresh());
    // Coming back to the tab (or from a course page): show fresh data right away.
    // (After this frame: providers cannot change while widgets build.)
    if (_shown) WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    _shown = true;
  }

  void _refresh() {
    if (!mounted || !_visible) return;
    ref.invalidate(homeProvider);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _pull() async {
    try {
      final done = ref.refresh(homeProvider.future);
      await done;
    } on Object {
      // Shown by the page (error view or the "refresh failed" note).
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final home = ref.watch(homeProvider);
    final Widget body;
    if (home.hasValue) {
      body = _HomeContent(summary: home.requireValue, refreshFailed: home.hasError, onExpired: _refresh);
    } else if (home.hasError) {
      body = _Scrollable(
        child: ErrorView(error: home.error!, describe: ErrorCodeMapper.describe, onRetry: () => ref.invalidate(homeProvider)),
      );
    } else {
      body = const HomeSkeleton();
    }
    // No app bar: the greeting header at the top of the scroll view names the page (see HomeHeader).
    return Title(
      title: l10n.homeTitle,
      color: Theme.of(context).colorScheme.primary,
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: RefreshIndicator(onRefresh: _pull, child: body),
        ),
      ),
    );
  }
}

/// Lets pull-to-refresh work on a page that does not fill the screen.
class _Scrollable extends StatelessWidget {
  const _Scrollable({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) => SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: c.maxHeight),
        child: Center(child: child),
      ),
    ),
  );
}

class _HomeContent extends StatelessWidget {
  const _HomeContent({required this.summary, required this.refreshFailed, required this.onExpired});
  final HomeSummary summary;
  final bool refreshFailed;
  final VoidCallback onExpired;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = summary;
    const gap = SizedBox(height: homeSectionGap);
    final top = <Widget>[
      HomeHeader(summary: s),
      if (refreshFailed)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Container(
            key: const ValueKey('home-refresh-failed'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              border: Border.all(color: context.appColors.brick, width: context.ruleWidth),
              borderRadius: BorderRadius.circular(AppRadius.tag),
            ),
            child: Row(
              children: [
                Icon(Icons.cloud_off_outlined, size: 20, color: context.appColors.brick),
                const SizedBox(width: 12),
                Expanded(child: Text(l10n.homeRefreshFailed, style: theme.textTheme.bodyMedium)),
              ],
            ),
          ),
        ),
      gap,
    ];

    final allClear = s.live.isEmpty && s.today.isEmpty && s.todo.isEmpty && s.announcements.isEmpty;
    if (allClear) {
      return HomeFrame(
        key: const ValueKey('home-one-column'),
        children: [
          ...top,
          HomeAllClear(onOpenTimetable: () => context.go(Routes.timetable)),
        ],
      );
    }

    // Empty sections are left out; "today" keeps one short line so the day is never a blank.
    final left = <Widget>[if (s.live.isNotEmpty) HomeLiveSection(summary: s, onExpired: onExpired), HomeTodaySection(summary: s)];
    final right = <Widget>[
      if (s.todo.isNotEmpty) HomeTodoSection(summary: s),
      if (s.announcements.isNotEmpty) HomeAnnouncementsSection(summary: s),
    ];
    List<Widget> spaced(List<Widget> items) => [
      for (var i = 0; i < items.length; i++) ...[if (i > 0) gap, items[i]],
    ];

    if (WindowSize.of(context).showsTwoPanes && right.isNotEmpty) {
      return HomeFrame(
        key: const ValueKey('home-two-columns'),
        maxWidth: homeMaxWidth,
        children: [
          ...top,
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(left)),
              ),
              const SizedBox(width: homeSectionGap),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(right)),
              ),
            ],
          ),
        ],
      );
    }
    return HomeFrame(
      key: const ValueKey('home-one-column'),
      children: [
        ...top,
        ...spaced([...left, ...right]),
      ],
    );
  }
}
