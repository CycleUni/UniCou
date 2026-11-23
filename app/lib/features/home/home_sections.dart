import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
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

/// Open attendance sheets and activities as course-tinted cards. Callers leave it out when empty.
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
        HomeSectionHeader(icon: Icons.bolt_outlined, title: l10n.homeLiveTitle, count: summary.live.length),
        for (var i = 0; i < summary.live.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          _LiveCard(item: summary.live[i], offsetMs: summary.offsetMs, onExpired: onExpired),
        ],
      ],
    );
  }
}

class _LiveCard extends StatelessWidget {
  const _LiveCard({required this.item, required this.offsetMs, required this.onExpired});
  final HomeLive item;
  final int offsetMs;
  final VoidCallback onExpired;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final cs = courseScheme(context, item.courseId);
    final done = !item.role.isStaff && item.done;
    void open() => context.go(homeLiveRoute(item));
    final Widget action;
    if (done) {
      action = Row(
        key: ValueKey('home-live-done-${item.id}'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_circle_rounded, size: 20, color: cs.primary),
          const SizedBox(width: 6),
          Text(
            item.isAttendance ? l10n.homeCheckedIn : l10n.homeAnswered,
            style: theme.textTheme.labelLarge?.copyWith(color: cs.onPrimaryContainer, fontWeight: FontWeight.w600),
          ),
        ],
      );
    } else {
      final style = FilledButton.styleFrom(backgroundColor: cs.primary, foregroundColor: cs.onPrimary);
      final label = Text(homeLiveActionLabel(l10n, item));
      action = item.role.isStaff
          ? FilledButton.icon(
              key: ValueKey('home-live-action-${item.id}'),
              style: style,
              onPressed: open,
              icon: const Icon(Icons.space_dashboard_outlined, size: 18),
              label: label,
            )
          : FilledButton(key: ValueKey('home-live-action-${item.id}'), style: style, onPressed: open, child: label);
    }
    return Material(
      key: ValueKey('home-live-${item.id}'),
      color: cs.primaryContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(homeRadius)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle),
                    child: Icon(homeLiveIcon(item), color: cs.onPrimary, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${item.courseTitle} · ${homeLiveKindLabel(l10n, item)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(color: cs.onPrimaryContainer.withValues(alpha: 0.8)),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(color: cs.onPrimaryContainer, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _LiveFooter(item: item, offsetMs: offsetMs, onExpired: onExpired, scheme: cs, action: action),
            ],
          ),
        ),
      ),
    );
  }
}

/// Countdown (or "open") on the left, the action on the right, and a thin bar toward `ends_at`.
/// Ticks every second from the injectable clock plus the server offset (C-SYS-03).
class _LiveFooter extends ConsumerStatefulWidget {
  const _LiveFooter({required this.item, required this.offsetMs, required this.onExpired, required this.scheme, required this.action});
  final HomeLive item;
  final int offsetMs;
  final VoidCallback onExpired;
  final ColorScheme scheme;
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
    final cs = widget.scheme;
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
            Icon(Icons.timer_outlined, size: 22, color: cs.onPrimaryContainer),
            const SizedBox(width: 6),
            Text(
              text,
              key: const ValueKey('countdown'),
              style: theme.textTheme.headlineSmall?.copyWith(
                color: cs.onPrimaryContainer,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      );
      if (opened != null && ends > opened) progress = ((now - opened) / (ends - opened)).clamp(0.0, 1.0);
    } else {
      status = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text(l10n.homeOpenNoTimer, style: theme.textTheme.labelLarge?.copyWith(color: cs.onPrimaryContainer)),
        ],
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
            minHeight: 4,
            borderRadius: BorderRadius.circular(2),
            color: cs.primary,
            backgroundColor: cs.primary.withValues(alpha: 0.16),
          ),
        ],
      ],
    );
  }
}

// ─── Today's classes ──────────────────────────────────────────────────────────────────────────────

enum _ClassState { finished, current, next, later }

/// Today's meetings as a vertical timeline: the class in progress filled with its colour, the next one
/// marked, finished ones muted. With no classes: one short line and a link to the timetable.
class HomeTodaySection extends ConsumerWidget {
  const HomeTodaySection({super.key, required this.summary});
  final HomeSummary summary;

