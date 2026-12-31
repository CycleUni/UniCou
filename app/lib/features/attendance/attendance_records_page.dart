import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/reload_gate.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../ai_changes/ai_mark.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider, courseZoneProvider;
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';
import 'records_list.dart';
import 'sheet_opened.dart';

/// Starting a scheduled sheet earlier than this before its time asks first: it is probably the wrong one of the list.
const earlyStart = Duration(minutes: 30);

/// T-ATT-02/05/06/09: one sheet. Its records with overrides once it has opened (live or closed); before that when it opens and the
/// button that starts it; a cancelled one says that it never opened.
class AttendanceRecordsPage extends ConsumerStatefulWidget {
  const AttendanceRecordsPage({
    super.key,
    required this.courseId,
    required this.attendanceId,
    this.sheet,
    this.mode,
    this.embedded = false,
    this.onDeleted,
    this.onOpened,
    this.onChanged,
  });
  final String courseId;
  final String attendanceId;

  /// The sheet as the opener's list has it: shown at once, and read again.
  final AttendanceSheet? sheet;

  /// The sheet's mode when the opener knows it (`?mode=gps` adds the map review, T-ATT-08).
  final String? mode;

  /// Shown in the right pane of the two-pane console: no back button, and a delete or a start tells [onDeleted] / [onOpened]
  /// instead of leaving the page.
  final bool embedded;
  final VoidCallback? onDeleted;
  final ValueChanged<AttendanceSheet>? onOpened;

  /// A record was corrected here.
  final VoidCallback? onChanged;

  @override
  ConsumerState<AttendanceRecordsPage> createState() => _AttendanceRecordsPageState();
}

class _AttendanceRecordsPageState extends ConsumerState<AttendanceRecordsPage> {
  late AttendanceSheet? _sheet = widget.sheet;
  Object? _loadError;
  Object? _error;

  /// From the press (the question before an early start included) to the answer: a second press does nothing.
  bool _starting = false;

  /// The request itself is running.
  bool _opening = false;
  late final _gate = ReloadGate(_load);

  /// Not opened (yet): the only states in which a hint can change what this page shows of the sheet itself.
  bool get _unopened => const {'scheduled', 'cancelled'}.contains(_sheet?.status);

  @override
  void initState() {
    super.initState();
    _gate.now();
  }

