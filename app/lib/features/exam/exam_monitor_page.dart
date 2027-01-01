import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/realtime/reload_gate.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/stat_tiles.dart';
import '../activities/activity_page_nav.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import 'exam_monitor.dart';
import 'exam_repository.dart';
import 'exam_windows.dart' show examOwnTimeText;

/// The proctoring log of one exam (T-EXAM-09 / T-EXAM-12): re-read when the live channel pushes a stored event or a
/// student leaves or comes back, or a window changes (SDD §22.32.5 #5: 1 s trailing debounce, at most 3 s, then at least 10 s between reads and
/// one more after the last event), so the console and the page stay current; the red "away now" marker comes live from the channel
/// without a read. After the exam closes it is a plain read.
final examMonitorProvider = AsyncNotifierProvider.autoDispose
    .family<ExamMonitorController, MonitorView, ({String courseId, String activityId})>(ExamMonitorController.new);

/// Trailing debounce of a monitor re-read, and the longest a burst of events may hold it back.
const monitorReloadDebounce = Duration(seconds: 1);
const monitorReloadMaxWait = Duration(seconds: 3);

/// While events keep coming, re-reads are at least this far apart (who is away now comes over the channel itself).
const monitorReloadGap = Duration(seconds: 10);

class ExamMonitorController extends AsyncNotifier<MonitorView> {
  ExamMonitorController(this.key);
  final ({String courseId, String activityId}) key;

  Timer? _trailing;
  Timer? _maxWait;
  bool _byTeacher = false;
  late ReloadGate _gate;

  @override
  Future<MonitorView> build() {
    final gate = _gate = ReloadGate(_reload, gap: monitorReloadGap);
    final live = liveProvider(key.courseId);
    ref.listen(live.select((s) => s.monitor[key.activityId]?.rev ?? 0), (_, _) => _poke());
    ref.listen(live.select((s) => s.monitor[key.activityId]?.away), (_, _) => _poke());
    ref.listen(live.select((s) => s.examWindows[key.activityId]?.serial ?? 0), (_, _) => _poke(byTeacher: true));
    // Added time moves every deadline shown here.
    ref.listen(live.select((s) => (s.activities[key.activityId]?.durationSec, s.activities[key.activityId]?.endsAt)), (prev, next) {
      if (prev != null && prev != (null, null) && next != (null, null)) _poke(byTeacher: true);
    });
    ref.onDispose(() {
      _trailing?.cancel();
      _maxWait?.cancel();
      gate.dispose();
    });
    return ref.read(examRepositoryProvider).monitor(key.activityId);
  }

  /// A student's time is over: read whether their paper was collected.
  void deadlinePassed() => _poke();

  /// A pushed event: read again 1 s after the last one, or 3 s after the first of a burst; the last event is always
  /// followed by a read. [byTeacher]: times changed by hand do not wait for the gap.
  void _poke({bool byTeacher = false}) {
    _byTeacher = _byTeacher || byTeacher;
    _trailing?.cancel();
    _trailing = Timer(monitorReloadDebounce, _fire);
    _maxWait ??= Timer(monitorReloadMaxWait, _fire);
  }

  void _fire() {
    _trailing?.cancel();
    _maxWait?.cancel();
    _trailing = null;
    _maxWait = null;
    _byTeacher ? unawaited(_gate.now()) : _gate.poke();
    _byTeacher = false;
  }

  /// A failed read keeps the last view.
  Future<void> _reload() async {
    try {
      final v = await ref.read(examRepositoryProvider).monitor(key.activityId);
      if (ref.mounted) state = AsyncData(v);
    } on Object {
      // The next event (or the refresh button) tries again.
    }
  }
}

/// Localized duration (seconds, or minutes and seconds).
String monitorDuration(AppLocalizations l10n, int ms) {
  final total = (ms / 1000).round();
  return total < 60 ? l10n.examMonitorSeconds(total) : l10n.examMonitorMinutes(total ~/ 60, total % 60);
}

