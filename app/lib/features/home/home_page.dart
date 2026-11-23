import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/routing/routes.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../courses/course_models.dart';
import '../periods/period_models.dart' show periodRangeName;
import 'home_labels.dart';
import 'home_models.dart';
import 'home_repository.dart';

/// Route a live row opens: attendance → the attendance tab; activity → the live tab (staff: that
/// activity in the console; students: the answering page, which shows whatever is open).
String homeLiveRoute(HomeLive item) {
  if (item.isAttendance) return Routes.courseTab(item.courseId, 'attendance');
  return item.role.isStaff ? '${Routes.courseTab(item.courseId, 'live')}/${item.id}' : Routes.courseTab(item.courseId, 'live');
}

/// `/home` (SDD §22.10): what is open now, today's classes, to-dos and the latest announcements across
/// every course, from one `GET /me/home`. Refreshed by pull, on app resume and every 30 s while visible.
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
      body = const SkeletonList(count: 4);
    }
    return Scaffold(
      appBar: AppBar(title: Text(l10n.homeTitle)),
      body: RefreshIndicator(onRefresh: _pull, child: body),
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
    final live = _LiveSection(summary: summary, onExpired: onExpired);
    final today = _TodaySection(summary: summary);
    final todo = _TodoSection(summary: summary);
    final ann = _AnnouncementsSection(summary: summary);
    const gap = SizedBox(height: 16);
    final note = refreshFailed
        ? Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              l10n.homeRefreshFailed,
              key: const ValueKey('home-refresh-failed'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          )
        : null;
    if (WindowSize.of(context).showsTwoPanes) {
      return ListView(
        key: const ValueKey('home-two-columns'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          ?note,
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Column(children: [live, gap, today])),
              const SizedBox(width: 16),
              Expanded(child: Column(children: [todo, gap, ann])),
            ],
          ),
        ],
      );
    }
    return ListView(
      key: const ValueKey('home-one-column'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [?note, live, gap, today, gap, todo, gap, ann],
    );
  }
}

/// A titled card; [empty] when there are no rows.
class _Section extends StatelessWidget {
  const _Section({super.key, required this.icon, required this.title, required this.children, required this.empty, this.trailing});
  final IconData icon;
  final String title;
  final Widget? trailing;
  final List<Widget> children;
  final String empty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
                  ?trailing,
                ],
              ),
            ),
            if (children.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Text(empty, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              )
            else
              ...children,
          ],
        ),
      ),
    );
  }
}

class _LiveSection extends StatelessWidget {
  const _LiveSection({required this.summary, required this.onExpired});
  final HomeSummary summary;
  final VoidCallback onExpired;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return _Section(
      key: const ValueKey('home-live'),
      icon: Icons.bolt_outlined,
      title: l10n.homeLiveTitle,
      empty: l10n.homeLiveEmpty,
      children: [
        for (final item in summary.live)
          ListTile(
            key: ValueKey('home-live-${item.id}'),
            leading: Icon(homeLiveIcon(item)),
            title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text('${item.courseTitle} · ${homeLiveKindLabel(l10n, item)}'),
            trailing: !item.role.isStaff && item.done
                ? Row(
                    key: ValueKey('home-live-done-${item.id}'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle, size: 18, color: Colors.green.shade600),
                      const SizedBox(width: 4),
                      Text(item.isAttendance ? l10n.homeCheckedIn : l10n.homeAnswered),
                    ],
                  )
                : item.endsAt != null
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.timer_outlined, size: 18, color: theme.colorScheme.primary),
                      const SizedBox(width: 4),
                      Countdown(endsAt: item.endsAt!, offsetMs: summary.offsetMs, onDone: onExpired, style: theme.textTheme.titleMedium),
                    ],
                  )
                : const Icon(Icons.chevron_right),
            onTap: () => context.go(homeLiveRoute(item)),
          ),
      ],
    );
  }
}

