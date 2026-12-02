import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/component_themes.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/widgets/countdown.dart';
import '../announcements/announcements_repository.dart';
import '../courses/course_models.dart';
import '../periods/period_models.dart' show minuteOfDay, periodRangeName;
import '../timetable/course_colors.dart';
import 'home_labels.dart';
import 'home_models.dart';
import 'home_repository.dart';
import 'home_widgets.dart';

/// Route a live row opens: attendance → the attendance tab; activity → the live tab (staff: that
/// activity in the console; students: the answering page, which shows whatever is open).
String homeLiveRoute(HomeLive item) {
  if (item.isAttendance) return Routes.courseTab(item.courseId, 'attendance');
  return item.role.isStaff ? '${Routes.courseTab(item.courseId, 'live')}/${item.id}' : Routes.courseTab(item.courseId, 'live');
}

// ─── Happening now ────────────────────────────────────────────────────────────────────────────────

/// Open attendance sheets and activities as paper cards with a course-colour spine. Callers leave it out
/// when empty.
class HomeLiveSection extends StatelessWidget {
  const HomeLiveSection({super.key, required this.summary, required this.onExpired});
  final HomeSummary summary;
  final VoidCallback onExpired;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      key: const ValueKey('home-live'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionHeader(title: l10n.homeLiveTitle, count: summary.live.length),
        for (var i = 0; i < summary.live.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          _LiveCard(item: summary.live[i], offsetMs: summary.offsetMs, onExpired: onExpired),
        ],
      ],
    );
  }
}

Color _spineOf(BuildContext context, String courseId) => courseHue(courseId).spineOf(Theme.of(context).brightness);

class _LiveCard extends StatelessWidget {
  const _LiveCard({required this.item, required this.offsetMs, required this.onExpired});
  final HomeLive item;
  final int offsetMs;
  final VoidCallback onExpired;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final done = !item.role.isStaff && item.done;
    void open() => context.go(homeLiveRoute(item));
    final Widget action;
    if (done) {
      action = Row(
        key: ValueKey('home-live-done-${item.id}'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_circle_outline, size: 20, color: c.success),
          const SizedBox(width: 6),
          Text(
            item.isAttendance ? l10n.homeCheckedIn : l10n.homeAnswered,
            style: theme.textTheme.labelLarge?.copyWith(color: c.onSuccessContainer),
          ),
        ],
      );
    } else {
      final label = Text(homeLiveActionLabel(l10n, item));
      action = item.role.isStaff
          ? FilledButton.icon(
              key: ValueKey('home-live-action-${item.id}'),
              onPressed: open,
              icon: const Icon(Icons.space_dashboard_outlined, size: 18),
              label: label,
            )
          : FilledButton(key: ValueKey('home-live-action-${item.id}'), onPressed: open, child: label);
    }
    return Material(
      key: ValueKey('home-live-${item.id}'),
      color: c.card,
      clipBehavior: Clip.antiAlias,
      shape: appCardShape(c, interactive: true, lineWidth: context.ruleWidth, radius: AppRadius.cover),
      child: InkWell(
        onTap: open,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CourseSpine(color: _spineOf(context, item.courseId), width: 6),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(homeLiveIcon(item), size: 16, color: c.inkSoft),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '${item.courseTitle} · ${homeLiveKindLabel(l10n, item)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(color: c.inkSoft),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 14),
                      _LiveFooter(item: item, offsetMs: offsetMs, onExpired: onExpired, action: action),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Countdown (or "open") on the left, the action on the right, and a thin line toward `ends_at`.
/// Ticks every second from the injectable clock plus the server offset (C-SYS-03).
class _LiveFooter extends ConsumerStatefulWidget {
  const _LiveFooter({required this.item, required this.offsetMs, required this.onExpired, required this.action});
  final HomeLive item;
  final int offsetMs;
  final VoidCallback onExpired;
  final Widget action;

  @override
  ConsumerState<_LiveFooter> createState() => _LiveFooterState();
}

class _LiveFooterState extends ConsumerState<_LiveFooter> {
  Timer? _timer;
  bool _done = false;

  int get _now => ref.read(clockProvider)().millisecondsSinceEpoch + widget.offsetMs;

  @override
  void initState() {
    super.initState();
    if (widget.item.endsAt == null) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      final ends = widget.item.endsAt;
      if (!_done && ends != null && ends - _now <= 0) {
        _done = true;
        widget.onExpired();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final ends = widget.item.endsAt;
    final opened = widget.item.openedAt;
    final now = _now;
    final Widget status;
    double? progress;
    if (ends != null) {
      final text = Countdown.format(ends - now);
      status = Semantics(
        label: l10n.homeTimeLeft(text),
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.timer_outlined, size: 22, color: c.brick),
            const SizedBox(width: 6),
            Text(
              text,
              key: const ValueKey('countdown'),
              style: theme.textTheme.headlineSmall?.copyWith(color: c.brick),
            ),
          ],
        ),
      );
      if (opened != null && ends > opened) progress = ((now - opened) / (ends - opened)).clamp(0.0, 1.0);
    } else {
      status = Row(
        mainAxisSize: MainAxisSize.min,
        children: [PaperTag(l10n.homeOpenNoTimer, variant: PaperTagVariant.brick)],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [status, widget.action],
        ),
        if (progress != null) ...[
          const SizedBox(height: 12),
          LinearProgressIndicator(
            key: ValueKey('home-live-progress-${widget.item.id}'),
            value: progress,
            minHeight: 2,
            color: c.ink,
            backgroundColor: c.line,
          ),
        ],
      ],
    );
  }
}

