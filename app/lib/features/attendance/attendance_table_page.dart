import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/network/api_client.dart';
import '../../core/realtime/away_from_list.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../ai_changes/ai_changes_repository.dart' show listenAiUndone;
import '../courses/courses_repository.dart' show courseZoneProvider;
import '../stats/stats_models.dart' show formatRate;
import 'attendance_csv.dart';
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';

final attendanceMatrixProvider = FutureProvider.autoDispose.family<AttendanceMatrix, String>(
  (ref, cid) => ref.watch(attendanceRepositoryProvider).matrix(cid),
  retry: noRetry,
);

/// The least time between two live re-reads of the table (POLICY, docs/02-SDD.md 9.4.6), as for the summary.
const attendanceTableMinInterval = Duration(seconds: 10);

/// T-ATT-06/07: every student's status in every closed sheet, the oldest first, with the totals at the end. The same rows, columns
/// and words as the exported file.
class AttendanceTablePage extends ConsumerStatefulWidget {
  const AttendanceTablePage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<AttendanceTablePage> createState() => _AttendanceTablePageState();
}

class _AttendanceTablePageState extends ConsumerState<AttendanceTablePage> {
  final _search = TextEditingController();
  bool _exporting = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reload() {
    if (mounted) ref.invalidate(attendanceMatrixProvider(widget.courseId));
  }

  Future<void> _export() async {
    setState(() => _exporting = true);
    await saveAttendanceCsv(context, ref, widget.courseId);
    if (mounted) setState(() => _exporting = false);
  }

  Future<void> _openSheet(MatrixSheet s) async {
    final away = AwayFromList(ref, widget.courseId);
    await context.push('/courses/${widget.courseId}/attendance/${s.id}${s.mode == 'gps' ? '?mode=gps' : ''}');
    // A correction made there shows here, also while the channel is away.
    if (mounted && away.mayHaveChanged) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cid = widget.courseId;
    const waiting = 'attendance-matrix';
    listenCourseChanged(ref, cid, 'attendance', _reload, active: () => mounted, minInterval: attendanceTableMinInterval, readKey: waiting);
    // Something opened or settled: it is in the table now, or the note about it goes. Shares the wait of a hint about the same.
    ref.listen(liveProvider(cid).select((s) => s.settledRevision), (_, _) => spreadChanged(courseReadKey(cid, waiting, ref), _reload));
    listenAiUndone(ref, cid, const {'attendance'}, _reload);
    final read = ref.watch(attendanceMatrixProvider(cid));
    return UPage(
      title: Text(l10n.attTable),
      actions: [
        UMenuButton<VoidCallback>(
          key: const ValueKey('attendance-table-export'),
          icon: AppIcons.download,
          tooltip: l10n.exportMenu,
          onSelected: (run) => run(),
          items: [
            UMenuItem(
              key: const ValueKey('export-csv'),
              value: () {
                if (!_exporting) _export();
              },
              icon: AppIcons.fileText,
              label: l10n.exportCsv,
            ),
            UMenuItem(
              key: const ValueKey('export-excel'),
              value: () => context.push('/courses/$cid/stats/exports?kind=attendance&format=xlsx'),
              icon: AppIcons.grid3x3,
              label: l10n.attTableExcel,
            ),
          ],
        ),
      ],
      body: URefresh(
        onRefresh: () => ref.refresh(attendanceMatrixProvider(cid).future),
        child: AsyncView(
          // A later read that failed leaves the table, and the place in it, as they are; [_notice] says so.
          value: read.hasError && read.hasValue ? AsyncData(read.requireValue) : read,
          loading: const SkeletonList(count: 8, itemHeight: 48),
          onRetry: _reload,
          describeError: ErrorCodeMapper.describe,
          data: (m) => m.sheets.isEmpty || m.students.isEmpty ? _nothing(l10n, m) : _table(m),
        ),
      ),
    );
  }

