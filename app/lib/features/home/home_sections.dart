import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/clock.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/countdown.dart';
import '../announcements/announcements_repository.dart';
import '../courses/course_badges.dart';
import '../courses/course_models.dart';
import '../courses/shown_courses.dart' show shownKnownCoursesProvider;
import '../periods/period_models.dart' show minuteOfDay, periodRangeName;
import '../timetable/course_colors.dart';
import '../timetable/personal_timetable.dart' show OwnTimetable, personalTimetableProvider;
import '../timetable/shown_timetable.dart';
import '../timetable/timetable_page.dart' show TimetableEntry, showTimetableEntryDetails;
import 'home_labels.dart';
import 'home_models.dart';
import 'home_repository.dart';
import 'home_widgets.dart';

/// Route a live row opens: attendance → the console (staff) or straight to the check-in for that sheet
/// (students); activity → the live tab (staff: that activity in the console; students: the answering page),
/// except a student's exam, which opens its own page.
String homeLiveRoute(HomeLive item) {
  if (item.isAttendance) {
    return item.role.isStaff ? Routes.courseTab(item.courseId, 'attendance') : Routes.checkIn(item.courseId, sheet: item.id);
  }
  if (item.role.isStaff) return '${Routes.courseTab(item.courseId, 'live')}/${item.id}';
  // An exam has its own page; anything else is answered on the live tab.
  return item.activityKind == 'exam' ? Routes.exam(item.courseId, item.id) : Routes.courseTab(item.courseId, 'live');
}

// ─── Happening now ────────────────────────────────────────────────────────────────────────────────

/// Open attendance sheets and activities as rounded object cards with an inset course-colour spine.
/// Callers leave it out when empty.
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
    // The student check-in screen sits above Home, so back returns here.
    void open() => !item.role.isStaff && item.isAttendance ? context.push(homeLiveRoute(item)) : context.go(homeLiveRoute(item));
    final Widget action;
    if (done) {
      action = Row(
        key: ValueKey('home-live-done-${item.id}'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.circleCheck, size: 20, color: c.success),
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
          ? UButton(key: ValueKey('home-live-action-${item.id}'), onPressed: open, icon: AppIcons.layoutDashboard, label: label)
          : UButton(key: ValueKey('home-live-action-${item.id}'), onPressed: open, label: label);
    }
    return HomeCoverCard(
      key: ValueKey('home-live-${item.id}'),
      onTap: open,
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: CourseSpine(color: _spineOf(context, item.courseId), width: 6, rounded: true),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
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
          ],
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
            Icon(AppIcons.timer, size: 22, color: c.brick),
            const SizedBox(width: 6),
            Text(
              text,
              key: const ValueKey('countdown'),
              style: theme.textTheme.headlineSmall?.numerals.copyWith(color: c.brick),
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
          UProgressBar(key: ValueKey('home-live-progress-${widget.item.id}'), value: progress, height: 2, color: c.ink),
        ],
      ],
    );
  }
}

// ─── Today's classes ──────────────────────────────────────────────────────────────────────────────

enum _ClassState { finished, current, next, later }

/// Today's meetings as rounded object cards: the class in progress (or, failing that, the next) larger,
/// the others compact; finished ones greyed. With no classes: one card and a link to the timetable.
class HomeTodaySection extends ConsumerWidget {
  const HomeTodaySection({super.key, required this.summary});
  final HomeSummary summary;

  /// "in N minutes" shows when the next class starts within this many minutes.
  static const soonMinutes = 120;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final rows = summary.today;
    if (rows.isEmpty) {
      return UObjectCard(
        key: const ValueKey('home-today-empty'),
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
        child: Row(
          children: [
            Icon(AppIcons.calendarCheck, color: c.muted),
            const SizedBox(width: 12),
            Expanded(child: Text(l10n.homeTodayEmpty, style: theme.textTheme.bodyLarge)),
            UButton.quiet(onPressed: () => context.go(Routes.timetable), label: Text(l10n.homeOpenTimetable)),
          ],
        ),
      );
    }
    final now = minuteOfDayOf(deviceTime(ref.watch(clockProvider)().millisecondsSinceEpoch + summary.offsetMs));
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
      if (i > 0) children.add(const SizedBox(height: AppSpacing.md));
      children.add(
        _TimelineRow(
          key: ValueKey('home-today-${rows[i].meetingId.isEmpty ? i : rows[i].meetingId}'),
          row: rows[i],
          state: state(i),
          now: now,
          hero: hero(i),
        ),
      );
    }
    return Column(
      key: const ValueKey('home-today'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Without the whole timetable there may be more than these: no count.
        HomeSectionHeader(title: l10n.homeTodayTitle, count: summary.todayKnown ? rows.length : null),
        ...children,
      ],
    );
  }
}