// ─── Today's classes ──────────────────────────────────────────────────────────────────────────────

enum _ClassState { finished, current, next, later }

/// Today's meetings: the class in progress (or, failing that, the next) as a course cover, the others as
/// ruled rows with a spine; finished ones greyed. With no classes: one short line and a link to the timetable.
class HomeTodaySection extends ConsumerWidget {
  const HomeTodaySection({super.key, required this.summary});
  final HomeSummary summary;

  /// "N 分鐘後" shows when the next class starts within this many minutes.
  static const soonMinutes = 120;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final rows = summary.today;
    if (rows.isEmpty) {
      return Container(
        key: const ValueKey('home-today-empty'),
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 4),
        decoration: BoxDecoration(
          border: Border.symmetric(
            horizontal: BorderSide(color: c.line, width: context.ruleWidth),
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.event_available_outlined, color: c.muted),
            const SizedBox(width: 12),
            Expanded(child: Text(l10n.homeTodayEmpty, style: theme.textTheme.bodyLarge)),
            TextButton(onPressed: () => context.go(Routes.timetable), child: Text(l10n.homeOpenTimetable)),
          ],
        ),
      );
    }
    final now = minuteOfDayOf(taipeiTime(ref.watch(clockProvider)().millisecondsSinceEpoch + summary.offsetMs));
    final current = rows.indexWhere((t) => minuteOfDay(t.startTime) <= now && now < minuteOfDay(t.endTime));
    final next = rows.indexWhere((t) => minuteOfDay(t.startTime) > now);
    _ClassState state(int i) {
      if (i == current) return _ClassState.current;
      if (i == next) return _ClassState.next;
      return minuteOfDay(rows[i].endTime) <= now ? _ClassState.finished : _ClassState.later;
    }

    bool hero(int i) => state(i) == _ClassState.current || (state(i) == _ClassState.next && current < 0);
    final children = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      final h = hero(i);
      final prevHero = i > 0 && hero(i - 1);
      if (!h && (i == 0 || !prevHero)) children.add(RuleDivider(strong: i == 0));
      children.add(
        _TimelineRow(
          key: ValueKey('home-today-${rows[i].meetingId.isEmpty ? i : rows[i].meetingId}'),
          row: rows[i],
          state: state(i),
          now: now,
          hero: h,
        ),
      );
      if (!h && (i == rows.length - 1)) children.add(const RuleDivider());
    }
    return Column(
      key: const ValueKey('home-today'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionHeader(title: l10n.homeTodayTitle, count: rows.length),
        ...children,
      ],
    );
  }
}

/// One class of today. The one in progress (or, failing that, the next) is a card like the course list's; the others are
/// quiet rows: course-colour spine, name / room, and the time in a [PaperTag] on the right.
class _TimelineRow extends StatelessWidget {
  const _TimelineRow({super.key, required this.row, required this.state, required this.now, required this.hero});
  final HomeToday row;
  final _ClassState state;
  final int now;
  final bool hero;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final spine = _spineOf(context, row.courseId);
    final finished = state == _ClassState.finished;
    final period = periodRangeName(
      l10n,
      row.fromLabel.isEmpty ? '${row.periodFrom + 1}' : row.fromLabel,
      row.toLabel.isEmpty ? '${row.periodTo + 1}' : row.toLabel,
    );
    final start = minuteOfDay(row.startTime);
    final end = minuteOfDay(row.endTime);
    final location = row.location;
    final hasLocation = location != null && location.isNotEmpty;
    final detail = hasLocation ? '$period · $location' : period;
    final range = '${row.startTime}–${row.endTime}';
    // A hand-added class has no course: it opens the timetable instead.
    void open() => context.go(row.personal ? Routes.timetable : Routes.course(row.courseId));

