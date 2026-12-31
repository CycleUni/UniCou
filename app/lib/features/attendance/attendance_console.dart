import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/list_detail.dart';
import '../../core/realtime/away_from_list.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_announce.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveStatus;
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paging/paged.dart';
import '../../shared/paging/paged.dart' as paged show Page;
import '../../shared/paper/paper.dart';
import '../../shared/projector/projector_window_button.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/action_bar.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/empty_view.dart';
import '../ai_changes/ai_changes_repository.dart' show listenAiUndone;
import '../courses/courses_repository.dart' show courseArchivedProvider;
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_records_page.dart';
import 'attendance_repository.dart';
import 'create_attendance_dialog.dart';
import 'live_banner.dart';
import 'records_list.dart';
import 'sheet_opened.dart';
import 'sheet_row.dart';
import 'show_on_home_switch.dart';

/// T-ATT-02–08 staff console: the live sheet (countdown, counts, live roster, close, code) with the history of
/// sheets one press away or, when none is open, "start attendance" plus that history.
class AttendanceConsole extends ConsumerStatefulWidget {
  const AttendanceConsole({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<AttendanceConsole> createState() => _AttendanceConsoleState();
}

class _AttendanceConsoleState extends ConsumerState<AttendanceConsole> {
  late final PagedController<AttendanceSheet> _history = PagedController(
    (cursor) => cursor == null ? _ledger.during(_firstPage) : ref.read(attendanceRepositoryProvider).list(widget.courseId, cursor: cursor),
  );
  late final HintLedger _ledger = HintLedger.of(context, widget.courseId);

  Future<paged.Page<AttendanceSheet>> _firstPage() => ref.read(attendanceRepositoryProvider).list(widget.courseId);

  /// Wide windows: the sheet whose records show in the right pane.
  AttendanceSheet? _selected;

  /// The open sheet for which the teacher looks at the past ones instead; the next sheet starts on what runs now.
  String? _pastDuring;

  Future<void> _openSheet(AttendanceSheet s) async {
    if (ListDetail.isSideBySide(context)) {
      setState(() => _selected = s);
      return;
    }
    final away = AwayFromList(ref, widget.courseId, ledger: _ledger, scopes: const ['attendance']);
    await context.push('/courses/${widget.courseId}/attendance/${s.id}${s.mode == 'gps' ? '?mode=gps' : ''}');
    // The rows say how many were absent: a correction made there shows here, also while the channel is away.
    if (mounted && away.mayHaveChanged) unawaited(_history.reload());
  }

  @override
  void initState() {
    super.initState();
    _history.loadMore();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(liveProvider(widget.courseId).notifier).showConsole();
    });
  }

  @override
  void dispose() {
    _history.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final sheet = await showCreateAttendanceDialog(context, courseId: widget.courseId);
    if (sheet == null || !mounted) return;
    // Optimistic insert from the create response: the history row and (for a live sheet) the live
    // panel appear at once, without waiting for `attendance.opened`, a snapshot poll or a list
    // re-read; those confirm the same sheet in the background.
    _history.insertOrReplace((s) => s.id == sheet.id, sheet);
    if (sheet.mode != 'manual') {
      recordSheetOpened(ref, widget.courseId, sheet);
      unawaited(_history.reload());
      return;
    }
    // Manual sheets are marked by hand on their records page.
    unawaited(_history.reload());
    if (ListDetail.isSideBySide(context)) {
      setState(() => _selected = sheet);
      return;
    }
    await context.push('/courses/${widget.courseId}/attendance/${sheet.id}');
  }

  void _retrySettlement(EntitySettlement s) {
    // The row flips back to settling synchronously; settlement finishes behind it.
    final settled = ref.read(liveProvider(widget.courseId)).settledRevision;
    unawaited(
      ref.read(liveProvider(widget.courseId).notifier).retrySettlement(s.id, kind: 'attendance', title: s.title).then((_) {
        // One that settled has moved the revision, which reloads the history already (see build).
        if (mounted && ref.read(liveProvider(widget.courseId)).settledRevision == settled) unawaited(_history.reload());
      }),
    );
  }

