import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/routing/routes.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../attendance/attendance_labels.dart' show weekdayLabel, weekdayOrder;
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import 'course_colors.dart';

/// One meeting of one course.
class TimetableEntry {
  const TimetableEntry(this.course, this.meeting);
  final CourseSummary course;
  final CourseMeeting meeting;

  String get key => '${course.id}-${meeting.id.isEmpty ? '${meeting.weekday}-${meeting.startTime}' : meeting.id}';
}

/// Every meeting of [courses], sorted by (weekday, start, title).
List<TimetableEntry> timetableEntries(List<CourseSummary> courses) =>
    [
      for (final c in courses)
        for (final m in c.meetings) TimetableEntry(c, m),
    ]..sort((a, b) {
      final d = a.meeting.weekday.compareTo(b.meeting.weekday);
      if (d != 0) return d;
      final s = a.meeting.startMinute.compareTo(b.meeting.startMinute);
      return s != 0 ? s : a.course.title.compareTo(b.course.title);
    });

/// Columns of the week grid: Monday–Friday, plus the weekend when anything meets then.
List<int> timetableDays(List<TimetableEntry> entries) {
  final weekend = entries.any((e) => e.meeting.weekday == 6 || e.meeting.weekday == 0);
  return weekend ? weekdayOrder : weekdayOrder.take(5).toList();
}

/// `/timetable` (SDD §22.10): the week built from GET /courses meetings (no endpoint of its own).
/// Every size opens on the whole week (days as columns, a "now" line); compact can switch to a day list.
class TimetablePage extends ConsumerStatefulWidget {
  const TimetablePage({super.key});

  @override
  ConsumerState<TimetablePage> createState() => _TimetablePageState();
}

class _TimetablePageState extends ConsumerState<TimetablePage> {
  /// Day picked on compact; null = today.
  int? _day;

  /// Compact only: the day list instead of the week (the week is the default everywhere).
  bool _dayView = false;
  Timer? _minute;

  @override
  void initState() {
    super.initState();
    // Moves the now line / today's highlight.
    _minute = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _minute?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final courses = ref.watch(coursesProvider);
    final now = taipeiTime(ref.watch(clockProvider)().millisecondsSinceEpoch);
    final me = ref.watch(authStateProvider);
    final staffish = (me is SignedIn && me.canCreateCourses) || (courses.value?.any((c) => c.role.isStaff) ?? false);
    final compact = !WindowSize.of(context).showsTwoPanes;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.timetableTitle),
        actions: [
          if (compact)
            IconButton(
              key: const ValueKey('timetable-toggle-view'),
              tooltip: _dayView ? l10n.timetableShowWeek : l10n.timetableShowDay,
              icon: Icon(_dayView ? Icons.calendar_view_week_outlined : Icons.view_agenda_outlined),
              onPressed: () => setState(() => _dayView = !_dayView),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          try {
            final done = ref.refresh(coursesProvider.future);
            await done;
          } on Object {
            // The error view shows it.
          }
        },
        child: AsyncView<List<CourseSummary>>(
          value: courses,
          loading: const SkeletonList(),
          onRetry: () => ref.invalidate(coursesProvider),
          describeError: ErrorCodeMapper.describe,
          isEmpty: (list) => list.every((c) => c.meetings.isEmpty),
          empty: _ScrollableEmpty(
            child: EmptyView(
              key: const ValueKey('timetable-empty'),
              icon: Icons.calendar_view_week_outlined,
              message: staffish ? l10n.timetableEmptyStaff : l10n.timetableEmptyStudent,
            ),
          ),
          data: (list) {
            final entries = timetableEntries(list);
            if (!compact || !_dayView) return _WeekGrid(entries: entries, now: now, compact: compact);
            final day = _day ?? backendWeekday(now);
            return _DayList(entries: entries, day: day, now: now, onDay: (d) => setState(() => _day = d));
          },
        ),
      ),
    );
  }
}

