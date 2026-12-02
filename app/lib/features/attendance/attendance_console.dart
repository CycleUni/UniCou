import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../../core/layout/list_detail.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paging/paged.dart';
import '../../shared/paper/paper.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/empty_view.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider;
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_records_page.dart';
import 'attendance_repository.dart';
import 'create_attendance_dialog.dart';
import 'live_banner.dart';
import 'records_list.dart';
import 'show_on_home_switch.dart';

/// T-ATT-02～08 staff console: the live sheet (countdown, counts, live roster, close, code) or, when none
/// is open, "start attendance" plus the history of sheets.
class AttendanceConsole extends ConsumerStatefulWidget {
  const AttendanceConsole({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<AttendanceConsole> createState() => _AttendanceConsoleState();
}

class _AttendanceConsoleState extends ConsumerState<AttendanceConsole> {
  late final PagedController<AttendanceSheet> _history = PagedController(
    (cursor) => ref.read(attendanceRepositoryProvider).list(widget.courseId, cursor: cursor),
  );

  /// Wide windows: the sheet whose records show in the right pane.
  String? _selectedId;
  String? _selectedMode;

  void _openSheet(AttendanceSheet s) {
    if (WindowSize.of(context).showsTwoPanes) {
      setState(() {
        _selectedId = s.id;
        _selectedMode = s.mode;
      });
      return;
    }
    context.push('/courses/${widget.courseId}/attendance/${s.id}${s.mode == 'gps' ? '?mode=gps' : ''}');
  }

  @override
  void initState() {
    super.initState();
    _history.loadMore();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(liveProvider(widget.courseId).notifier).setView('console');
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
    await _history.reload();
    if (!mounted) return;
    // Manual sheets are marked by hand on their records page; live ones appear via `attendance.opened`.
    if (sheet.mode == 'manual') {
      if (WindowSize.of(context).showsTwoPanes) {
        setState(() {
          _selectedId = sheet.id;
          _selectedMode = sheet.mode;
        });
        return;
      }
      await context.push('/courses/${widget.courseId}/attendance/${sheet.id}');
    } else {
      await ref.read(liveProvider(widget.courseId).notifier).pollOnce();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final live = ref.watch(liveProvider(widget.courseId));
    ref.listen(liveProvider(widget.courseId).select((s) => s.settledRevision), (_, _) => _history.reload());
    final current = live.openAttendance;
    // Archived: read-only, nothing new can be opened (the server answers 409 `courses.errArchived`).
    final archived = ref.watch(courseArchivedProvider(widget.courseId));
    final twoPanes = WindowSize.of(context).showsTwoPanes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LiveBanner(state: live),
        if (current != null)
          Expanded(
            child: _LiveSheetPanel(courseId: widget.courseId, sheet: current, offsetMs: live.offsetMs),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!archived)
                  FilledButton.icon(
                    key: const ValueKey('start-attendance'),
                    onPressed: _start,
                    icon: const Icon(Icons.how_to_reg),
                    label: Text(l10n.attStart),
                  ),
                OutlinedButton.icon(
                  key: const ValueKey('attendance-schedules'),
                  onPressed: () async {
                    await context.push('/courses/${widget.courseId}/attendance/schedules');
                    // New or cancelled scheduled sheets show up in the history.
                    if (mounted) await _history.reload();
                  },
                  icon: const Icon(Icons.event_repeat_outlined),
                  label: Text(l10n.attSchedules),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('attendance-summary'),
                  onPressed: () => context.push('/courses/${widget.courseId}/attendance/summary'),
                  icon: const Icon(Icons.table_chart_outlined),
                  label: Text(l10n.attSummary),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListDetail(
              list: PagedListView<AttendanceSheet>(
                controller: _history,
                padding: EdgeInsets.zero,
                empty: EmptyView(key: const ValueKey('attendance-empty'), icon: Icons.how_to_reg_outlined, message: l10n.attNoSheets),
                itemBuilder: (context, s) => ListTile(
                  key: ValueKey('sheet-${s.id}'),
                  selected: twoPanes && s.id == _selectedId,
                  leading: Icon(s.mode == 'gps' ? Icons.location_on_outlined : (s.mode == 'manual' ? Icons.edit_note : Icons.bolt)),
                  title: Text(s.title.isEmpty ? attModeLabel(l10n, s.mode) : s.title),
                  subtitle: Text(
                    [
                      if (s.status == 'scheduled' && s.scheduledOpenAt != null)
                        l10n.attScheduledFor(dateTime(s.scheduledOpenAt!))
                      else
                        dateTime(s.openedAt ?? s.createdAt),
                      attModeLabel(l10n, s.mode),
                      attPhaseLabel(l10n, s.status),
                    ].join(' · '),
                  ),
                  trailing: s.recordCount == null ? null : Text(l10n.attRecordCount(s.recordCount!)),
                  onTap: () => _openSheet(s),
                ),
              ),
              detail: twoPanes && _selectedId != null
                  ? AttendanceRecordsPage(
                      key: ValueKey('records-pane-$_selectedId'),
                      courseId: widget.courseId,
                      attendanceId: _selectedId!,
                      mode: _selectedMode,
                      embedded: true,
                      onDeleted: () {
                        setState(() => _selectedId = null);
                        _history.reload();
                      },
                    )
                  : null,
              placeholder: EmptyView(icon: Icons.how_to_reg_outlined, message: l10n.attPickOne),
            ),
          ),
        ],
      ],
    );
  }
}