  /// Pending / failed settlement rows above the history: a stopped sheet stays visible here (gray
  /// ground + spinner while settling, settlement failed with a retry) while the teacher works on other rows.
  List<Widget> _settlementRows(AppLocalizations l10n, LiveState live) => [
    for (final s in live.settlementsOf('attendance'))
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: UObjectRow(
          key: ValueKey('settling-sheet-${s.id}'),
          leading: const Icon(AppIcons.userCheck),
          title: Text(s.title.isEmpty ? l10n.attPhaseSettling : s.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            [
              s.failed ? l10n.actStatusSettleFailed : l10n.attPhaseSettling,
              if (s.failed && s.error != null && s.error is! SettlementTimeout) ErrorCodeMapper.describe(context, s.error!),
            ].join(' · '),
          ),
          pendingLabel: s.failed ? null : l10n.attPhaseSettling,
          trailing: s.failed
              ? UButton.secondary(
                  key: ValueKey('retry-settle-sheet-${s.id}'),
                  onPressed: () => _retrySettlement(s),
                  icon: AppIcons.refreshCw,
                  label: Text(l10n.retry),
                )
              : null,
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final live = ref.watch(liveProvider(widget.courseId));
    ref.listen(liveProvider(widget.courseId).select((s) => s.settledRevision), (_, _) => _history.reload());
    // Started on its own page while the channel is away: no `attendance.opened` comes to say that its row changed.
    ref.listen(liveProvider(widget.courseId).select((s) => s.openAttendance?.id), (_, id) {
      if (id != null && ref.read(liveProvider(widget.courseId)).status != LiveStatus.open) _history.reload();
    });
    // Another teacher made, edited or deleted a sheet or a schedule (docs/02-SDD.md 9.4.6): the list is read once.
    listenCourseChanged(
      ref,
      widget.courseId,
      'attendance',
      () {
        _history.reload();
        announceListUpdated(context);
      },
      active: () => mounted,
      ledger: _ledger,
    );
    listenAiUndone(ref, widget.courseId, const {'attendance', 'schedule'}, _history.reload);
    final current = live.openAttendance;
    // Archived: read-only, nothing new can be opened (the server answers 409 `courses.errArchived`).
    final archived = ref.watch(courseArchivedProvider(widget.courseId));
    final past = current != null && _pastDuring == current.id;
    final twoPanes = ListDetail.isSideBySide(context);
    Widget tools({required bool start}) => ActionBar(
      primary: !start
          ? null
          : UButton(key: const ValueKey('start-attendance'), onPressed: _start, icon: AppIcons.userCheck, label: Text(l10n.attStart)),
      secondary: [
        UButton.secondary(
          key: const ValueKey('attendance-schedules'),
          onPressed: () async {
            final away = AwayFromList(ref, widget.courseId, ledger: _ledger, scopes: const ['attendance']);
            await context.push('/courses/${widget.courseId}/attendance/schedules');
            // Scheduled sheets due soon show up in the history (old rows stay meanwhile).
            if (mounted && away.mayHaveChanged) unawaited(_history.reload());
          },
          icon: AppIcons.calendarSync,
          label: Text(l10n.attSchedules),
        ),
        UButton.secondary(
          key: const ValueKey('attendance-summary'),
          onPressed: () => context.push('/courses/${widget.courseId}/attendance/summary'),
          icon: AppIcons.table,
          label: Text(l10n.attSummary),
        ),
        UButton.secondary(
          key: const ValueKey('attendance-table-open'),
          onPressed: () => context.push('/courses/${widget.courseId}/attendance/table'),
          icon: AppIcons.grid3x3,
          label: Text(l10n.attTable),
        ),
      ],
    );
    // While a sheet is open, the head of either view; it scrolls with the rows.
    final headOpen = current == null
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              tools(start: false),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: USegmented<bool>(
                  segments: [
                    USegment(key: const ValueKey('attendance-view-current'), value: false, label: l10n.attViewCurrent),
                    USegment(key: const ValueKey('attendance-view-history'), value: true, label: l10n.attViewHistory),
                  ],
                  selected: past,
                  onChanged: (v) => setState(() => _pastDuring = v ? current.id : null),
                ),
              ),
            ],
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LiveBanner(courseId: widget.courseId, state: live),
        ..._settlementRows(l10n, live),
        if (current != null && !past)
          Expanded(
            child: _LiveSheetPanel(courseId: widget.courseId, sheet: current, offsetMs: live.offsetMs, lead: headOpen!),
          )
        else
          Expanded(
            child: ListenableBuilder(
              listenable: _history,
              builder: (context, _) => ListDetail(
                list: PagedListView<AttendanceSheet>(
                  controller: _history,
                  head: headOpen ?? tools(start: !archived),
                  emptyHead: headOpen ?? tools(start: false),
                  ruled: true,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  // D22: the first sheet starts from the empty state (an archived course offers none).
                  empty: EmptyView(
                    key: const ValueKey('attendance-empty'),
                    icon: AppIcons.userCheck,
                    message: l10n.attNoSheets,
                    action: archived || current != null
                        ? null
                        : UButton(
                            key: const ValueKey('attendance-empty-start'),
                            onPressed: _start,
                            icon: AppIcons.userCheck,
                            label: Text(l10n.attStart),
                          ),
                  ),
                  itemBuilder: (context, s) => AttendanceSheetRow(
                    courseId: widget.courseId,
                    sheet: s,
                    selected: twoPanes && s.id == _selected?.id,
                    onTap: () => _openSheet(s),
                  ),
                ),
                nothingToPick: _history.isEmpty,
                detail: switch (_selected) {
                  final sheet? => AttendanceRecordsPage(
                    key: ValueKey('records-pane-${sheet.id}'),
                    courseId: widget.courseId,
                    attendanceId: sheet.id,
                    sheet: sheet,
                    mode: sheet.mode,
                    embedded: true,
                    onDeleted: () {
                      setState(() => _selected = null);
                      _history.reload();
                    },
                    // The live panel takes the place of the list; coming back to it starts without a choice.
                    onOpened: (opened) {
                      setState(() => _selected = null);
                      _history.insertOrReplace((s) => s.id == opened.id, opened);
                    },
                    // The channel tells of it too, when there is one.
                    onChanged: () {
                      if (ref.read(liveProvider(widget.courseId)).status != LiveStatus.open) _history.reload();
                    },
                  ),
                  null => null,
                },
                onCloseDetail: () => setState(() => _selected = null),
                placeholder: EmptyView(icon: AppIcons.userCheck, message: l10n.attPickOne),
              ),
            ),
          ),
      ],
    );
  }
}