  Widget? _notice(AppLocalizations l10n, AttendanceMatrix m) {
    final read = ref.watch(attendanceMatrixProvider(widget.courseId));
    if (read.hasError) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: ErrorBanner(key: const ValueKey('attendance-table-stale'), error: read.error, onRetry: _reload),
      );
    }
    return m.inProgress
        ? UNotice(key: const ValueKey('attendance-table-live'), atPageTop: true, message: Text(l10n.attTableInProgress))
        : null;
  }

  Widget _nothing(AppLocalizations l10n, AttendanceMatrix m) => UHeadBody(
    head: _notice(l10n, m),
    slivers: [
      UFillSliver(
        child: m.students.isEmpty
            ? EmptyView(
                key: const ValueKey('attendance-table-no-students'),
                icon: AppIcons.userPlus,
                message: l10n.attTableNoStudents,
                hint: l10n.emptyRosterHint,
                action: UButton(
                  onPressed: () => context.go('/courses/${widget.courseId}/roster'),
                  icon: AppIcons.users,
                  label: Text(l10n.emptyGoRoster),
                ),
              )
            : EmptyView(
                key: const ValueKey('attendance-table-empty'),
                icon: AppIcons.table,
                kind: EmptyKind.ended,
                message: l10n.attSummaryEmpty,
              ),
      ),
    ],
  );

  Widget _table(AttendanceMatrix m) {
    final q = _search.text.trim().toLowerCase();
    return _ClassTable(
      sheets: m.sheets,
      students: [
        for (final s in m.students)
          if (q.isEmpty || s.who.displayName.toLowerCase().contains(q) || (s.who.studentNo?.toLowerCase().contains(q) ?? false)) s,
      ],
      zone: ref.watch(courseZoneProvider(widget.courseId)),
      onOpen: _openSheet,
      head: _Head(notice: _notice(AppLocalizations.of(context), m), search: _search, onSearch: () => setState(() {})),
      onClearSearch: () => setState(_search.clear),
    );
  }
}

/// The note, the search and what the marks mean.
class _Head extends StatelessWidget {
  const _Head({required this.notice, required this.search, required this.onSearch});
  final Widget? notice;
  final TextEditingController search;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?notice,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: LayoutBuilder(
            builder: (context, box) => Wrap(
              spacing: 24,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: box.maxWidth < 600 ? box.maxWidth : 320,
                  child: UTextField(
                    key: const ValueKey('attendance-table-search'),
                    controller: search,
                    onChanged: (_) => onSearch(),
                    prefixIcon: AppIcons.search,
                    hint: l10n.attTableSearchHint,
                  ),
                ),
                Wrap(
                  key: const ValueKey('attendance-table-legend'),
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final s in _Mark.statuses) _Mark(s),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const _Mark(null),
                        const SizedBox(width: 4),
                        Flexible(child: Text(l10n.attNotOnRoster, style: text.bodySmall)),
                      ],
                    ),
                  ],
                ),
                Text(l10n.attTableHint, style: text.bodySmall),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// A status as an icon, its word and a ground; null is a dash (not on the roster). On time has no ground, so that the others stand
/// out. The icon goes where both do not fit.
class _Mark extends StatelessWidget {
  const _Mark(this.status);
  final String? status;

  static const statuses = ['on_time', 'late', 'absent', 'leave'];

  static const _padding = 8.0;
  static const _gap = 4.0;

  static TextStyle style(BuildContext context) => Theme.of(context).textTheme.labelMedium!;

  /// As wide as the longest word needs.
  static double widthFor(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final words = [for (final s in statuses) _textSize(context, attStatusLabel(l10n, s), style(context)).width];
    return words.reduce(math.max) + _padding * 2 + _gap + AppIconSize.xs;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final (icon, ground, ink) = switch (status) {
      null => (null, null, c.inkSoft),
      'on_time' => (AppIcons.check, null, c.onSuccessContainer),
      'late' => (AppIcons.clock, c.warningContainer, c.onWarningContainer),
      'leave' => (AppIcons.calendarX, c.infoContainer, c.onInfoContainer),
      _ => (AppIcons.x, c.dangerContainer, c.onDangerContainer),
    };
    final word = status == null ? '—' : attStatusLabel(AppLocalizations.of(context), status!);
    return DecoratedBox(
      decoration: BoxDecoration(color: ground, borderRadius: BorderRadius.circular(AppRadius.chip)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: _padding, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[Icon(icon, size: AppIconSize.xs, color: ink), const SizedBox(width: _gap)],
            Flexible(
              child: Text(word, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: style(context).tinted(ink)),
            ),
          ],
        ),
      ),
    );
  }
}