    if (hero) {
      final current = state == _ClassState.current;
      final soon = !current && start - now <= HomeTodaySection.soonMinutes;
      final remaining = TextStyle(color: c.brick, fontWeight: FontWeight.w700, fontSize: 14);
      final Widget? tail = current
          ? Text(l10n.homeClassEndsIn(end - now), style: theme.textTheme.labelLarge?.merge(remaining))
          : soon
          ? Text(
              l10n.homeClassStartsInBig(start - now),
              key: const ValueKey('home-today-starts-in'),
              style: theme.textTheme.labelLarge?.merge(remaining),
            )
          : null;
      // Same card as the course list: course-colour spine, everything left-aligned. In progress: a brick
      // frame, like the class in progress on the timetable.
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Material(
          color: c.card,
          clipBehavior: Clip.antiAlias,
          shape: current
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.cover),
                  side: BorderSide(color: c.brick, width: 1.5),
                )
              : appCardShape(c, interactive: true, lineWidth: context.ruleWidth, radius: AppRadius.cover),
          child: InkWell(
            onTap: open,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CourseSpine(color: spine, width: 6),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              PaperTag(
                                current ? l10n.homeInProgress : l10n.homeNext,
                                key: ValueKey(current ? 'home-today-current' : 'home-today-next'),
                                variant: current ? PaperTagVariant.brick : PaperTagVariant.normal,
                              ),
                              const Spacer(),
                              ?tail,
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            row.courseTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.serifStyle(20, c.ink, height: 1.3),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: c.inkSoft),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Icon(Icons.schedule_outlined, size: 15, color: c.muted),
                              const SizedBox(width: 6),
                              Text(range, style: theme.textTheme.bodySmall?.copyWith(color: c.inkSoft)),
                            ],
                          ),
                          if (current && end > start) ...[
                            const SizedBox(height: 8),
                            LinearProgressIndicator(
                              key: const ValueKey('home-today-progress'),
                              value: ((now - start) / (end - start)).clamp(0.0, 1.0),
                              minHeight: 3,
                              color: c.brick,
                              backgroundColor: c.line,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final muted = c.muted;
    return InkWell(
      onTap: open,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CourseSpine(color: finished ? c.lineStrong : spine, width: 5),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      row.courseTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(color: finished ? muted : c.ink),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (state == _ClassState.next) ...[
                    PaperTag(l10n.homeNext, key: const ValueKey('home-today-next')),
                    const SizedBox(height: 4),
                  ],
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (finished) ...[
                        Icon(Icons.check_rounded, size: 16, color: muted, semanticLabel: l10n.homeClassFinished),
                        const SizedBox(width: 4),
                      ],
                      PaperTag(range, variant: finished ? PaperTagVariant.muted : PaperTagVariant.normal),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── To-do ────────────────────────────────────────────────────────────────────────────────────────

/// Assignments to hand in (students) or to review (staff). Callers leave it out when empty.
class HomeTodoSection extends ConsumerWidget {
  const HomeTodoSection({super.key, required this.summary});
  final HomeSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now = ref.watch(clockProvider)();
    return Column(
      key: const ValueKey('home-todo'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionHeader(title: l10n.homeTodoTitle, count: summary.todo.length),
        HomeListCard(
          children: [for (final t in summary.todo) _TodoRow(todo: t, now: now)],
        ),
      ],
    );
  }
}

class _TodoRow extends StatelessWidget {
  const _TodoRow({required this.todo, required this.now});
  final HomeTodo todo;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final t = todo;
    final when = t.dueAt == null ? l10n.homeNoDue : relativeDue(l10n, t.dueAt!, now);
    final variant = switch (dueUrgency(t.dueAt, now)) {
      DueUrgency.urgent => PaperTagVariant.brick,
      DueUrgency.soon => PaperTagVariant.normal,
      DueUrgency.later => PaperTagVariant.muted,
    };
    final chip = Semantics(
      label: t.dueAt == null ? when : l10n.homeDue(when),
      excludeSemantics: true,
      child: PaperTag(
        when,
        key: ValueKey('home-todo-due-${t.assignmentId}'),
        variant: variant,
        icon: t.dueAt == null ? Icons.all_inclusive : Icons.schedule,
      ),
    );
    final roster = t.rosterCount;
    return InkWell(
      key: ValueKey('home-todo-${t.assignmentId}'),
      onTap: () => context.go('${Routes.courseTab(t.courseId, 'assignments')}/${t.assignmentId}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CourseSpine(color: _spineOf(context, t.courseId), width: 4),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      '${t.courseTitle} · ${t.isReview ? l10n.homeToReview : l10n.homeToSubmit}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                    if (t.isReview) ...[
                      const SizedBox(height: 8),
                      Row(
                        key: ValueKey('home-todo-progress-${t.assignmentId}'),
                        children: [
                          Expanded(
                            child: LinearProgressIndicator(
                              value: roster > 0 ? (t.submittedCount / roster).clamp(0.0, 1.0) : 0,
                              minHeight: 4,
                              color: c.ink,
                              backgroundColor: c.line,
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Wraps rather than overflowing on narrow rows with large text.
                          Flexible(child: Text(l10n.homeSubmittedOf(t.submittedCount, roster), style: theme.textTheme.labelSmall)),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Align(alignment: Alignment.topRight, child: chip),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Announcements ────────────────────────────────────────────────────────────────────────────────

/// Latest announcements across courses; unread ones bold with a dot. Callers leave it out when empty.
class HomeAnnouncementsSection extends ConsumerStatefulWidget {
  const HomeAnnouncementsSection({super.key, required this.summary});
  final HomeSummary summary;

  @override
  ConsumerState<HomeAnnouncementsSection> createState() => _HomeAnnouncementsSectionState();
}

class _HomeAnnouncementsSectionState extends ConsumerState<HomeAnnouncementsSection> {
  bool _busy = false;

  /// Marks every course with an unread row here as read (one call per course), then reloads.
  Future<void> _markAllRead() async {
    final courses = {
      for (final a in widget.summary.announcements)
        if (!a.isRead) a.courseId,
    };
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final describe = ErrorCodeMapper.describe;
    try {
      final repo = ref.read(announcementsRepositoryProvider);
      for (final cid in courses) {
        await repo.markAllRead(cid);
        ref.invalidate(announcementUnreadProvider(cid));
      }
    } on Object catch (e) {
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(describe(context, e))));
    } finally {
      if (mounted) setState(() => _busy = false);
      ref.invalidate(homeProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final summary = widget.summary;
    final now = DateTime.fromMillisecondsSinceEpoch(ref.watch(clockProvider)().millisecondsSinceEpoch + summary.offsetMs);
    final anyUnread = summary.announcements.any((a) => !a.isRead);
    return Column(
      key: const ValueKey('home-announcements'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionHeader(
          title: l10n.homeAnnTitle,
          trailing: [
            if (summary.unreadCount > 0)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: PaperTag(l10n.homeUnreadCount(summary.unreadCount), key: const ValueKey('home-unread-count')),
              ),
            if (anyUnread)
              IconButton(
                key: const ValueKey('home-mark-all-read'),
                tooltip: l10n.homeMarkAllRead,
                onPressed: _busy ? null : _markAllRead,
                icon: const Icon(Icons.done_all),
              ),
          ],
        ),
        HomeListCard(
          children: [for (final a in summary.announcements) _AnnouncementRow(announcement: a, now: now)],
        ),
      ],
    );
  }
}

class _AnnouncementRow extends StatelessWidget {
  const _AnnouncementRow({required this.announcement, required this.now});
  final HomeAnnouncement announcement;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    final l10n = AppLocalizations.of(context);
    final a = announcement;
    return InkWell(
      key: ValueKey('home-ann-${a.id}'),
      onTap: () => context.go('${Routes.courseTab(a.courseId, 'announcements')}/${a.id}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CourseSpine(color: _spineOf(context, a.courseId), width: 4),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      a.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge?.copyWith(fontWeight: a.isRead ? FontWeight.w400 : FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${a.courseTitle} · ${relativePast(l10n, a.publishedAt, now)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (!a.isRead) ...[
                const SizedBox(width: 12),
                Center(
                  child: SizedBox(
                    key: ValueKey('home-ann-unread-${a.id}'),
                    width: 8,
                    height: 8,
                    child: ColoredBox(color: c.accent),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