class _LiveSheetPanel extends ConsumerStatefulWidget {
  const _LiveSheetPanel({required this.courseId, required this.sheet, required this.offsetMs, required this.lead});
  final String courseId;
  final LiveAttendance sheet;
  final int offsetMs;

  /// Above the sheet, scrolling with it.
  final Widget lead;

  @override
  ConsumerState<_LiveSheetPanel> createState() => _LiveSheetPanelState();
}

class _LiveSheetPanelState extends ConsumerState<_LiveSheetPanel> {
  Object? _error;
  Map<String, int>? _restCounts;

  /// Show-on-student-home setting of this sheet (SDD §22.10); null until read (the live snapshot does not carry it).
  bool? _showOnHome;
  bool _savingShowOnHome = false;

  @override
  void initState() {
    super.initState();
    _loadShowOnHome();
  }

  @override
  void didUpdateWidget(_LiveSheetPanel old) {
    super.didUpdateWidget(old);
    if (old.sheet.id != widget.sheet.id) {
      _showOnHome = null;
      _loadShowOnHome();
    }
  }

  Future<void> _loadShowOnHome() async {
    final id = widget.sheet.id;
    try {
      final sheet = await ref.read(attendanceRepositoryProvider).get(id);
      if (mounted && widget.sheet.id == id) setState(() => _showOnHome = sheet.showOnHome);
    } on Object {
      // The switch just stays hidden; the rest of the panel works without it.
    }
  }