class _TodaySection extends ConsumerWidget {
  const _TodaySection({required this.summary});
  final HomeSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final now = minuteOfDayOf(taipeiTime(ref.watch(clockProvider)().millisecondsSinceEpoch + summary.offsetMs));
    final rows = summary.today;
    final current = rows.indexWhere((t) => minuteOfDay(t.startTime) <= now && now < minuteOfDay(t.endTime));
    final next = rows.indexWhere((t) => minuteOfDay(t.startTime) > now);
    return _Section(
      key: const ValueKey('home-today'),
      icon: Icons.today_outlined,
      title: l10n.homeTodayTitle,
      empty: l10n.homeTodayEmpty,
      children: [
        for (var i = 0; i < rows.length; i++)
          Builder(
            builder: (context) {
              final t = rows[i];
              final past = minuteOfDay(t.endTime) <= now;
              final muted = past ? theme.colorScheme.onSurfaceVariant : null;
              final String? tag = i == current ? l10n.homeInProgress : (i == next ? l10n.homeNext : null);
              return ListTile(
                key: ValueKey('home-today-${t.meetingId.isEmpty ? i : t.meetingId}'),
                selected: i == current,
                selectedTileColor: theme.colorScheme.primaryContainer,
                selectedColor: theme.colorScheme.onPrimaryContainer,
                leading: Text(
                  periodRangeName(
                    l10n,
                    t.fromLabel.isEmpty ? '${t.periodFrom + 1}' : t.fromLabel,
                    t.toLabel.isEmpty ? '${t.periodTo + 1}' : t.toLabel,
                  ),
                  style: theme.textTheme.titleSmall?.copyWith(color: muted),
                ),
                title: Text(t.courseTitle, style: TextStyle(color: muted)),
                subtitle: Text(['${t.startTime}–${t.endTime}', if (t.location != null && t.location!.isNotEmpty) t.location!].join(' · ')),
                trailing: tag == null
                    ? null
                    : Container(
                        key: ValueKey(i == current ? 'home-today-current' : 'home-today-next'),
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: i == current ? theme.colorScheme.primary : theme.colorScheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          tag,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: i == current ? theme.colorScheme.onPrimary : theme.colorScheme.onSecondaryContainer,
                          ),
                        ),
                      ),
                onTap: () => context.go(Routes.course(t.courseId)),
              );
            },
          ),
      ],
    );
  }
}

class _TodoSection extends ConsumerWidget {
  const _TodoSection({required this.summary});
  final HomeSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now = ref.watch(clockProvider)();
    return _Section(
      key: const ValueKey('home-todo'),
      icon: Icons.checklist_outlined,
      title: l10n.homeTodoTitle,
      empty: l10n.homeTodoEmpty,
      children: [
        for (final t in summary.todo)
          ListTile(
            key: ValueKey('home-todo-${t.assignmentId}'),
            leading: Icon(t.isReview ? Icons.fact_check_outlined : Icons.upload_file_outlined),
            title: Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              [
                t.courseTitle,
                t.isReview ? l10n.homeToReview : l10n.homeToSubmit,
                if (t.isReview) l10n.homeSubmittedOf(t.submittedCount, t.rosterCount),
                if (t.dueAt == null) l10n.homeNoDue else l10n.homeDue(relativeDue(l10n, t.dueAt!, now)),
              ].join(' · '),
            ),
            onTap: () => context.go('${Routes.courseTab(t.courseId, 'assignments')}/${t.assignmentId}'),
          ),
      ],
    );
  }
}

class _AnnouncementsSection extends StatelessWidget {
  const _AnnouncementsSection({required this.summary});
  final HomeSummary summary;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return _Section(
      key: const ValueKey('home-announcements'),
      icon: Icons.campaign_outlined,
      title: l10n.homeAnnTitle,
      empty: l10n.homeAnnEmpty,
      trailing: summary.unreadCount > 0
          ? Container(
              key: const ValueKey('home-unread-count'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: theme.colorScheme.primary, borderRadius: BorderRadius.circular(12)),
              child: Text(
                l10n.homeUnreadCount(summary.unreadCount),
                style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onPrimary),
              ),
            )
          : null,
      children: [
        for (final a in summary.announcements)
          ListTile(
            key: ValueKey('home-ann-${a.id}'),
            leading: SizedBox(
              width: 12,
              child: a.isRead
                  ? null
                  : Center(
                      child: Container(
                        key: ValueKey('home-ann-unread-${a.id}'),
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(color: theme.colorScheme.primary, shape: BoxShape.circle),
                      ),
                    ),
            ),
            minLeadingWidth: 12,
            title: Text(
              a.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: a.isRead ? null : const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text('${a.courseTitle} · ${shortDateTime(a.publishedAt)}'),
            onTap: () => context.go('${Routes.courseTab(a.courseId, 'announcements')}/${a.id}'),
          ),
      ],
    );
  }
}