/// One class of today as a rounded object card. The one in progress (or, failing that, the next) is
/// larger; the others are compact: inset course-colour spine, name / room, time in a [PaperTag].
class _TimelineRow extends StatelessWidget {
  const _TimelineRow({super.key, required this.row, required this.state, required this.now, required this.hero});
  final HomeToday row;
  final _ClassState state;
  final int now;
  final bool hero;

  /// The hand-added class's details sheet; the timetable if it is gone (deleted since the home loaded). Without a connection the
  /// details are those of the copy, which cannot be edited.
  Future<void> _openPersonal(BuildContext context) async {
    final container = ProviderScope.containerOf(context, listen: false);
    OwnTimetable? own;
    var saved = false;
    try {
      own = await container.read(personalTimetableProvider.future);
    } on Object {
      own = container.read(shownTimetableProvider).value.value;
      saved = true;
    }
    final entry = own?.entries.where((e) => e.id == row.meetingId).firstOrNull;
    if (!context.mounted) return;
    if (entry == null) {
      context.go(Routes.timetable);
    } else {
      await showTimetableEntryDetails(context, TimetableEntry.personal(entry, readOnly: saved));
    }
  }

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
    final detail = [if (!row.moved) period, if (hasLocation) location].join(' · ');
    final range = '${row.startTime}–${row.endTime}';
    // A hand-added class has no course: it shows its details (with edit), the same sheet the timetable shows.
    void open() => row.personal ? unawaited(_openPersonal(context)) : context.go(Routes.course(row.courseId));

    if (hero) {
      final current = state == _ClassState.current;
      final soon = !current && start - now <= HomeTodaySection.soonMinutes;
      final remaining = TextStyle(color: c.brick, fontWeight: FontWeight.w700);
      final Widget? tail = current
          ? Text(l10n.homeClassEndsIn(end - now), style: theme.textTheme.labelLarge?.merge(remaining))
          : soon
          ? Text(
              l10n.homeClassStartsInBig(start - now),
              key: const ValueKey('home-today-starts-in'),
              style: theme.textTheme.labelLarge?.merge(remaining),
            )
          : null;
      final tag = PaperTag(
        current ? l10n.homeInProgress : l10n.homeNext,
        key: ValueKey(current ? 'home-today-current' : 'home-today-next'),
        variant: current ? PaperTagVariant.brick : PaperTagVariant.normal,
      );
      // Same object card as the course list: inset rounded spine, everything left-aligned.
      return HomeCoverCard(
        onTap: open,
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: CourseSpine(color: spine, width: 6, rounded: true),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Alone, the tag ends the last line instead: a line of its own would be empty but for it.
                    if (tail != null) ...[
                      // Side by side, or under each other where a phone with large text has no room for both.
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 4,
                        children: [tag, tail],
                      ),
                      const SizedBox(height: 8),
                    ],
                    Text(
                      row.courseTitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(fontSize: 20, height: 1.3, color: c.ink),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: c.inkSoft),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(AppIcons.clock, size: 15, color: c.muted),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(range, style: theme.textTheme.bodyMedium?.copyWith(color: c.inkSoft)),
                            ),
                          ],
                        ),
                        if (tail == null) tag,
                      ],
                    ),
                    if (current && end > start) ...[
                      const SizedBox(height: 8),
                      UProgressBar(
                        key: const ValueKey('home-today-progress'),
                        value: ((now - start) / (end - start)).clamp(0.0, 1.0),
                        height: 3,
                        color: c.brick,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    final muted = c.muted;
    return UObjectCard(
      onTap: open,
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.md, AppSpacing.md),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: CourseSpine(color: finished ? c.lineStrong : spine, width: 6, rounded: true),
            ),
            const SizedBox(width: AppSpacing.md),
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
                    // Two columns on a small window: the room goes on to a second line.
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(color: muted),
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
                      Icon(AppIcons.check, size: 16, color: muted, semanticLabel: l10n.homeClassFinished),
                      const SizedBox(width: 4),
                    ],
                    _fitted(context, PaperTag(range, variant: finished ? PaperTagVariant.muted : PaperTagVariant.normal)),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─── To-do ────────────────────────────────────────────────────────────────────────────────────────

/// Large text on a small phone: the time shrinks instead of pushing the title off the card.
Widget _fitted(BuildContext context, Widget tag) => ConstrainedBox(
  constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.4),
  child: FittedBox(fit: BoxFit.scaleDown, child: tag),
);