/// One line for a feed event: what, how long, and whether it was after the hand-in.
String monitorEventText(AppLocalizations l10n, MonitorEvent e) {
  if (e.isMultiDevice) return l10n.examMonitorMultiDevice(e.deviceCount ?? 2);
  final ms = e.durationMs;
  final length = ms == null ? null : monitorDuration(l10n, ms);
  final after = [if (e.afterSubmit) l10n.examMonitorAfterSubmit];
  if (!e.isSignal) {
    return [
      length == null
          ? l10n.examMonitorLeftUnknown
          : e.noReturn
          ? l10n.examMonitorLeftNoReturn(length)
          : l10n.examMonitorLeft(length),
      if (e.picker) l10n.examMonitorPickerLeave,
      ...after,
    ].join(' · ');
  }
  if (e.kind == 'no_fullscreen' && e.action == 'unsupported') return [l10n.examMonitorFullscreenUnsupported, ...after].join(' · ');
  final label = switch ((e.kind, e.action)) {
    ('clipboard', 'paste') when e.internal => l10n.examMonitorSignalPasteInternal,
    ('clipboard', 'paste') => l10n.examMonitorSignalPaste,
    ('clipboard', 'copy') => l10n.examMonitorSignalCopy,
    ('clipboard', 'cut') => l10n.examMonitorSignalCut,
    ('clipboard', 'drop') when e.internal => l10n.examMonitorSignalDropInternal,
    ('clipboard', 'drop') => l10n.examMonitorSignalDrop,
    ('print', _) => l10n.examMonitorSignalPrint,
    ('multi_screen', _) => l10n.examMonitorSignalMultiScreen,
    ('fullscreen_exit', _) => l10n.examMonitorSignalFullscreenExit,
    ('blur', _) => l10n.examMonitorSignalBlur,
    ('multi_window', _) => l10n.examMonitorSignalMultiWindow,
    ('screenshot', _) => l10n.examMonitorSignalScreenshot,
    ('recording', _) => l10n.examMonitorSignalRecording,
    ('picker', _) => l10n.examMonitorSignalPicker,
    ('no_fullscreen', _) => l10n.examMonitorSignalNoFullscreen,
    _ => l10n.examMonitorSignalOther,
  };
  return [l10n.examMonitorSignalCount(label, e.count ?? 1), if (length != null) l10n.examMonitorSignalTotal(length), ...after].join(' · ');
}

/// What a suspicious mark means, and what harmless cause it can have; null for an event without a mark.
String? monitorEventWhy(AppLocalizations l10n, MonitorEvent e) {
  if (e.isMultiDevice) return l10n.examMonitorWhyMultiDevice;
  if (!e.suspicious) return null;
  return switch (e.kind) {
    'leave' => e.noReturn ? l10n.examMonitorWhyNoReturn : l10n.examMonitorWhyLeave,
    'clipboard' => l10n.examMonitorWhyPaste,
    'print' => l10n.examMonitorWhyPrint,
    'fullscreen_exit' => l10n.examMonitorWhyFullscreenExit,
    'multi_window' => l10n.examMonitorWhyMultiWindow,
    'screenshot' => l10n.examMonitorWhyScreenshot,
    'recording' => l10n.examMonitorWhyRecording,
    _ => null,
  };
}

String _who(MonitorEvent e) => [if (e.seatNo != null) '${e.seatNo}', e.displayName].join(' ');

/// A student's individual window now (T-EXAM-14): extended / make-up / make-up pending; null for the class period or an ended one.
String? examWindowStateLabel(AppLocalizations l10n, String? state) => switch (state) {
  'extended' => l10n.examWindowStateExtended,
  'makeup' => l10n.examWindowStateMakeup,
  'pending' => l10n.examWindowStatePending,
  _ => null,
};

String paperStateLabel(AppLocalizations l10n, PaperState s) => switch (s) {
  PaperState.notEntered => l10n.examMonitorStateNotEntered,
  PaperState.inProgress => l10n.examMonitorStateInProgress,
  PaperState.submitted => l10n.examMonitorStateSubmitted,
};

