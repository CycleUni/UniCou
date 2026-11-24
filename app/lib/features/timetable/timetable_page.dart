import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/typography.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../attendance/attendance_labels.dart' show weekdayLabel, weekdayOrder;
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import '../courses/meetings_editor.dart' show meetingLabel, meetingPeriods;
import '../periods/period_models.dart';
import 'course_colors.dart';

/// One meeting of one course.
class TimetableEntry {
  const TimetableEntry(this.course, this.meeting);
  final CourseSummary course;
  final CourseMeeting meeting;

  String get key => '${course.id}-${meeting.id.isEmpty ? '${meeting.weekday}-${meeting.periodFrom}' : meeting.id}';
}

/// Every meeting of [courses], sorted by (weekday, first period, title).
List<TimetableEntry> timetableEntries(List<CourseSummary> courses) =>
    [
      for (final c in courses)
        for (final m in c.meetings) TimetableEntry(c, m),
    ]..sort((a, b) {
      final d = a.meeting.weekday.compareTo(b.meeting.weekday);
      if (d != 0) return d;
      final s = a.meeting.periodFrom.compareTo(b.meeting.periodFrom);
      return s != 0 ? s : a.course.title.compareTo(b.course.title);
    });

/// Columns of the week grid: Monday–Friday, plus the weekend when anything meets then.
List<int> timetableDays(List<TimetableEntry> entries) {
  final weekend = entries.any((e) => e.meeting.weekday == 6 || e.meeting.weekday == 0);
  return weekend ? weekdayOrder : weekdayOrder.take(5).toList();
}

/// `/timetable` (SDD §22.10): the week built from GET /courses meetings (no endpoint of its own). Rows are the
/// viewer's class periods (their effective table); a meeting spans its periods by index, also when its course
/// uses another table (its own times are shown on the block). Every size opens on the whole week (days as
/// columns, the current period highlighted today); compact can switch to a day list.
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
    // Moves the current-period / today's highlight.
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
    final periods = me is SignedIn ? me.periods : PeriodTable.builtin;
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
            if (!compact || !_dayView) return _WeekGrid(entries: entries, periods: periods, now: now, compact: compact);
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

/// Rows that exist: the viewer's periods, plus numbered rows when a course's meeting reaches further.
int timetableRowCount(PeriodTable periods, List<TimetableEntry> entries) =>
    entries.fold(periods.length, (n, e) => math.max(n, e.meeting.periodTo + 1));

/// Fewest rows the week shows (periods 1–8).
const timetableMinRows = 8;

