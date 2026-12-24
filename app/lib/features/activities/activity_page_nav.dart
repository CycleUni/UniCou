import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// The staff pages of one activity (`/courses/{cid}/activities/{aid}/{segment}`), in three groups.
enum ActivityPageGroup { grade, monitor, stats }

const _pages = <ActivityPageGroup, List<String>>{
  ActivityPageGroup.grade: ['review', 'grading', 'clusters', 'corrections', 'answer-patterns'],
  ActivityPageGroup.monitor: ['monitor', 'windows', 'seb'],
  ActivityPageGroup.stats: ['exam-stats', 'item-analysis'],
};

String _pageLabel(AppLocalizations l10n, String segment) => switch (segment) {
  'review' => l10n.liveReview,
  'grading' => l10n.gradingTitle,
  'clusters' => l10n.clusterTitle,
  'corrections' => l10n.corrTitle,
  'answer-patterns' => l10n.patternsTitle,
  'monitor' => l10n.examMonitorTitle,
  'windows' => l10n.examWindowsTitle,
  'seb' => l10n.sebTitle,
  'exam-stats' => l10n.examStatsTitle,
  'item-analysis' => l10n.itemAnalysisTitle,
  _ => segment,
};

/// The group a page segment belongs to (null for anything that is not one of the staff pages).
ActivityPageGroup? activityPageGroupOf(String segment) {
  for (final e in _pages.entries) {
    if (e.value.contains(segment)) return e.key;
  }
  return null;
}

/// Top of each staff page of an activity: three groups (grading / monitoring / statistics) and the pages of the
/// group in view, so a teacher moves between them without going back to the activity first. It reads the current
/// address (the routes are unchanged, so deep links keep working) and replaces the page instead of stacking a new
/// one. Draws nothing where there is no router or the address is not an activity page (tests, other routes).
class ActivityPageNav extends StatelessWidget {
  const ActivityPageNav({super.key, this.beforeLeave});

  /// Asked before moving to another page (unsaved edits); false stays.
  final Future<bool> Function()? beforeLeave;

  @override
  Widget build(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router == null) return const SizedBox.shrink();
    final seg = router.routeInformationProvider.value.uri.pathSegments;
    if (seg.length != 5 || seg[0] != 'courses' || seg[2] != 'activities') return const SizedBox.shrink();
    final current = seg[4];
    final group = activityPageGroupOf(current);
    if (group == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final base = '/courses/${seg[1]}/activities/${seg[3]}';
    String groupLabel(ActivityPageGroup g) => switch (g) {
      ActivityPageGroup.grade => l10n.actNavGrade,
      ActivityPageGroup.monitor => l10n.actNavMonitor,
      ActivityPageGroup.stats => l10n.actNavStats,
    };
    Future<void> open(String segment) async {
      if (segment == current) return;
      if (beforeLeave != null && !await beforeLeave!()) return;
      if (context.mounted) context.replace('$base/$segment');
    }

    return Semantics(
      container: true,
      label: l10n.actNavLabel,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final g in ActivityPageGroup.values)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: UChip(
                        key: ValueKey('act-nav-group-${g.name}'),
                        label: groupLabel(g),
                        selected: g == group,
                        showCheck: false,
                        // A group opens on its first page.
                        onSelected: (_) => g == group ? null : open(_pages[g]!.first),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final p in _pages[group]!)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: _InView(
                        when: p == current,
                        child: UChip(
                          key: ValueKey('act-nav-$p'),
                          label: _pageLabel(l10n, p),
                          selected: p == current,
                          showCheck: false,
                          onSelected: (_) => open(p),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Scrolls its row so that the chosen page's chip is on screen: on a phone the row is wider than the window.
class _InView extends StatefulWidget {
  const _InView({required this.when, required this.child});
  final bool when;
  final Widget child;

  @override
  State<_InView> createState() => _InViewState();
}

class _InViewState extends State<_InView> {
  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void didUpdateWidget(_InView old) {
    super.didUpdateWidget(old);
    if (!old.when) _show();
  }

  void _show() {
    if (!widget.when) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final row = Scrollable.maybeOf(context, axis: Axis.horizontal);
      final box = context.findRenderObject();
      // Only this row: Scrollable.ensureVisible would also scroll the page around it.
      if (row != null && box != null) row.position.ensureVisible(box, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