/// Console line of an exam being written (T-EXAM-09): who is off the paper right now, suspicious events so
/// far, the newest event, and the way to the full log. Staff only; nothing when proctoring is off (T-EXAM-11).
class ExamMonitorSummary extends ConsumerWidget {
  const ExamMonitorSummary({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final live = ref.watch(liveProvider(courseId).select((s) => s.monitor[activityId])) ?? const LiveMonitor();
    final view = ref.watch(examMonitorProvider((courseId: courseId, activityId: activityId))).value;
    if (view == null || !view.enabled) return const SizedBox.shrink();
    final latest = live.latest ?? (view.events.isEmpty ? null : view.events.first);
    final awayNow = {
      ...live.away.keys,
      for (final s in view.students)
        if (s.awaySince != null) s.userId,
    }.length;
    return UObjectCard(
      key: const ValueKey('exam-monitor-summary'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Wrap(
        spacing: 12,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.eye, size: 16, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(l10n.examMonitorTitle, style: theme.textTheme.labelLarge),
            ],
          ),
          Text(
            l10n.examMonitorAwayNow(awayNow),
            key: const ValueKey('exam-monitor-away-count'),
            style: awayNow == 0 ? null : theme.textTheme.bodyMedium?.copyWith(color: c.caution, fontWeight: FontWeight.w600),
          ),
          Text(
            l10n.examMonitorSuspiciousTotal(view.suspiciousTotal),
            key: const ValueKey('exam-monitor-suspicious-count'),
            style: view.suspiciousTotal == 0 ? null : theme.textTheme.bodyMedium?.copyWith(color: c.danger),
          ),
          if (latest != null)
            Text(
              l10n.examMonitorLatest('${_who(latest)} ${monitorEventText(l10n, latest)}'),
              key: const ValueKey('exam-monitor-latest'),
              style: theme.textTheme.bodyMedium,
            ),
          UButton.quiet(
            key: const ValueKey('exam-monitor-open'),
            onPressed: () => context.push('/courses/$courseId/activities/$activityId/monitor'),
            icon: AppIcons.chevronRight,
            label: Text(l10n.examMonitorTitle),
          ),
        ],
      ),
    );
  }
}

/// T-EXAM-09 / T-EXAM-12 proctoring (`/courses/{cid}/activities/{aid}/monitor`): live while the exam is open,
/// the same dashboard afterwards (from the console, the exam statistics page and the staff actions of a
/// settled exam). Only reachable from the App when proctoring is on (T-EXAM-11).
class ExamMonitorPage extends ConsumerWidget {
  const ExamMonitorPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final key = (courseId: courseId, activityId: activityId);
    return UPage(
      strip: const ActivityPageNav(),
      title: Text(l10n.examMonitorTitle),
      actions: [
        // T-EXAM-14: individual windows from the proctoring page too.
        UIconButton(
          key: const ValueKey('exam-monitor-windows'),
          tooltip: l10n.examWindowsTitle,
          onPressed: () => context.push('/courses/$courseId/activities/$activityId/windows'),
          icon: AppIcons.timer,
        ),
        UIconButton(
          key: const ValueKey('exam-monitor-refresh'),
          tooltip: l10n.reload,
          onPressed: () => ref.invalidate(examMonitorProvider(key)),
          icon: AppIcons.refreshCw,
        ),
      ],
      body: ExamMonitorPanel(courseId: courseId, activityId: activityId),
    );
  }
}

enum _Tab { students, alerts }

/// Sort keys of the class list (also the table's column order). `data` only when the server tells it.
enum _Sort { seat, name, state, device, leaves, suspicious, away, data }

