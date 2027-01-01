import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/layout/two_columns.dart';
import '../../core/routing/routes.dart';
import '../../core/storage/page_cache.dart' show pageResumeMaxAge;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/fill_scrollable.dart';
import '../../shared/widgets/saved_copy.dart';
import '../../shared/widgets/skeleton.dart';
import '../../shared/widgets/user_menu.dart';
import '../auth/teacher_application.dart';
import '../onboarding/welcome_page.dart';
import '../outbox/outbox_notices.dart';
import '../study/study_home_card.dart';
import 'home_header.dart';
import 'home_live.dart';
import 'home_models.dart';
import 'home_repository.dart';
import 'home_sections.dart';
import 'home_today.dart';
import 'home_widgets.dart';
import 'shown_home.dart';

export 'home_sections.dart' show homeLiveRoute;

/// `/home` (SDD §22.10): a greeting, what is open now, today's classes, to-dos and the latest
/// announcements across every course, from one `GET /me/home`. Re-read when the server nudges over the
/// Home live channel (something opened or closed in one of the courses, see [homeLiveProvider]), on pull to
/// refresh, or when the visitor acts (an open item running out, mark all read, archiving a course).
/// Until the first answer it draws the copy kept on this device ([shownHomeProvider]), if there is one.
/// Switching tabs or refocusing the window shows the data already loaded. So does coming back to the app, until the data is older
/// than [pageResumeMaxAge]: then it is read again, with the old on screen meanwhile ([homeLiveProvider]).
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  @override
  void initState() {
    super.initState();
    // A brand-new student account: the welcome page, once (SDD §22.33).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showWelcome(context, ref);
    });
  }

  /// An open item ran out on screen: drop it with one fetch. Not behind another tab (TickerMode off).
  void _onExpired() {
    if (!mounted || !TickerMode.valuesOf(context).enabled) return;
    ref.invalidate(homeProvider);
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
    // Kept open while Home is shown: nudges from any course reload the summary.
    ref.watch(homeLiveProvider);
    final (value: home, :savedAt, :offline) = ref.watch(shownHomeProvider);
    final Widget body;
    if (home.hasValue) {
      // The same widgets for the copy and for the answer that replaces it, so the page stays where it is scrolled to.
      final (summary, from) = savedAt == null
          ? (homeOnOwnClock(ref, home.requireValue), null)
          : homeOfCopy(ref, home.requireValue, savedAt);
      body = _HomeContent(summary: summary, savedAt: from, offline: offline, refreshFailed: home.hasError, onExpired: _onExpired);
    } else {
      // Without the header there is still a way to the account page (and to signing out).
      final gutter = WindowSize.of(context).isCompact ? 16.0 : 24.0;
      body = Stack(
        children: [
          Positioned.fill(
            child: home.hasError
                ? FillScrollable(
                    child: ErrorView(error: home.error!, describe: ErrorCodeMapper.describe, onRetry: () => ref.invalidate(homeProvider)),
                  )
                : const HomeSkeleton(),
          ),
          PositionedDirectional(top: 16, end: gutter, child: const AccountButton(compact: true)),
        ],
      );
    }
    // No app bar: the greeting header at the top of the scroll view names the page (see HomeHeader).
    return UPage(
      documentTitle: l10n.homeTitle,
      body: SafeArea(
        bottom: false,
        child: URefresh(onRefresh: _pull, child: body),
      ),
    );
  }
}

class _HomeContent extends StatelessWidget {
  const _HomeContent({
    required this.summary,
    required this.savedAt,
    required this.offline,
    required this.refreshFailed,
    required this.onExpired,
  });
  final HomeSummary summary;

  /// When the oldest copy drawn from was written; null for the server's answer.
  final DateTime? savedAt;

  /// A copy, and the server cannot be reached.
  final bool offline;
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
      const TeacherApplicationNotice(margin: EdgeInsets.only(top: 12)),
      // After a restart this is the first page: what is still owed to the server (SDD §22.47).
      const OutboxNotices(padding: EdgeInsets.only(top: 12)),
      const StudyHomeCard(),
      if (savedAt case final at? when offline) SavedCopyNote(at, padding: const EdgeInsets.only(top: 12)),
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
                Icon(AppIcons.cloudOff, size: 20, color: context.appColors.brick),
                const SizedBox(width: 12),
                Expanded(child: Text(l10n.homeRefreshFailed, style: theme.textTheme.bodyMedium)),
              ],
            ),
          ),
        ),
      // D20: a shorter step from the header to what is open now; sections keep homeSectionGap between them.
      const SizedBox(height: 16),
    ];

    final saved = savedAt != null;
    final nothing = s.live.isEmpty && s.today.isEmpty && s.todo.isEmpty && s.announcements.isEmpty;
    void openTimetable() => context.go(Routes.timetable);
    if (nothing && !(saved && offline)) {
      return HomeFrame(
        key: const ValueKey('home-one-column'),
        children: [
          ...top,
          HomeAllClear(onOpenTimetable: openTimetable, claim: saved ? HomeClaim.awaited : HomeClaim.said),
        ],
      );
    }

    // Empty sections are left out; "today" keeps one short line so the day is never a blank.
    final left = <Widget>[
      if (s.live.isNotEmpty) HomeLiveSection(summary: s, onExpired: onExpired),
      if (s.today.isNotEmpty || s.todayKnown)
        HomeTodaySection(summary: s)
      else if (!offline)
        // Not "no classes today" while there may be some: the place of the line until the server says.
        const ExcludeSemantics(child: SkeletonBox(key: ValueKey('home-today-unknown'), height: 64)),
      // Nothing was due or new when the copy was made, which is not for the page to say now. The line above, when it is there, has
      // the way to the timetable.
      if (nothing) HomeAllClear(onOpenTimetable: s.todayKnown ? null : openTimetable, claim: HomeClaim.unknown),
    ];
    final right = <Widget>[
      if (s.todo.isNotEmpty) HomeTodoSection(summary: s),
      if (s.announcements.isNotEmpty) HomeAnnouncementsSection(summary: s, saved: saved),
    ];
    List<Widget> spaced(List<Widget> items) => [
      for (var i = 0; i < items.length; i++) ...[if (i > 0) gap, items[i]],
    ];

    Widget column(List<Widget> items) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(items));
    // One frame at every size, without a key: a fold or a rotation keeps the scroll position and the sections.
    final two = WindowSize.of(context).showsTwoPanes && right.isNotEmpty && left.isNotEmpty;
    return HomeFrame(
      two: two,
      children: [
        ...top,
        if (right.isEmpty)
          KeyedSubtree(key: const ValueKey('home-one-column'), child: column(left))
        else
          TwoColumns(name: 'home', two: two, gap: homeSectionGap, first: column(left), second: column(right)),
      ],
    );
  }
}