  @override
  void dispose() {
    _gate.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loadError = null);
    try {
      final sheet = await ref.read(attendanceRepositoryProvider).get(widget.attendanceId);
      if (mounted) setState(() => _sheet = sheet);
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(context, title: l10n.attDelete, message: l10n.attDeleteConfirm, confirmLabel: l10n.delete, destructive: true);
    if (!ok) return;
    try {
      await ref.read(attendanceRepositoryProvider).delete(widget.attendanceId);
      if (!mounted) return;
      if (widget.embedded) {
        widget.onDeleted?.call();
      } else {
        context.pop(true);
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _start(AttendanceSheet sheet) async {
    if (_starting) return;
    _starting = true;
    try {
      if (!await _mayStart(sheet) || !mounted) return;
      setState(() {
        _opening = true;
        _error = null;
      });
      final opened = await ref.read(attendanceRepositoryProvider).open(sheet.id);
      if (!mounted) return;
      recordSheetOpened(ref, widget.courseId, opened);
      if (widget.embedded) {
        widget.onOpened?.call(opened);
      } else {
        context.go('/courses/${widget.courseId}/attendance');
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
      // It was started, cancelled or closed meanwhile: show what it is now.
      if (e is AppError && const {'attendance.errNotOpenable', 'attendance.errClosed'}.contains(e.code)) await _gate.now();
    } finally {
      _starting = false;
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<bool> _mayStart(AttendanceSheet sheet) async {
    final due = sheet.scheduledOpenAt;
    final now = ref.read(liveProvider(widget.courseId)).serverNow(ref.read(clockProvider)());
    if (due == null || due - now <= earlyStart.inMilliseconds) return true;
    final l10n = AppLocalizations.of(context);
    return confirm(
      context,
      title: l10n.attStartEarlyTitle,
      message: l10n.attStartEarlyConfirm(ref.read(courseZoneProvider(widget.courseId)).text(l10n, due)),
      confirmLabel: l10n.attStartNow,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    listenCourseChanged(
      ref,
      widget.courseId,
      'attendance',
      () {
        if (_sheet == null || _unopened) _gate.now();
      },
      active: () => mounted,
      onlyId: widget.attendanceId,
    );
    // Opened by the schedule or by another teacher while this page waits.
    ref.listen(liveProvider(widget.courseId).select((s) => s.attendance[widget.attendanceId]?.phase), (_, phase) {
      if (phase != null && _unopened && !_starting) _gate.now();
    });
    final sheet = _sheet;
    return UPage(
      automaticallyImplyLeading: !widget.embedded,
      documentTitle: sheet == null ? l10n.attRecords : _nameOf(l10n, sheet),
      title: AiMarked(courseId: widget.courseId, target: 'attendance', id: widget.attendanceId, child: Text(l10n.attRecords)),
      actions: [
        if (!_unopened && (widget.mode == 'gps' || sheet?.mode == 'gps'))
          UIconButton(
            key: const ValueKey('gps-map'),
            tooltip: l10n.gpsMap,
            icon: AppIcons.map,
            onPressed: () => context.push('/courses/${widget.courseId}/attendance/${widget.attendanceId}/map'),
          ),
        UIconButton(key: const ValueKey('delete-sheet'), tooltip: l10n.attDelete, icon: AppIcons.trash2, onPressed: _delete),
      ],
      body: Column(
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: ErrorBanner(error: _error),
            ),
          Expanded(child: _body(l10n, sheet)),
        ],
      ),
    );
  }

  Widget _body(AppLocalizations l10n, AttendanceSheet? sheet) {
    if (sheet == null) {
      return _loadError != null
          ? ErrorView(error: _loadError!, onRetry: _gate.now, describe: ErrorCodeMapper.describe)
          : const SkeletonList(count: 6, itemHeight: 56, ruled: true);
    }
    final head = _SheetHead(courseId: widget.courseId, sheet: sheet);
    if (!_unopened) {
      return RecordsList(
        courseId: widget.courseId,
        attendanceId: widget.attendanceId,
        onChanged: widget.onChanged,
        head: head,
        about: _aboutOf(l10n, sheet),
      );
    }
    return URefresh(
      onRefresh: _gate.now,
      child: UHeadBody(
        head: head,
        slivers: [if (sheet.status == 'cancelled') _cancelled(l10n, sheet) else SliverToBoxAdapter(child: _scheduled(l10n, sheet))],
      ),
    );
  }

  /// The sheet in one line, for a message that may still be there on another page.
  String _aboutOf(AppLocalizations l10n, AttendanceSheet s) {
    final name = _nameOf(l10n, s);
    final at = ref.watch(courseZoneProvider(widget.courseId)).text(l10n, s.openedAt ?? s.createdAt);
    return at == name ? name : '$name · $at';
  }

  Widget _cancelled(AppLocalizations l10n, AttendanceSheet sheet) => UFillSliver(
    child: EmptyView(
      key: const ValueKey('sheet-cancelled'),
      icon: AppIcons.calendarX,
      kind: EmptyKind.ended,
      message: l10n.attCancelledNeverOpened,
      hint: sheet.scheduledOpenAt == null
          ? null
          : l10n.attCancelledWas(ref.watch(courseZoneProvider(widget.courseId)).text(l10n, sheet.scheduledOpenAt!)),
    ),
  );

  Widget _scheduled(AppLocalizations l10n, AttendanceSheet sheet) {
    final text = Theme.of(context).textTheme;
    final archived = ref.watch(courseArchivedProvider(widget.courseId));
    return UObjectCard(
      key: const ValueKey('sheet-scheduled'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            sheet.scheduledOpenAt == null
                ? l10n.attNotOpenedYet
                : l10n.attScheduledFor(ref.watch(courseZoneProvider(widget.courseId)).text(l10n, sheet.scheduledOpenAt!)),
            style: text.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(l10n.attScheduleWindow(sheet.onTimeMin, sheet.lateMin), style: text.bodyMedium),
          if (sheet.mode == 'gps' && sheet.scheduleId != null) Text(l10n.attScheduledGpsHint, style: text.bodyMedium),
          if (!archived) ...[
            if (sheet.scheduledOpenAt != null) Text(l10n.attScheduledHint, style: text.bodyMedium),
            const SizedBox(height: 16),
            UWidePrimary(
              child: UButton(
                key: const ValueKey('start-scheduled'),
                onPressed: () => _start(sheet),
                busy: _opening,
                icon: AppIcons.userCheck,
                label: Text(l10n.attStartNow),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _nameOf(AppLocalizations l10n, AttendanceSheet s) => s.title.isEmpty ? attModeLabel(l10n, s.mode) : s.title;

/// Which sheet the page is about: its name, when it opened (or was to) and how attendance is taken.
class _SheetHead extends ConsumerWidget {
  const _SheetHead({required this.courseId, required this.sheet});
  final String courseId;
  final AttendanceSheet sheet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final at = ref.watch(courseZoneProvider(courseId)).text(l10n, sheet.openedAt ?? sheet.scheduledOpenAt ?? sheet.createdAt);
    final name = _nameOf(l10n, sheet);
    return Padding(
      key: const ValueKey('sheet-head'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(header: true, child: Text(name, style: text.titleLarge)),
          // A sheet called by its time, or by its mode, says that once.
          Text([if (at != name) at, if (sheet.title.isNotEmpty) attModeLabel(l10n, sheet.mode)].join(' · '), style: text.bodyMedium),
        ],
      ),
    );
  }
}