/// The dashboard: counts, then the class (state, device type, leaving now, totals; sort and "only
/// suspicious") or the alert feed.
class ExamMonitorPanel extends ConsumerStatefulWidget {
  const ExamMonitorPanel({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<ExamMonitorPanel> createState() => _ExamMonitorPanelState();
}

class _ExamMonitorPanelState extends ConsumerState<ExamMonitorPanel> {
  _Tab _tab = _Tab.students;
  bool _onlySuspicious = false;

  /// T-EXAM-14: only students writing a make-up now.
  bool _onlyMakeup = false;

  /// Default: most suspicious first.
  _Sort _sort = _Sort.suspicious;
  bool _ascending = false;

  ({String courseId, String activityId}) get _key => (courseId: widget.courseId, activityId: widget.activityId);

  List<MonitorStudent> _sorted(AppLocalizations l10n, List<MonitorStudent> list, bool Function(MonitorStudent) away) {
    int bySeat(MonitorStudent a, MonitorStudent b) => (a.seatNo ?? 1 << 30).compareTo(b.seatNo ?? 1 << 30);
    int cmp(MonitorStudent a, MonitorStudent b) => switch (_sort) {
      _Sort.seat => bySeat(a, b),
      _Sort.name => a.displayName.compareTo(b.displayName),
      // Away now first, then by how far along the paper is.
      _Sort.state => (away(a) ? 3 : a.state.index).compareTo(away(b) ? 3 : b.state.index),
      _Sort.device => a.deviceLabel(l10n).compareTo(b.deviceLabel(l10n)),
      _Sort.leaves => a.leaveCount.compareTo(b.leaveCount),
      _Sort.suspicious => a.suspiciousCount.compareTo(b.suspiciousCount),
      _Sort.away => a.awayMs.compareTo(b.awayMs),
      _Sort.data => a.gapMs.compareTo(b.gapMs),
    };
    return [...list]..sort((a, b) {
      final r = _ascending ? cmp(a, b) : cmp(b, a);
      return r != 0 ? r : bySeat(a, b);
    });
  }

  /// Fires when the next student's time is over: nothing is pushed for it.
  Timer? _deadline;

  void _armDeadline(MonitorView v, int nowMs) {
    _deadline?.cancel();
    if (v.status != 'open') return;
    int? next;
    for (final s in v.students) {
      final end = s.endsAt;
      if (s.state != PaperState.inProgress || end == null || s.timeUp(nowMs)) continue;
      if (next == null || end < next) next = end;
    }
    // At most an hour at a time; every rebuild arms it anew.
    if (next == null) return;
    final wait = (next + MonitorStudent.timeUpAfterMs + 1 - nowMs).clamp(1, 3600000);
    _deadline = Timer(Duration(milliseconds: wait), () {
      if (!mounted) return;
      ref.read(examMonitorProvider(_key).notifier).deadlinePassed();
      setState(() {});
    });
  }

  @override
  void dispose() {
    _deadline?.cancel();
    super.dispose();
  }

  void _sortBy(_Sort s, bool ascending) => setState(() {
    _sort = s;
    _ascending = ascending;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final zone = ref.watch(courseZoneProvider(widget.courseId));
    final async = ref.watch(examMonitorProvider(_key));
    final live = ref.watch(liveProvider(widget.courseId).select((s) => s.monitor[widget.activityId])) ?? const LiveMonitor();
    final v = async.value;
    if (v == null) {
      return async.hasError && !async.isLoading
          ? ErrorView(error: async.error!, describe: ErrorCodeMapper.describe, onRetry: () => ref.invalidate(examMonitorProvider(_key)))
          : const ULoading();
    }
    if (!v.enabled) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(l10n.examMonitorNotEnabled, key: const ValueKey('exam-monitor-disabled'), textAlign: TextAlign.center),
        ),
      );
    }
    final open = v.status == 'open';
    // Off the paper right now: the server's view as of the last read, or a live "away" since.
    final offsetMs = ref.watch(liveProvider(widget.courseId).select((s) => s.offsetMs));
    final nowMs = DateTime.now().millisecondsSinceEpoch + offsetMs;
    _armDeadline(v, nowMs);
    // The time each student has left is worth a line only where it is their own.
    _Time? timeOf(MonitorStudent s) {
      if (s.state != PaperState.inProgress) return null;
      if (s.timeUp(nowMs) || (v.personal && v.status == 'closed')) return const _Time.up();
      final end = s.endsAt;
      return open && end != null && (v.personal || s.window != null) ? _Time.until(end, offsetMs) : null;
    }

    bool away(MonitorStudent s) =>
        open && !s.timeUp(nowMs) && s.state != PaperState.submitted && (live.away.containsKey(s.userId) || s.awaySince != null);
    bool suspicious(MonitorStudent s) => s.suspiciousCount > 0 || s.multiDevice || away(s);
    final shown = _sorted(l10n, [
      for (final s in v.students)
        if ((!_onlySuspicious || suspicious(s)) && (!_onlyMakeup || s.inMakeup)) s,
    ], away);
    final awayNow = v.students.where(away).toList();
    final sorts = _sorts(v.students.any((s) => s.data != null));
    final missing = v.students.any((s) => s.state != PaperState.notEntered && s.data != null && s.data != MonitorData.ok);
    final compact = WindowSize.of(context).isCompact;
    return PageInsets(
      width: PageWidth.table,
      padding: const EdgeInsets.all(16).clearOfBottom(context),
      builder: (context, padding) => ListView(
        key: const ValueKey('exam-monitor-panel'),
        padding: padding,
        children: [
          Text(
            l10n.examMonitorRecordOnly(v.suspiciousAfterMs ~/ 1000),
            key: const ValueKey('exam-monitor-rule'),
            style: theme.textTheme.bodyMedium,
          ),
          if (zone.differs(DateTime.now().millisecondsSinceEpoch)) ...[
            const SizedBox(height: 4),
            Text(l10n.zoneNote(zone.city(l10n)), key: const ValueKey('course-zone-note'), style: theme.textTheme.bodyMedium),
          ],
          if (v.personal) ...[
            const SizedBox(height: 8),
            Text(
              [
                examOwnTimeText(l10n, zone, durationSec: v.durationSec, latestEndAt: v.latestEndAt, withCourse: false),
                if (v.durationSec != null) l10n.examTeachOwnTimeNote,
              ].join('\n'),
              key: const ValueKey('exam-monitor-own-time'),
              style: theme.textTheme.bodyMedium,
            ),
          ],
          const SizedBox(height: 24),
          _Stats(summary: v.summary),
          if (open && awayNow.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              key: const ValueKey('exam-monitor-away'),
              spacing: 8,
              runSpacing: 8,
              children: [
                PaperTag(
                  l10n.examMonitorAwayNow(awayNow.length),
                  key: const ValueKey('exam-monitor-tag-away'),
                  variant: PaperTagVariant.brick,
                ),
                for (final s in awayNow) UChip(key: ValueKey('exam-monitor-away-${s.userId}'), label: _name(s), icon: AppIcons.eyeOff),
              ],
            ),
          ],
          const SizedBox(height: 24),
          USegmented<_Tab>(
            key: const ValueKey('exam-monitor-tabs'),
            expand: compact,
            segments: [
              USegment(value: _Tab.students, label: l10n.examMonitorClassTitle, key: const ValueKey('exam-monitor-tab-students')),
              USegment(value: _Tab.alerts, label: l10n.examMonitorAlerts, key: const ValueKey('exam-monitor-tab-feed')),
            ],
            selected: _tab,
            onChanged: (t) => setState(() => _tab = t),
          ),
          const SizedBox(height: 12),
          if (_tab == _Tab.alerts)
            ..._feed(context, v, zone)
          else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                UChip(
                  key: const ValueKey('exam-monitor-only-suspicious'),
                  label: l10n.examMonitorOnlySuspicious,
                  selected: _onlySuspicious,
                  onSelected: (on) => setState(() => _onlySuspicious = on),
                ),
                if (v.students.any((s) => s.window != null))
                  UChip(
                    key: const ValueKey('exam-monitor-only-makeup'),
                    label: l10n.examMonitorOnlyMakeup,
                    selected: _onlyMakeup,
                    onSelected: (on) => setState(() => _onlyMakeup = on),
                  ),
                if (compact)
                  SizedBox(
                    width: 200,
                    child: USelect<_Sort>(
                      key: const ValueKey('exam-monitor-sort'),
                      value: _sort,
                      options: [for (final s in sorts) USelectOption(s, _sortLabel(l10n, s))],
                      // Names and seats read best A→Z; counts most first.
                      onChanged: (s) => _sortBy(s, s == _Sort.seat || s == _Sort.name || s == _Sort.device),
                    ),
                  ),
              ],
            ),
            if (missing)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: UHelpText(
                  l10n.examMonitorDataHelp,
                  key: const ValueKey('exam-monitor-data-help'),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            const SizedBox(height: 16),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(l10n.examMonitorNoStudents, key: const ValueKey('exam-monitor-no-students'), textAlign: TextAlign.center),
              )
            else if (compact)
              for (final s in shown) _StudentCard(student: s, away: away(s), time: timeOf(s), zone: zone)
            else
              _table(context, shown, away, timeOf, sorts, zone),
          ],
        ],
      ),
    );
  }

  static List<_Sort> _sorts(bool withData) => [
    for (final s in _Sort.values)
      if (withData || s != _Sort.data) s,
  ];

  String _sortLabel(AppLocalizations l10n, _Sort s) => switch (s) {
    _Sort.seat => l10n.examSeat,
    _Sort.name => l10n.examStudent,
    _Sort.state => l10n.examMonitorColState,
    _Sort.device => l10n.examMonitorColDevice,
    _Sort.leaves => l10n.examMonitorColLeaves,
    _Sort.suspicious => l10n.examMonitorColSuspicious,
    _Sort.away => l10n.examMonitorColAway,
    _Sort.data => l10n.examMonitorColData,
  };

  Widget _table(
    BuildContext context,
    List<MonitorStudent> students,
    bool Function(MonitorStudent) away,
    _Time? Function(MonitorStudent) timeOf,
    List<_Sort> sorts,
    CourseZone zone,
  ) {
    final l10n = AppLocalizations.of(context);
    void sort(int column, bool ascending) => _sortBy(_Sort.values[column], ascending);
    return UTable(
      key: const ValueKey('exam-monitor-students'),
      sortColumn: _sort.index,
      sortAscending: _ascending,
      columns: [
        for (final s in sorts)
          UColumn(
            label: _sortLabel(l10n, s),
            numeric: const {_Sort.leaves, _Sort.suspicious, _Sort.away}.contains(s),
            onSort: sort,
            width: switch (s) {
              _Sort.seat => UColumn.seatWidth,
              _Sort.name => UColumn.studentWidth,
              _ => null,
            },
          ),
      ],
      rows: [
        for (final s in students)
          URowData(
            key: ValueKey('exam-monitor-student-${s.userId}'),
            highlight: s.suspiciousCount > 0 || s.multiDevice,
            cells: [
              Text(s.seatNo?.toString() ?? '–'),
              Text([s.displayName, if (s.studentNo != null) s.studentNo!].join(' ')),
              _StateCell(student: s, away: away(s), time: timeOf(s), zone: zone),
              Text(s.devices.isEmpty ? '–' : s.deviceLabel(l10n), key: ValueKey('exam-monitor-student-${s.userId}-device')),
              Text('${s.leaveCount}', key: ValueKey('exam-monitor-student-${s.userId}-leaves')),
              Text('${s.suspiciousCount}', key: ValueKey('exam-monitor-student-${s.userId}-suspicious')),
              Text(monitorDuration(l10n, s.awayMs), key: ValueKey('exam-monitor-student-${s.userId}-away')),
              if (sorts.contains(_Sort.data)) _DataLines(student: s, zone: zone),
            ],
          ),
      ],
    );
  }

  List<Widget> _feed(BuildContext context, MonitorView v, CourseZone zone) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    if (v.events.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Text(l10n.examMonitorEmpty, key: const ValueKey('exam-monitor-empty'), textAlign: TextAlign.center),
        ),
      ];
    }
    return [
      for (final (i, e) in v.events.indexed)
        UListRow(
          key: ValueKey('exam-monitor-event-${e.id}'),
          first: i == 0,
          dense: true,
          leading: Icon(
            e.isMultiDevice || e.isSignal ? AppIcons.monitorSmartphone : AppIcons.eyeOff,
            color: e.suspicious || e.isMultiDevice ? c.danger : theme.colorScheme.onSurfaceVariant,
          ),
          title: Text([_who(e), if (e.studentNo != null) e.studentNo!].join(' ')),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  monitorEventText(l10n, e),
                  if (e.leftAt case final left?)
                    l10n.examMonitorDeviceTime(
                      [zone.clockSeconds(left), if (e.returnedAt case final back?) zone.clockSeconds(back)].join('–'),
                    ),
                ].join(' · '),
                key: ValueKey('exam-monitor-event-${e.id}-text'),
              ),
              if (monitorEventWhy(l10n, e) case final why?)
                Text(why, key: ValueKey('exam-monitor-why-${e.id}'), style: theme.textTheme.bodySmall),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (e.suspicious || e.isMultiDevice) ...[
                PaperTag(l10n.examMonitorSuspicious, variant: PaperTagVariant.brick, key: ValueKey('exam-monitor-flag-${e.id}')),
                const SizedBox(width: 8),
              ],
              Text(zone.clockSeconds(e.receivedAt), style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      if (v.truncated)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(l10n.examMonitorTruncated(v.events.length), style: theme.textTheme.bodyMedium),
        ),
    ];
  }
}