/// Assignments to hand in (students) or to review (staff). Callers leave it out when empty.
class HomeTodoSection extends ConsumerWidget {
  const HomeTodoSection({super.key, required this.summary});
  final HomeSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final now = ref.watch(clockProvider)();
    final courses = ref.watch(shownKnownCoursesProvider)?.courses;
    CourseZone zoneOf(String cid) => CourseZone.of(courses?.where((c) => c.id == cid).firstOrNull?.region);
    return Column(
      key: const ValueKey('home-todo'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HomeSectionHeader(title: l10n.homeTodoTitle, count: summary.todo.length),
        HomeListCard(
          children: [for (final t in summary.todo) _TodoRow(todo: t, now: now, zone: zoneOf(t.courseId))],
        ),
      ],
    );
  }
}

class _TodoRow extends StatelessWidget {
  const _TodoRow({required this.todo, required this.now, required this.zone});
  final HomeTodo todo;
  final DateTime now;
  final CourseZone zone;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final t = todo;
    final when = t.dueAt == null ? l10n.homeNoDue : relativeDue(l10n, t.dueAt!, now, zone);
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
        icon: t.dueAt == null ? AppIcons.infinity : AppIcons.clock,
      ),
    );
    final roster = t.rosterCount;
    final where = Text(
      '${t.courseTitle} · ${t.isReview ? l10n.homeToReview : l10n.homeToSubmit}',
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyMedium,
    );
    return UObjectCard(
      key: ValueKey('home-todo-${t.assignmentId}'),
      onTap: () => context.go('${Routes.courseTab(t.courseId, 'assignments')}/${t.assignmentId}'),
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.md, AppSpacing.md),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: CourseSpine(color: _spineOf(context, t.courseId), width: 6, rounded: true),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  if (t.isReview) ...[
                    where,
                    const SizedBox(height: 8),
                    UProgressBar(
                      key: ValueKey('home-todo-progress-${t.assignmentId}'),
                      value: roster > 0 ? (t.submittedCount / roster).clamp(0.0, 1.0) : 0,
                      color: c.ink,
                    ),
                    const SizedBox(height: 8),
                  ],
                  // The due time ends the last line, so that the title has the whole width.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: t.isReview ? Text(l10n.homeSubmittedOf(t.submittedCount, roster), style: theme.textTheme.labelSmall) : where,
                      ),
                      const SizedBox(width: 8),
                      _fitted(context, chip),
                    ],
                  ),
                  // Under the due time, not in the tag, which would shrink until nobody could read it.
                  if (t.dueAt case final due? when due > now.millisecondsSinceEpoch)
                    if (zone.note(l10n, due) case final note?)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          note,
                          key: ValueKey('home-todo-course-time-${t.assignmentId}'),
                          textAlign: TextAlign.end,
                          style: theme.textTheme.bodySmall,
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

// ─── Announcements ────────────────────────────────────────────────────────────────────────────────

/// Latest announcements across courses; unread ones bold with a dot. Callers leave it out when empty.
class HomeAnnouncementsSection extends ConsumerStatefulWidget {
  const HomeAnnouncementsSection({super.key, required this.summary, this.saved = false});
  final HomeSummary summary;

  /// Out of the copy: "mark all read" waits for the answer, or it would also mark what came since and was never shown.
  final bool saved;

  @override
  ConsumerState<HomeAnnouncementsSection> createState() => _HomeAnnouncementsSectionState();
}

class _HomeAnnouncementsSectionState extends ConsumerState<HomeAnnouncementsSection> {
  bool _busy = false;

  /// Marks every course with an unread row here as read (one call per course), then reloads.
  Future<void> _markAllRead() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final courses = {
      for (final a in widget.summary.announcements)
        if (!a.isRead) a.courseId,
    };
    setState(() => _busy = true);
    final toast = UToaster.of(context);
    final describe = ErrorCodeMapper.describe;
    try {
      final repo = ref.read(announcementsRepositoryProvider);
      for (final cid in courses) {
        await repo.markAllRead(cid);
        container.invalidate(courseBadgesProvider(cid));
      }
    } on Object catch (e) {
      if (mounted) toast.show(describe(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
      container.invalidate(homeProvider);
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
              UIconButton(
                key: const ValueKey('home-mark-all-read'),
                tooltip: l10n.homeMarkAllRead,
                onPressed: _busy || widget.saved ? null : _markAllRead,
                icon: AppIcons.checkCheck,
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
    return UObjectCard(
      key: ValueKey('home-ann-${a.id}'),
      onTap: () => context.go('${Routes.courseTab(a.courseId, 'announcements')}/${a.id}'),
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.md, AppSpacing.md),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: CourseSpine(color: _spineOf(context, a.courseId), width: 6, rounded: true),
            ),
            const SizedBox(width: AppSpacing.md),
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
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