/// Rows the week shows, `[first, end)`: from the first period to one past the last meeting's last period
/// (one spare row below), never fewer than [timetableMinRows], never beyond [timetableRowCount]. The minimum
/// starts at period 1, so nothing above the first meeting is ever trimmed.
({int first, int end}) timetableRowRange(PeriodTable periods, List<TimetableEntry> entries) {
  final total = timetableRowCount(periods, entries);
  final lastTo = entries.fold(-1, (n, e) => math.max(n, e.meeting.periodTo));
  return (first: 0, end: math.min(total, math.max(timetableMinRows, lastTo + 2)));
}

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
                  // Tint ground, 4px course-colour spine on the left; the class in progress gets a brick frame.
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(_blockRadius),
                    side: current ? BorderSide(color: context.appColors.brick, width: 1.5) : BorderSide.none,
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(color: colors.accent, width: _spineWidth),
                      ),
                    ),
                    child: ListTile(
                      textColor: colors.foreground,
                      iconColor: colors.foreground,
                      leading: Text(meetingPeriods(l10n, e.meeting), style: theme.textTheme.titleSmall?.copyWith(color: colors.foreground)),
                      title: Text(e.course.title, style: theme.textTheme.titleMedium?.copyWith(color: colors.foreground)),
                      subtitle: Text([_range(e.meeting), if (location != null && location.isNotEmpty) location].join(' · ')),
                      trailing: current ? Text(AppLocalizations.of(context).homeInProgress) : const Icon(Icons.chevron_right),
                      onTap: () => context.go(Routes.course(e.course.id)),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// Corner radius and spine width of timetable blocks (tint ground, 3px course-colour line on the left).
const _blockRadius = 3.0;
const _spineWidth = 3.0;

/// The week as a sheet of ruled paper: days as columns, the viewer's periods as equal-height rows, a merged
/// cell per meeting over its periods. Today's column head is underlined; the period in progress carries a
/// small brick square beside its number.
class _WeekGrid extends StatefulWidget {
  const _WeekGrid({required this.entries, required this.periods, required this.now, this.compact = false});
  final List<TimetableEntry> entries;
  final PeriodTable periods;
  final DateTime now;

  /// Phone width: narrow columns, short day names, blocks show the title and open a details sheet.
  final bool compact;

  @override
  State<_WeekGrid> createState() => _WeekGridState();
}

class _WeekGridState extends State<_WeekGrid> {
  late final ScrollController _scroll;

  double get _rowHeight => widget.compact ? 60.0 : 64.0;

  @override
  void initState() {
    super.initState();
    // Opens near the period in progress (today), else near the first meeting.
    final range = timetableRowRange(widget.periods, widget.entries);
    final current = widget.periods.indexAt(minuteOfDayOf(widget.now));
    final today = backendWeekday(widget.now);
    final firstFrom = widget.entries.fold<int?>(null, (n, e) => n == null ? e.meeting.periodFrom : math.min(n, e.meeting.periodFrom));
    final anchor = (current >= 0 && widget.entries.any((e) => e.meeting.weekday == today)) ? current : (firstFrom ?? 0);
    _scroll = ScrollController(initialScrollOffset: math.max(0, (anchor - range.first - 1) * _rowHeight));
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final compact = widget.compact;
    final entries = widget.entries;
    final periods = widget.periods;
    final gutter = compact ? 40.0 : 88.0;
    final side = compact ? 8.0 : 16.0;
    final days = timetableDays(entries);
    final range = timetableRowRange(periods, entries);
    final rows = range.end - range.first;
    final today = backendWeekday(widget.now);
    final current = periods.indexAt(minuteOfDayOf(widget.now));
    final muted = Theme.of(context).textTheme.labelSmall?.copyWith(color: c.muted);
    return Column(
      key: const ValueKey('timetable-week'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 0),
          child: Row(
            children: [
              SizedBox(width: gutter),
              for (final d in days)
                Expanded(
                  child: Container(
                    key: ValueKey('timetable-head-$d'),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.only(top: 4, bottom: 6),
                    // Today: accent underline and accent text; the column itself stays plain paper.
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: d == today ? c.accent : Colors.transparent, width: 2)),
                    ),
                    child: Text(
                      compact ? weekdayLabel(l10n, d) : l10n.weekdayFull(weekdayLabel(l10n, d)),
                      style: AppTypography.serifStyle(compact ? 15 : 16, d == today ? c.accent : c.ink),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, viewport) {
              // Few periods leave the page half empty: stretch the rows to fill the height (capped), else scroll.
              final rowHeight = math.min(math.max(_rowHeight, (viewport.maxHeight - 24) / rows), _rowHeight * 1.5);
              return SingleChildScrollView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(side, 0, side, 24),
                child: SizedBox(
                  height: rows * rowHeight,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final colWidth = (box.maxWidth - gutter) / days.length;
                      final todayIndex = days.indexOf(today);
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // No grid lines. Today's column gets a faint wash; the empty cells carry one dot each
                          // (dot-grid paper); the period numbers on the left and the cells give the structure.
                          if (todayIndex >= 0)
                            Positioned(
                              key: const ValueKey('timetable-today-wash'),
                              left: gutter + todayIndex * colWidth,
                              width: colWidth,
                              top: 0,
                              bottom: 0,
                              child: ColoredBox(color: c.accentSoft.withValues(alpha: 0.55)),
                            ),
                          Positioned(
                            left: gutter,
                            right: 0,
                            top: 0,
                            bottom: 0,
                            child: CustomPaint(
                              painter: _DotGridPainter(rows: rows, cols: days.length, color: c.line),
                            ),
                          ),
                          for (var i = range.first; i < range.end; i++)
                            Positioned(
                              top: (i - range.first) * rowHeight,
                              left: 0,
                              width: gutter,
                              height: rowHeight,
                              child: _PeriodHead(
                                key: ValueKey('timetable-period-$i'),
                                period: i < periods.length ? periods.periods[i] : null,
                                number: i + 1,
                                current: i == current,
                                compact: compact,
                                muted: muted,
                              ),
                            ),
                          for (var di = 0; di < days.length; di++)
                            ..._dayBlocks(days[di], di, colWidth, gutter, rowHeight, range.first, current, today),
                        ],
                      );
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  List<Widget> _dayBlocks(int day, int dayIndex, double colWidth, double gutter, double rowHeight, int first, int current, int today) {
    final dayEntries = widget.entries.where((e) => e.meeting.weekday == day).toList();
    final lanes = _lanes(dayEntries);
    return [
      for (var i = 0; i < dayEntries.length; i++)
        Positioned(
          // 1px of paper between neighbouring cells.
          top: (dayEntries[i].meeting.periodFrom - first) * rowHeight + 0.5,
          height: (dayEntries[i].meeting.periodTo - dayEntries[i].meeting.periodFrom + 1) * rowHeight - 1,
          left: gutter + dayIndex * colWidth + colWidth * lanes[i].lane / lanes[i].of + 0.5,
          width: colWidth / lanes[i].of - 1,
          child: _Block(
            entry: dayEntries[i],
            viewer: widget.periods,
            compact: widget.compact,
            current: day == today && current >= dayEntries[i].meeting.periodFrom && current <= dayEntries[i].meeting.periodTo,
          ),
        ),
    ];
  }

  /// Side-by-side lanes for meetings of different courses sharing a period on one day.
  static List<({int lane, int of})> _lanes(List<TimetableEntry> day) {
    final lane = List.filled(day.length, 0);
    final of = List.filled(day.length, 1);
    int start(int k) => day[k].meeting.periodFrom;
    int end(int k) => day[k].meeting.periodTo + 1;
    var i = 0;
    while (i < day.length) {
      // A cluster: meetings chained by shared periods.
      var clusterEnd = end(i);
      var j = i + 1;
      while (j < day.length && start(j) < clusterEnd) {
        clusterEnd = math.max(clusterEnd, end(j));
        j++;
      }
      final laneEnds = <int>[];
      for (var k = i; k < j; k++) {
        final free = laneEnds.indexWhere((e) => e <= start(k));
        if (free < 0) {
          lane[k] = laneEnds.length;
          laneEnds.add(end(k));
        } else {
          lane[k] = free;
          laneEnds[free] = end(k);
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

/// A row head: the period number in serif with its start time below (wide: the full time range). The period
/// in progress carries a small brick square.
class _PeriodHead extends StatelessWidget {
  const _PeriodHead({
    super.key,
    required this.period,
    required this.number,
    required this.current,
    required this.compact,
    required this.muted,
  });

  /// Null for a row beyond the viewer's table (a course's meeting reaches further).
  final ClassPeriod? period;
  final int number;
  final bool current;
  final bool compact;
  final TextStyle? muted;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final p = period;
    final label = p?.label ?? '$number';
    final name = periodName(l10n, label);
    final semantics = [if (current) l10n.timetableNow, if (p == null) name else '$name ${p.startTime}–${p.endTime}'].join(' ');
    return Semantics(
      label: semantics,
      excludeSemantics: true,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        // Large text scales shrink to fit instead of overflowing the fixed row height.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (current) ...[
                    Container(key: const ValueKey('timetable-now'), width: 6, height: 6, color: c.brick),
                    const SizedBox(width: 3),
                  ],
                  Text(
                    compact ? label : name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTypography.serifStyle(compact ? 17 : 15, c.ink),
                  ),
                ],
              ),
              if (p != null && compact) Text(p.startTime, style: muted?.copyWith(fontSize: 10)),
              if (p != null && !compact) Text('${p.startTime}–${p.endTime}', style: muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// A filled-in cell: tint ground, 3px spine, the course title on top and the room as a small square tag at the
/// bottom left. The class in progress gets a 1.5px brick frame.
class _Block extends StatelessWidget {
  const _Block({required this.entry, required this.viewer, this.compact = false, this.current = false});
  final TimetableEntry entry;

  /// The viewer's table: when the course's times differ, the details say the times are the course's own.
  final PeriodTable viewer;
  final bool compact;
  final bool current;

  /// Instructor display name, null when the server sent none or it is blank.
  String? get _ownerName {
    final n = entry.course.ownerName?.trim();
    return (n == null || n.isEmpty) ? null : n;
  }

  bool get _ownTimes {
    final m = entry.meeting;
    if (m.periodTo >= viewer.length) return true;
    return viewer.periods[m.periodFrom].startTime != m.startTime || viewer.periods[m.periodTo].endTime != m.endTime;
  }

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
      final owner = _ownerName;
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
              Text(meetingLabel(l10n, m)),
              if (location != null && location.isNotEmpty) Text(location),
              if (owner != null) Text('${l10n.timetableInstructor} $owner', key: const ValueKey('timetable-details-instructor')),
              if (_ownTimes)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    l10n.timetableCourseOwnTimes,
                    key: const ValueKey('timetable-own-times'),
                    style: Theme.of(sheet).textTheme.bodySmall,
                  ),
                ),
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
    final c = context.appColors;
    final hue = courseHue(entry.course.id);
    final brightness = theme.brightness;
    final location = entry.meeting.location;
    final hasRoom = location != null && location.isNotEmpty;
    final owner = _ownerName;
    final titleStyle = theme.textTheme.labelMedium?.copyWith(color: c.ink, fontWeight: FontWeight.w700, height: 1.3);
    return Material(
      key: ValueKey('timetable-block-${entry.key}'),
      color: hue.tintOf(brightness),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_blockRadius),
        side: current ? BorderSide(color: c.brick, width: 1.5) : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: compact ? () => _details(context) : () => context.go(Routes.course(entry.course.id)),
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: hue.spineOf(brightness), width: _spineWidth),
            ),
          ),
          padding: EdgeInsets.fromLTRB(compact ? 3 : 6, 3, 2, 3),
          child: LayoutBuilder(
            builder: (context, box) {
              // Lines of title that fit above the room tag; short cells keep at least one.
              final avail = box.maxHeight - (hasRoom ? 21 : 0);
              // The instructor line (11px) is dropped when the cell is too short to keep a title line above it.
              final showOwner = owner != null && avail >= 16 + 14;
              final lines = math.max(1, ((avail - (showOwner ? 14 : 0)) / 16).floor());
              return Stack(
                children: [
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(entry.course.title, maxLines: lines, overflow: TextOverflow.ellipsis, style: titleStyle),
                        if (showOwner)
                          Text(
                            owner,
                            key: ValueKey('timetable-owner-${entry.key}'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(color: c.muted, fontSize: 11, height: 1.2),
                          ),
                      ],
                    ),
                  ),
                  if (hasRoom)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Row(
                        children: [
                          Flexible(
                            child: DecoratedBox(
                              key: ValueKey('timetable-room-${entry.key}'),
                              decoration: BoxDecoration(
                                color: c.paper,
                                border: Border.all(color: c.ink, width: context.ruleWidth),
                                borderRadius: BorderRadius.circular(2),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
                                child: Text(
                                  location,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(color: c.ink, fontSize: 11, height: 1.2),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// One small dot at the centre of every period × day cell: the paper's texture instead of grid lines.
class _DotGridPainter extends CustomPainter {
  const _DotGridPainter({required this.rows, required this.cols, required this.color});
  final int rows;
  final int cols;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (rows == 0 || cols == 0) return;
    final cw = size.width / cols;
    final rh = size.height / rows;
    final paint = Paint()..color = color;
    for (var r = 0; r < rows; r++) {
      for (var k = 0; k < cols; k++) {
        canvas.drawCircle(Offset((k + 0.5) * cw, (r + 0.5) * rh), 1.4, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DotGridPainter old) => old.rows != rows || old.cols != cols || old.color != color;
}