String _name(MonitorStudent s) => [if (s.seatNo != null) '${s.seatNo}', s.displayName].join(' ');

/// The five counts: roster, not entered, entered, suspicious, submitted.
class _Stats extends StatelessWidget {
  const _Stats({required this.summary});
  final MonitorSummary summary;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    Widget tile(String key, String label, int n, {bool danger = false}) => UObjectCard(
      key: ValueKey('exam-monitor-stat-$key'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
          Text(
            '$n',
            key: ValueKey('exam-monitor-stat-$key-n'),
            style: theme.textTheme.headlineSmall?.numerals.copyWith(color: danger && n > 0 ? c.danger : null),
          ),
        ],
      ),
    );
    return StatTiles(
      children: [
        tile('roster', l10n.examMonitorStatRoster, summary.roster),
        tile('not-entered', l10n.examMonitorStatNotEntered, summary.notEntered),
        tile('entered', l10n.examMonitorStatEntered, summary.entered),
        tile('suspicious', l10n.examMonitorStatSuspicious, summary.suspicious, danger: true),
        tile('submitted', l10n.examMonitorStatSubmitted, summary.submitted),
        // T-EXAM-14: on extra time or in a make-up now, and make-ups still to begin.
        if (summary.windowsActive > 0 || summary.windowsPending > 0) ...[
          tile('windows-active', l10n.examMonitorStatWindowsActive, summary.windowsActive),
          tile('windows-pending', l10n.examMonitorStatWindowsPending, summary.windowsPending),
        ],
      ],
    );
  }
}