class _LiveSheetPanel extends ConsumerStatefulWidget {
  const _LiveSheetPanel({required this.courseId, required this.sheet, required this.offsetMs});
  final String courseId;
  final LiveAttendance sheet;
  final int offsetMs;

  @override
  ConsumerState<_LiveSheetPanel> createState() => _LiveSheetPanelState();
}

class _LiveSheetPanelState extends ConsumerState<_LiveSheetPanel> {
  bool _closing = false;
  Object? _error;
  Map<String, int>? _restCounts;

  /// 「顯示在學生首頁」 of this sheet (SDD §22.10); null until read (the live snapshot does not carry it).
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
    setState(() {
      _closing = true;
      _error = null;
    });
    try {
      await ref.read(attendanceRepositoryProvider).close(widget.sheet.id);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _closing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = widget.sheet;
    final counts = s.counts ?? _restCounts ?? const {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          key: const ValueKey('live-sheet'),
          margin: const EdgeInsets.all(16),
          child: Padding(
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
                      Row(
                        mainAxisSize: MainAxisSize.min,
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
                    _CountChip(label: l10n.attOnTime, value: counts['on_time'], color: statusColor(context, 'on_time')),
                    _CountChip(label: l10n.attLate, value: counts['late'], color: statusColor(context, 'late')),
                    _CountChip(label: l10n.attAbsent, value: counts['absent'], color: theme.colorScheme.outline),
                    _CountChip(label: l10n.attLeave, value: counts['leave'], color: theme.colorScheme.tertiary),
                    _CountChip(label: l10n.gpsOutOfRange, value: counts['out_of_range'], color: suspiciousColor(context)),
                  ],
                ),
                if (s.isOpen && _showOnHome != null)
                  ShowOnHomeSwitch(value: _showOnHome!, onChanged: _savingShowOnHome ? null : _setShowOnHome),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    if (s.isOpen)
                      FilledButton.icon(
                        key: const ValueKey('close-attendance'),
                        onPressed: _closing ? null : _close,
                        icon: const Icon(Icons.stop_circle_outlined),
                        label: Text(l10n.attClose),
                      ),
                    if (s.mode == 'gps')
                      OutlinedButton.icon(
                        key: const ValueKey('live-gps-map'),
                        onPressed: () => context.push('/courses/${widget.courseId}/attendance/${s.id}/map'),
                        icon: const Icon(Icons.map_outlined),
                        label: Text(l10n.gpsMap),
                      ),
                    if (s.isOpen && s.codeRequired)
                      OutlinedButton.icon(
                        key: const ValueKey('show-code'),
                        onPressed: () => context.push('/courses/${widget.courseId}/attendance/${s.id}/code'),
                        icon: const Icon(Icons.pin_outlined),
                        label: Text(l10n.attShowCode),
                      ),
                  ],
                ),
                ErrorBanner(error: _error),
              ],
            ),
          ),
        ),
        Expanded(
          child: RecordsList(
            key: ValueKey('records-${s.id}'),
            courseId: widget.courseId,
            attendanceId: s.id,
            onCounts: (c) => setState(() => _restCounts = c),
          ),
        ),
      ],
    );
  }
}

class _CountChip extends StatelessWidget {
  const _CountChip({required this.label, required this.value, required this.color});
  final String label;
  final int? value;
  final Color color;

  @override
  Widget build(BuildContext context) => Chip(
    avatar: CircleAvatar(backgroundColor: color, radius: 6),
    label: Text('$label ${value ?? '–'}'),
  );
}