Size _textSize(BuildContext context, String text, TextStyle style) {
  final p = TextPainter(
    text: TextSpan(
      text: text,
      style: MediaQuery.boldTextOf(context) ? style.copyWith(fontWeight: FontWeight.bold) : style,
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  // Room for rounding.
  final size = Size(p.width.ceilToDouble() + 1, p.height.ceilToDouble());
  p.dispose();
  return size;
}

class _ClassTable extends StatelessWidget {
  const _ClassTable({
    required this.sheets,
    required this.students,
    required this.zone,
    required this.onOpen,
    required this.head,
    required this.onClearSearch,
  });

  final List<MatrixSheet> sheets;
  final List<MatrixStudent> students;
  final CourseZone zone;
  final ValueChanged<MatrixSheet> onOpen;
  final Widget head;
  final VoidCallback onClearSearch;

  static const _titleLines = 2;
  static const _padding = 8.0;

  /// The sheet's own name; null when it has none, or is called by the time it opened.
  String? _title(MatrixSheet s) {
    final at = s.openedAt;
    if (s.title.isEmpty) return null;
    if (at == null) return s.title;
    final course = CourseZone.stamp(zone.courseWall(at));
    return s.title == zone.dateTime(at) || s.title == course ? null : s.title;
  }

  String _name(AppLocalizations l10n, MatrixSheet s) => [
    _title(s) ?? (s.openedAt == null ? attModeLabel(l10n, s.mode) : null),
    if (s.openedAt != null) zone.text(l10n, s.openedAt!),
  ].nonNulls.join(' ');

  /// The cell of a total; the first one is set off from the sheets by a line.
  static Widget _totalCell(BuildContext context, int total, Widget child) => DecoratedBox(
    decoration: BoxDecoration(
      border: total == 0
          ? Border(
              left: BorderSide(color: context.appColors.lineStrong, width: context.ui.lineWidth),
            )
          : null,
    ),
    child: Padding(padding: const EdgeInsets.all(_padding), child: child),
  );

  /// What the columns after the sheets are called: the four statuses, then the rate.
  static List<String> _totalNames(AppLocalizations l10n) => [
    for (final s in _Mark.statuses) attStatusLabel(l10n, s),
    l10n.statsAttendanceRate,
  ];

  static List<int> _counts(SummaryRow r) => [r.onTime, r.late, r.absent, r.leave];

  static String _total(SummaryRow r, int i) => i < _Mark.statuses.length ? '${_counts(r)[i]}' : formatRate(r.attendanceRate);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final compact = WindowSize.of(context).isCompact;
    final headStyle = text.labelMedium!.tinted(c.ink);
    final small = text.bodySmall!.tinted(c.inkSoft);
    final nameStyle = text.bodyMedium!.tinted(c.ink);
    final titled = sheets.any((s) => _title(s) != null);
    // Another clock than the course's: its time stands on a line of its own.
    final abroad = sheets.any((s) => s.openedAt != null && zone.differs(s.openedAt!));

    final lineHeight = _textSize(context, l10n.attTableStudent, small).height;
    final headLine = _textSize(context, l10n.attTableStudent, headStyle).height;
    final headerHeight = math.max(
      context.ui.minTarget,
      _padding * 2 + (titled ? headLine * _titleLines : 0) + lineHeight * (abroad ? 2 : 1) + (titled ? 0 : headLine),
    );
    // Large text on a phone: the student number goes under the seat rather than being cut.
    final aboutLines = compact && MediaQuery.textScalerOf(context).scale(14) > 14 * 1.3 ? 2 : 1;
    final rowHeight = math.max(
      context.ui.minTarget,
      (_padding * 2 + _textSize(context, l10n.attTableStudent, nameStyle).height + lineHeight * aboutLines).ceilToDouble(),
    );
    final totalNames = _totalNames(l10n);
    final rateWidth = _textSize(context, formatRate(1), nameStyle).width;
    final totals = [
      for (final (i, name) in totalNames.indexed)
        math.max(48.0, math.max(_textSize(context, name, headStyle).width, i == _Mark.statuses.length ? rateWidth : 0) + _padding * 2),
    ];
    final leastSheet = [
      56.0,
      _Mark.widthFor(context) + _padding,
      _textSize(context, '00-00', headStyle).width + _padding * 2,
    ].reduce(math.max);

    return LayoutBuilder(
      builder: (context, box) {
        // On a phone the names leave room for the marks; a long one is cut, and read out in full.
        final page = box.maxWidth - UFrozenTable.margin * 2;
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        var lead = math.min(page * 0.45, (compact ? 116.0 : UColumn.studentWidth * 0.75) * math.min(scale, 1.6));
        final rest = UFrozenTable.roomFor(box.maxWidth, lead) - totals.fold(0.0, (a, b) => a + b);
        // Few sheets: the columns share the room, up to a width that still reads as a table; the names take some of what is left.
        final sheet = (rest / sheets.length).clamp(leastSheet, math.max(leastSheet, 144.0)).toDouble();
        lead += (rest - sheet * sheets.length).clamp(0, 120);
        return UFrozenTable(
          key: const ValueKey('attendance-table'),
          head: head,
          leadWidth: lead,
          columnWidths: [for (final _ in sheets) sheet, ...totals],
          headerHeight: headerHeight.ceilToDouble(),
          rowHeight: rowHeight,
          rowCount: students.length,
          // The newest is what a teacher looks for.
          startColumn: sheets.length - 1,
          opens: (column) => column < sheets.length,
          onOpen: (_, column) => onOpen(sheets[column]),
          label: (row, column) {
            final total = column - sheets.length;
            if (row == UFrozenTable.headerRow) {
              return total < 0 ? _name(l10n, sheets[column]) : totalNames[total];
            }
            final s = students[row];
            if (total == _Mark.statuses.length) {
              final rate = s.who.attendanceRate == null ? l10n.attRateNone : _total(s.who, total);
              return l10n.attTableCell(s.who.displayName, totalNames[total], rate);
            }
            if (total >= 0) return l10n.attTableTotal(s.who.displayName, totalNames[total], _counts(s.who)[total]);
            final mark = s.marks.elementAtOrNull(column);
            return l10n.attTableCell(
              s.who.displayName,
              _name(l10n, sheets[column]),
              mark == null ? l10n.attNotOnRoster : attStatusLabel(l10n, mark),
            );
          },
          corner: Padding(
            padding: const EdgeInsets.all(_padding),
            child: Align(
              alignment: AlignmentDirectional.bottomStart,
              child: Text(l10n.attTableStudent, style: headStyle),
            ),
          ),
          header: (context, column) {
            final total = column - sheets.length;
            if (total >= 0) {
              return _totalCell(
                context,
                total,
                Align(
                  alignment: AlignmentDirectional.bottomEnd,
                  child: Text(totalNames[total], maxLines: 1, softWrap: false, style: headStyle),
                ),
              );
            }
            final s = sheets[column];
            final title = _title(s);
            final at = s.openedAt;
            final (day, clock) = at == null ? (null, null) : (zone.date(at).substring(5), zone.clock(at));
            Widget line(String t, TextStyle style, [int lines = 1]) =>
                Text(t, maxLines: lines, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: style);
            return UTooltip(
              message: _name(l10n, s),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: _padding),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (title != null || day == null)
                      line(title ?? attModeLabel(l10n, s.mode), headStyle, _titleLines)
                    else
                      line(day, headStyle),
                    if (day != null) line(title == null ? clock! : day, small),
                    if (at != null && zone.differs(at)) line(zone.courseTime(l10n, at), small),
                  ],
                ),
              ),
            );
          },
          lead: (context, row) {
            final who = students[row].who;
            final about = [if (who.seatNo != null) '${who.seatNo}', ?who.studentNo].join(' · ');
            return Semantics(
              container: true,
              label: [who.displayName, if (about.isNotEmpty) about].join(' · '),
              excludeSemantics: true,
              child: Padding(
                key: ValueKey('table-student-${who.userId}'),
                padding: const EdgeInsets.symmetric(horizontal: _padding),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(who.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: nameStyle),
                    if (about.isNotEmpty) Text(about, maxLines: aboutLines, overflow: TextOverflow.ellipsis, style: small),
                  ],
                ),
              ),
            );
          },
          cell: (context, row, column) {
            final s = students[row];
            final total = column - sheets.length;
            if (total >= 0) {
              return _totalCell(
                context,
                total,
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Text(
                    _total(s.who, total),
                    key: ValueKey('table-total-${s.who.userId}-${_Mark.statuses.elementAtOrNull(total) ?? 'rate'}'),
                    style: nameStyle,
                  ),
                ),
              );
            }
            return Center(key: ValueKey('table-cell-${s.who.userId}-${sheets[column].id}'), child: _Mark(s.marks.elementAtOrNull(column)));
          },
          empty: UFillSliver(
            child: EmptyView(
              key: const ValueKey('attendance-table-no-match'),
              icon: AppIcons.searchX,
              kind: EmptyKind.notFound,
              message: l10n.attTableNoMatch,
              action: UButton.secondary(onPressed: onClearSearch, label: Text(l10n.emptyClearFilters)),
            ),
          ),
        );
      },
    );
  }
}