/// A student's own time: over without a hand-in ([up]), or running to [endsAt].
class _Time {
  const _Time.up() : endsAt = null, offsetMs = 0;
  const _Time.until(int this.endsAt, this.offsetMs);

  final int? endsAt;
  final int offsetMs;
  bool get up => endsAt == null;
}

/// Not entered / in progress / submitted, and the red away marker while off the paper right now.
class _StateCell extends StatelessWidget {
  const _StateCell({required this.student, required this.away, required this.zone, this.time, this.inCard = false});
  final MonitorStudent student;
  final bool away;
  final CourseZone zone;
  final _Time? time;

  /// The card has a line of its own for the time left.
  final bool inCard;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          time?.up ?? false ? l10n.examTeachTimeUp : paperStateLabel(l10n, student.state),
          key: ValueKey('exam-monitor-student-${student.userId}-state'),
        ),
        if (time != null && !inCard) _TimeLine(userId: student.userId, time: time!, zone: zone),
        if (away)
          Text(
            l10n.examMonitorAwayMarker,
            key: ValueKey('exam-monitor-student-${student.userId}-away-now'),
            style: theme.textTheme.bodySmall?.copyWith(color: c.danger, fontWeight: FontWeight.w600),
          ),
        if (student.removed) Text(l10n.examMonitorRemoved, style: theme.textTheme.bodySmall),
        if (student.noLimits)
          Text(
            l10n.examMonitorNoLimits,
            key: ValueKey('exam-monitor-student-${student.userId}-no-limits'),
            style: theme.textTheme.bodySmall,
          ),
        if (examWindowStateLabel(l10n, student.window?.state) case final w?)
          Text(w, key: ValueKey('exam-monitor-student-${student.userId}-window'), style: theme.textTheme.bodySmall),
        if (student.capped)
          Text(
            l10n.examMonitorCapped,
            key: ValueKey('exam-monitor-student-${student.userId}-capped'),
            style: theme.textTheme.bodyMedium?.copyWith(color: c.caution),
          ),
      ],
    );
  }
}