  /// "還有 N 分鐘" shows when the next class starts within this many minutes.
  static const soonMinutes = 120;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final rows = summary.today;
    if (rows.isEmpty) {
      return Container(
        key: const ValueKey('home-today-empty'),
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerLow, borderRadius: BorderRadius.circular(homeRadius)),
        child: Row(
          children: [
            Icon(Icons.event_available_outlined, color: theme.colorScheme.onSurfaceVariant),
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

    return Column(
      key: const ValueKey('home-today'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionHeader(icon: Icons.today_outlined, title: l10n.homeTodayTitle, count: rows.length),
        for (var i = 0; i < rows.length; i++)
          _TimelineRow(
            key: ValueKey('home-today-${rows[i].meetingId.isEmpty ? i : rows[i].meetingId}'),
            row: rows[i],
            state: state(i),
            now: now,
            first: i == 0,
            last: i == rows.length - 1,
          ),
      ],
    );
  }
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({super.key, required this.row, required this.state, required this.now, required this.first, required this.last});
  final HomeToday row;
  final _ClassState state;
  final int now;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cs = courseScheme(context, row.courseId);
    final finished = state == _ClassState.finished;
    final period = periodRangeName(
      l10n,
      row.fromLabel.isEmpty ? '${row.periodFrom + 1}' : row.fromLabel,
      row.toLabel.isEmpty ? '${row.periodTo + 1}' : row.toLabel,
    );
    final railText = finished ? scheme.onSurfaceVariant : scheme.onSurface;
    final line = scheme.outlineVariant;

    final (Color bg, Color fg) = switch (state) {
      _ClassState.current => (cs.primary, cs.onPrimary),
      _ClassState.finished => (scheme.surfaceContainerLow, scheme.onSurfaceVariant),
      _ => (cs.primaryContainer, cs.onPrimaryContainer),
    };
    final start = minuteOfDay(row.startTime);
    final end = minuteOfDay(row.endTime);

    final Widget dot = switch (state) {
      _ClassState.current => Container(
        width: 16,
        height: 16,
        decoration: BoxDecoration(
          color: cs.primary,
          shape: BoxShape.circle,
          border: Border.all(color: cs.primaryContainer, width: 3),
        ),
      ),
      _ClassState.finished => Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: scheme.outlineVariant, shape: BoxShape.circle),
      ),
      _ => Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: scheme.surface,
          shape: BoxShape.circle,
          border: Border.all(color: cs.primary, width: 2),
        ),
      ),
    };

    Widget? badge;
    if (state == _ClassState.current) {
      badge = HomePill(
        key: const ValueKey('home-today-current'),
        text: l10n.homeInProgress,
        background: cs.onPrimary,
        foreground: cs.primary,
      );
    } else if (state == _ClassState.next) {
      badge = HomePill(key: const ValueKey('home-today-next'), text: l10n.homeNext, background: cs.primary, foreground: cs.onPrimary);
    } else if (finished) {
      badge = Icon(Icons.check_rounded, size: 18, color: fg, semanticLabel: l10n.homeClassFinished);
    }

    final location = row.location;
    final card = Material(
      color: bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(homeRadius)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.go(Routes.course(row.courseId)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      row.courseTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(color: fg, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (badge != null) ...[const SizedBox(width: 8), badge],
                ],
              ),
              if (location != null && location.isNotEmpty) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    Icon(Icons.place_outlined, size: 14, color: fg.withValues(alpha: 0.8)),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        location,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: fg.withValues(alpha: 0.9)),
                      ),
                    ),
                  ],
                ),
              ],
              if (state == _ClassState.current && end > start) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(
                  key: const ValueKey('home-today-progress'),
                  value: ((now - start) / (end - start)).clamp(0.0, 1.0),
                  minHeight: 4,
                  borderRadius: BorderRadius.circular(2),
                  color: cs.onPrimary,
                  backgroundColor: cs.onPrimary.withValues(alpha: 0.24),
                ),
                const SizedBox(height: 6),
                Text(l10n.homeClassEndsIn(end - now), style: theme.textTheme.labelMedium?.copyWith(color: fg)),
              ],
              if (state == _ClassState.next && start - now <= HomeTodaySection.soonMinutes) ...[
                const SizedBox(height: 6),
                Row(
                  key: const ValueKey('home-today-starts-in'),
                  children: [
                    Icon(Icons.schedule, size: 14, color: cs.primary),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        l10n.homeClassStartsIn(start - now),
                        style: theme.textTheme.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 60,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    period,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.labelMedium?.copyWith(color: railText, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(row.startTime, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                  Text(row.endTime, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 28,
            child: Column(
              children: [
                Container(width: 2, height: 16, color: first ? null : line),
                SizedBox(height: 16, child: Center(child: dot)),
                Expanded(child: Container(width: 2, color: last ? null : line)),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: last ? 0 : 12),
              child: card,
            ),
          ),
        ],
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
        HomeSectionHeader(icon: Icons.checklist_outlined, title: l10n.homeTodoTitle, count: summary.todo.length),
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
    final scheme = theme.colorScheme;
    final cs = courseScheme(context, todo.courseId);
    final t = todo;
    final when = t.dueAt == null ? l10n.homeNoDue : relativeDue(l10n, t.dueAt!, now);
    final (Color chipBg, Color chipFg) = switch (dueUrgency(t.dueAt, now)) {
      DueUrgency.urgent => (scheme.errorContainer, scheme.onErrorContainer),
      DueUrgency.soon => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
      DueUrgency.later => (scheme.surfaceContainerHighest, scheme.onSurfaceVariant),
    };
    final chip = Semantics(
      label: t.dueAt == null ? when : l10n.homeDue(when),
      excludeSemantics: true,
      child: Container(
        key: ValueKey('home-todo-due-${t.assignmentId}'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: chipBg, borderRadius: BorderRadius.circular(8)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(t.dueAt == null ? Icons.all_inclusive : Icons.schedule, size: 14, color: chipFg),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                when,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(color: chipFg, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
    final roster = t.rosterCount;
    return InkWell(
      key: ValueKey('home-todo-${t.assignmentId}'),
      onTap: () => context.go('${Routes.courseTab(t.courseId, 'assignments')}/${t.assignmentId}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 4,
                decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      t.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${t.courseTitle} · ${t.isReview ? l10n.homeToReview : l10n.homeToSubmit}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    // Under the course line, so the due text never gets cut off and the title keeps the width.
                    const SizedBox(height: 8),
                    Align(alignment: AlignmentDirectional.centerStart, child: chip),
                    if (t.isReview) ...[
                      const SizedBox(height: 8),
                      Row(
                        key: ValueKey('home-todo-progress-${t.assignmentId}'),
                        children: [
                          Expanded(
                            child: LinearProgressIndicator(
                              value: roster > 0 ? (t.submittedCount / roster).clamp(0.0, 1.0) : 0,
                              minHeight: 4,
                              borderRadius: BorderRadius.circular(2),
                              color: cs.primary,
                              backgroundColor: scheme.surfaceContainerHighest,
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Wraps rather than overflowing on narrow rows with large text.
                          Flexible(
                            child: Text(
                              l10n.homeSubmittedOf(t.submittedCount, roster),
                              style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final summary = widget.summary;
    final now = DateTime.fromMillisecondsSinceEpoch(ref.watch(clockProvider)().millisecondsSinceEpoch + summary.offsetMs);
    final anyUnread = summary.announcements.any((a) => !a.isRead);
    return Column(
      key: const ValueKey('home-announcements'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionHeader(
          icon: Icons.campaign_outlined,
          title: l10n.homeAnnTitle,
          trailing: [
            if (summary.unreadCount > 0)
              HomePill(
                key: const ValueKey('home-unread-count'),
                text: l10n.homeUnreadCount(summary.unreadCount),
                background: scheme.primary,
                foreground: scheme.onPrimary,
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
    final scheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final a = announcement;
    final cs = courseScheme(context, a.courseId);
    final initial = a.courseTitle.isEmpty ? '?' : String.fromCharCode(a.courseTitle.runes.first);
    return InkWell(
      key: ValueKey('home-ann-${a.id}'),
      onTap: () => context.go('${Routes.courseTab(a.courseId, 'announcements')}/${a.id}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            ExcludeSemantics(
              child: CircleAvatar(
                radius: 20,
                backgroundColor: cs.primaryContainer,
                foregroundColor: cs.onPrimaryContainer,
                child: Text(
                  initial,
                  style: theme.textTheme.titleSmall?.copyWith(color: cs.onPrimaryContainer, fontWeight: FontWeight.w600),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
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
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            if (!a.isRead) ...[
              const SizedBox(width: 12),
              Container(
                key: ValueKey('home-ann-unread-${a.id}'),
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