  Future<void> _setShowOnHome(bool v) async {
    final before = _showOnHome;
    setState(() {
      _showOnHome = v;
      _savingShowOnHome = true;
      _error = null;
    });
    try {
      final sheet = await ref.read(attendanceRepositoryProvider).setShowOnHome(widget.sheet.id, v);
      rememberShowOnHome(ref, sheet.showOnHome);
      if (mounted) setState(() => _showOnHome = sheet.showOnHome);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _showOnHome = before;
          _error = e;
        });
      }
    } finally {
      if (mounted) setState(() => _savingShowOnHome = false);
    }
  }

  Future<void> _close() async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.attClose, message: l10n.attCloseConfirm, confirmLabel: l10n.attClose)) return;
    if (!mounted) return;
    // Non-blocking stop: the pending settlement is registered and the sheet flips to closing in
    // the same frame, so `openAttendance` lets go and the console falls back to the history list
    // with its settling row — settlement finishes behind it (or shows settlement failed with a retry).
    unawaited(ref.read(liveProvider(widget.courseId).notifier).stopAttendance(widget.sheet.id, title: widget.sheet.title));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = widget.sheet;
    final counts = s.counts ?? _restCounts ?? const {};
    return RecordsList(
      key: ValueKey('records-${s.id}'),
      courseId: widget.courseId,
      attendanceId: s.id,
      onCounts: (c) => setState(() => _restCounts = c),
      head: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.lead,
          UObjectCard(
            key: const ValueKey('live-sheet'),
            margin: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(s.title.isEmpty ? attModeLabel(l10n, s.mode) : s.title, style: theme.textTheme.titleLarge)),
                    PaperTag(attModeLabel(l10n, s.mode)),
                  ],
                ),
                const SizedBox(height: 8),
                if (s.isOpen)
                  Wrap(
                    spacing: 24,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('${l10n.attClosesIn} ', style: theme.textTheme.bodyMedium),
                          Countdown(endsAt: s.closesAt, offsetMs: widget.offsetMs, style: theme.textTheme.headlineMedium),
                        ],
                      ),
                      Text(l10n.attOnTimeUntil(clockTime(s.onTimeUntil)), style: theme.textTheme.bodyMedium),
                    ],
                  )
                else
                  Text(l10n.attPhaseSettling, key: const ValueKey('settling'), style: theme.textTheme.bodyLarge),
                const SizedBox(height: 12),
                Wrap(
                  key: const ValueKey('live-counts'),
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    StatusCountTag(label: l10n.attOnTime, value: counts['on_time'], color: statusColor(context, 'on_time')),
                    StatusCountTag(label: l10n.attLate, value: counts['late'], color: statusColor(context, 'late')),
                    StatusCountTag(label: l10n.attAbsent, value: counts['absent'], color: theme.colorScheme.outline),
                    StatusCountTag(label: l10n.attLeave, value: counts['leave'], color: theme.colorScheme.tertiary),
                    StatusCountTag(label: l10n.gpsOutOfRange, value: counts['out_of_range'], color: suspiciousColor(context)),
                  ],
                ),
                if (s.isOpen && _showOnHome != null)
                  ShowOnHomeSwitch(value: _showOnHome!, onChanged: _savingShowOnHome ? null : _setShowOnHome),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (s.isOpen)
                      UButton(
                        key: const ValueKey('close-attendance'),
                        onPressed: _close,
                        icon: AppIcons.circleStop,
                        label: Text(l10n.attClose),
                      ),
                    if (s.mode == 'gps')
                      UButton.secondary(
                        key: const ValueKey('live-gps-map'),
                        onPressed: () => context.push('/courses/${widget.courseId}/attendance/${s.id}/map'),
                        icon: AppIcons.map,
                        label: Text(l10n.gpsMap),
                      ),
                    if (s.isOpen && s.codeRequired)
                      UButton.secondary(
                        key: const ValueKey('show-code'),
                        onPressed: () => context.push('/courses/${widget.courseId}/attendance/${s.id}/code'),
                        icon: AppIcons.hash,
                        label: Text(l10n.attShowCode),
                      ),
                    if (s.isOpen && s.codeRequired && ref.watch(projectorWindowAvailableProvider))
                      ProjectorWindowButton(
                        key: const ValueKey('show-code-window'),
                        location: '/courses/${widget.courseId}/attendance/${s.id}/code',
                      ),
                  ],
                ),
                ErrorBanner(error: _error),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