/// The time a student has left, and the clock time it ends; nothing once it is over.
class _TimeLine extends StatelessWidget {
  const _TimeLine({required this.userId, required this.time, required this.zone});
  final String userId;
  final _Time time;
  final CourseZone zone;

  @override
  Widget build(BuildContext context) {
    final end = time.endsAt;
    if (end == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final small = Theme.of(context).textTheme.bodySmall;
    return Wrap(
      key: ValueKey('exam-monitor-student-$userId-time'),
      spacing: 4,
      children: [
        Text(l10n.examTimeLeft, style: small),
        Countdown(key: ValueKey('cd-$end'), endsAt: end, offsetMs: time.offsetMs, style: small),
        Text(l10n.examWindowEndsAt(zone.shortDateTime(end)), style: small),
      ],
    );
  }
}

/// Whether the student's data is complete, and the times that go with it: facts, never coloured as suspicious.
class _DataLines extends StatelessWidget {
  const _DataLines({required this.student, required this.zone});
  final MonitorStudent student;
  final CourseZone zone;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final s = student;
    final small = Theme.of(context).textTheme.bodySmall;
    Text line(String key, String text) => Text(text, key: ValueKey('exam-monitor-student-${s.userId}-$key'), style: small);
    if (s.state == PaperState.notEntered || s.data == null) return line('data', '–');
    final after = s.afterSubmit;
    final afterFacts = [
      if (after.leaves > 0) l10n.examMonitorAfterLeaves(after.leaves, monitorDuration(l10n, after.awayMs)),
      if (after.signals > 0) l10n.examMonitorAfterSignals(after.signals),
      if (after.noFullscreenMs > 0) l10n.examMonitorNoFullscreenTotal(monitorDuration(l10n, after.noFullscreenMs)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(switch (s.data!) {
          MonitorData.none => l10n.examMonitorDataNone(monitorDuration(l10n, s.gapMs)),
          MonitorData.gaps => l10n.examMonitorDataGaps(monitorDuration(l10n, s.gapMs)),
          MonitorData.ok => l10n.examMonitorDataOk,
          MonitorData.unknown => l10n.examMonitorDataUnknown,
        }, key: ValueKey('exam-monitor-student-${s.userId}-data')),
        if (s.lastSeenAt case final at?) line('last-seen', l10n.examMonitorLastSeen(zone.clockSeconds(at))),
        if (s.blurMs > 0) line('blur', l10n.examMonitorBlurTotal(monitorDuration(l10n, s.blurMs))),
        if (s.noFullscreenMs > 0) line('no-fullscreen', l10n.examMonitorNoFullscreenTotal(monitorDuration(l10n, s.noFullscreenMs))),
        if (s.pickerMs > 0) line('picker', l10n.examMonitorPickerTotal(monitorDuration(l10n, s.pickerMs))),
        if (s.fullscreenUnsupported) line('fullscreen-unsupported', l10n.examMonitorFullscreenUnsupported),
        if (afterFacts.isNotEmpty) line('after-submit', l10n.examMonitorAfterSubmitTotals(afterFacts.join(l10n.examMonitorDeviceListJoin))),
      ],
    );
  }
}