class _ScrollableEmpty extends StatelessWidget {
  const _ScrollableEmpty({required this.child});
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

String _range(CourseMeeting m) => '${m.startTime}–${m.endTime}';

/// Compact / medium: a chip per day (today preselected) and that day's meetings.
class _DayList extends StatelessWidget {
  const _DayList({required this.entries, required this.day, required this.now, required this.onDay});
  final List<TimetableEntry> entries;
  final int day;
  final DateTime now;
  final ValueChanged<int> onDay;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final today = backendWeekday(now);
    final nowMin = minuteOfDayOf(now);
    final rows = entries.where((e) => e.meeting.weekday == day).toList();
    return ListView(
      key: const ValueKey('timetable-day-list'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Row(
            children: [
              for (final d in weekdayOrder)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    key: ValueKey('timetable-day-$d'),
                    label: Text(weekdayLabel(l10n, d)),
                    selected: d == day,
                    avatar: d == today && d != day ? Icon(Icons.today, size: 16, color: theme.colorScheme.primary) : null,
                    onSelected: (_) => onDay(d),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(l10n.weekdayFull(weekdayLabel(l10n, day)), style: theme.textTheme.titleMedium),
        ),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Text(
                l10n.timetableDayEmpty,
                key: const ValueKey('timetable-day-empty'),
                style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        for (final e in rows)
          Builder(
            builder: (context) {
              final colors = courseColors(context, e.course.id);
              final current = day == today && e.meeting.startMinute <= nowMin && nowMin < e.meeting.endMinute;
              final location = e.meeting.location;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Card(
                  key: ValueKey('timetable-item-${e.key}'),
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  color: colors.background,
                  shape: current
                      ? RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: colors.accent, width: 2),
                        )
                      : null,
                  child: ListTile(
                    textColor: colors.foreground,
                    iconColor: colors.foreground,
                    leading: Text(e.meeting.startTime, style: theme.textTheme.titleMedium?.copyWith(color: colors.foreground)),
                    title: Text(e.course.title),
                    subtitle: Text([_range(e.meeting), if (location != null && location.isNotEmpty) location].join(' · ')),
                    trailing: current ? Text(AppLocalizations.of(context).homeInProgress) : const Icon(Icons.chevron_right),
                    onTap: () => context.go(Routes.course(e.course.id)),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// Expanded and up: days as columns, hours as rows, a block per meeting and a line at "now" today.
class _WeekGrid extends StatelessWidget {
  const _WeekGrid({required this.entries, required this.now, this.compact = false});
  final List<TimetableEntry> entries;
  final DateTime now;

  /// Phone width: narrow columns, short day names, blocks show the title and open a details sheet.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final hourHeight = compact ? 52.0 : 56.0;
    final gutter = compact ? 34.0 : 52.0;
    final side = compact ? 8.0 : 16.0;
    final days = timetableDays(entries);
    final first = entries.map((e) => e.meeting.startMinute).reduce((a, b) => a < b ? a : b);
    final last = entries.map((e) => e.meeting.endMinute).reduce((a, b) => a > b ? a : b);
    final startHour = (first ~/ 60).clamp(0, 8);
    final endHour = ((last + 59) ~/ 60).clamp(18, 24);
    final height = (endHour - startHour) * hourHeight;
    final today = backendWeekday(now);
    final nowMin = minuteOfDayOf(now);
    double y(int minute) => (minute - startHour * 60) / 60 * hourHeight;
    final line = theme.colorScheme.outlineVariant;
    return Column(
      key: const ValueKey('timetable-week'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 8),
          child: Row(
            children: [
              SizedBox(width: gutter),
              for (final d in days)
                Expanded(
                  child: Center(
                    child: Container(
                      key: ValueKey('timetable-head-$d'),
                      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12, vertical: 4),
                      decoration: d == today
                          ? BoxDecoration(color: theme.colorScheme.primary, borderRadius: BorderRadius.circular(16))
                          : null,
                      child: Text(
                        compact ? weekdayLabel(l10n, d) : l10n.weekdayFull(weekdayLabel(l10n, d)),
                        style: theme.textTheme.titleSmall?.copyWith(color: d == today ? theme.colorScheme.onPrimary : null),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(side, 12, side, 24),
            child: SizedBox(
              height: height,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: gutter,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (var h = startHour; h < endHour; h++)
                          Positioned(
                            top: (h - startHour) * hourHeight - 8,
                            left: 0,
                            child: Text(
                              compact ? h.toString().padLeft(2, '0') : '${h.toString().padLeft(2, '0')}:00',
                              style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                            ),
                          ),
                      ],
                    ),
                  ),
                  for (final d in days)
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: d == today ? theme.colorScheme.primary.withValues(alpha: 0.04) : null,
                          border: Border(left: BorderSide(color: line)),
                        ),
                        child: LayoutBuilder(
                          builder: (context, c) {
                            final dayEntries = entries.where((e) => e.meeting.weekday == d).toList();
                            final lanes = _lanes(dayEntries);
                            return Stack(
                              clipBehavior: Clip.none,
                              children: [
                                for (var h = startHour; h < endHour; h++)
                                  Positioned(
                                    top: (h - startHour) * hourHeight,
                                    left: 0,
                                    right: 0,
                                    child: Container(height: 1, color: line),
                                  ),
                                for (var i = 0; i < dayEntries.length; i++)
                                  Positioned(
                                    top: y(dayEntries[i].meeting.startMinute),
                                    height: (dayEntries[i].meeting.endMinute - dayEntries[i].meeting.startMinute) / 60 * hourHeight,
                                    left: c.maxWidth * lanes[i].lane / lanes[i].of + (compact ? 1 : 2),
                                    width: c.maxWidth / lanes[i].of - (compact ? 2 : 4),
                                    child: _Block(entry: dayEntries[i], compact: compact),
                                  ),
                                if (d == today && nowMin >= startHour * 60 && nowMin <= endHour * 60)
                                  Positioned(
                                    key: const ValueKey('timetable-now'),
                                    top: y(nowMin) - 1,
                                    left: 0,
                                    right: 0,
                                    child: Semantics(
                                      label: l10n.timetableNow,
                                      child: Container(height: 2, color: theme.colorScheme.error),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Side-by-side lanes for meetings of different courses at the same time on one day.
  static List<({int lane, int of})> _lanes(List<TimetableEntry> day) {
    final lane = List.filled(day.length, 0);
    final of = List.filled(day.length, 1);
    var i = 0;
    while (i < day.length) {
      // A cluster: meetings chained by overlap.
      var end = day[i].meeting.endMinute;
      var j = i + 1;
      while (j < day.length && day[j].meeting.startMinute < end) {
        if (day[j].meeting.endMinute > end) end = day[j].meeting.endMinute;
        j++;
      }
      final laneEnds = <int>[];
      for (var k = i; k < j; k++) {
        final free = laneEnds.indexWhere((e) => e <= day[k].meeting.startMinute);
        if (free < 0) {
          lane[k] = laneEnds.length;
          laneEnds.add(day[k].meeting.endMinute);
        } else {
          lane[k] = free;
          laneEnds[free] = day[k].meeting.endMinute;
        }
      }
      for (var k = i; k < j; k++) {
        of[k] = laneEnds.length;
      }
      i = j;
    }
    return [for (var k = 0; k < day.length; k++) (lane: lane[k], of: of[k])];
  }
}

class _Block extends StatelessWidget {
  const _Block({required this.entry, this.compact = false});
  final TimetableEntry entry;
  final bool compact;

  /// Phone: the block is too small for time and room, so a tap shows them before opening the course.
  Future<void> _details(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    // Above the bottom navigation, and as wide as the screen.
    useRootNavigator: true,
    builder: (sheet) {
      final l10n = AppLocalizations.of(sheet);
      final m = entry.meeting;
      final location = m.location;
      return SafeArea(
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Column(
            key: ValueKey('timetable-details-${entry.key}'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(entry.course.title, style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: 8),
              Text([l10n.weekdayFull(weekdayLabel(l10n, m.weekday)), _range(m)].join(' ')),
              if (location != null && location.isNotEmpty) Text(location),
              const SizedBox(height: 16),
              FilledButton(
                key: const ValueKey('timetable-open-course'),
                onPressed: () {
                  Navigator.of(sheet).pop();
                  context.go(Routes.course(entry.course.id));
                },
                child: Text(l10n.timetableOpenCourse),
              ),
            ],
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = courseColors(context, entry.course.id);
    final m = entry.meeting;
    final location = m.location;
    final style = theme.textTheme.labelSmall?.copyWith(color: colors.foreground);
    return Material(
      key: ValueKey('timetable-block-${entry.key}'),
      color: colors.background,
      borderRadius: BorderRadius.circular(6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: compact ? () => _details(context) : () => context.go(Routes.course(entry.course.id)),
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: colors.accent, width: compact ? 2 : 3),
            ),
          ),
          padding: compact ? const EdgeInsets.fromLTRB(3, 2, 2, 2) : const EdgeInsets.fromLTRB(6, 4, 4, 4),
          // Short meetings show what fits; the rest is clipped rather than overflowing.
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              maxHeight: double.infinity,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.course.title,
                    maxLines: compact ? 4 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: (compact ? theme.textTheme.labelSmall : theme.textTheme.labelMedium)?.copyWith(
                      color: colors.foreground,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (!compact) ...[
                    Text(_range(m), style: style),
                    if (location != null && location.isNotEmpty) Text(location, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