/// A student on a phone: name and state, device type, then the totals.
class _StudentCard extends StatelessWidget {
  const _StudentCard({required this.student, required this.away, required this.zone, this.time});
  final MonitorStudent student;
  final bool away;
  final CourseZone zone;
  final _Time? time;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final s = student;
    final flagged = s.suspiciousCount > 0 || s.multiDevice;
    return UObjectCard(
      key: ValueKey('exam-monitor-student-${s.userId}'),
      margin: const EdgeInsets.only(bottom: 12),
      // Flagged students keep a caution frame (the object card has no tinted ground).
      frame: flagged ? c.caution : null,
      frameWidth: flagged ? 1.5 : null,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Text([_name(s), if (s.studentNo != null) s.studentNo!].join(' · '), style: theme.textTheme.titleSmall)),
              _StateCell(student: s, away: away, time: time, zone: zone, inCard: true),
            ],
          ),
          if (time != null) _TimeLine(userId: s.userId, time: time!, zone: zone),
          const SizedBox(height: 4),
          Text(
            s.devices.isEmpty ? '–' : s.deviceLabel(l10n),
            key: ValueKey('exam-monitor-student-${s.userId}-device'),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 4),
          Text(
            [
              '${l10n.examMonitorColLeaves} ${s.leaveCount}',
              '${l10n.examMonitorColSuspicious} ${s.suspiciousCount}',
              '${l10n.examMonitorColAway} ${monitorDuration(l10n, s.awayMs)}',
            ].join(' · '),
            key: ValueKey('exam-monitor-student-${s.userId}-totals'),
            style: theme.textTheme.bodyMedium?.copyWith(color: flagged ? c.danger : null),
          ),
          if (s.data != null) ...[const SizedBox(height: 4), _DataLines(student: s, zone: zone)],
        ],
      ),
    );
  }
}
