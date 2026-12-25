import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../ai_changes/ai_changes_repository.dart' show listenAiUndone;
import '../ai_changes/ai_mark.dart';
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';

/// Every record of one sheet (≤ roster size, so all pages are loaded) with staff overrides
/// (T-ATT-02/05/08). While the sheet is live, `attendance.updated` changes patch rows in place.
class RecordsList extends ConsumerStatefulWidget {
  const RecordsList({super.key, required this.courseId, required this.attendanceId, this.onCounts, this.maxWidth = 720});

  final String courseId;
  final String attendanceId;

  /// Server counts when the list came from the DO (live sheets).
  final ValueChanged<Map<String, int>?>? onCounts;

  /// Widest a row gets, centred: on a wide window a name and its status stay close enough to read as one line.
  final double maxWidth;

  @override
  ConsumerState<RecordsList> createState() => RecordsListState();
}

class RecordsListState extends ConsumerState<RecordsList> {
  List<AttendanceRecord>? _rows;
  Object? _loadError;
  Object? _actionError;
  bool _loading = false;

  AttendanceRepository get _repo => ref.read(attendanceRepositoryProvider);

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final rows = <AttendanceRecord>[];
      String? cursor;
      Map<String, int>? counts;
      do {
        final page = await _repo.records(widget.attendanceId, cursor: cursor);
        rows.addAll(page.items);
        counts ??= page.counts;
        cursor = page.nextCursor;
      } while (cursor != null);
      if (!mounted) return;
      setState(() => _rows = rows);
      widget.onCounts?.call(counts);
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _replace(String uid, AttendanceRecord Function(AttendanceRecord) f) {
    final rows = _rows;
    if (rows == null) return;
    setState(() => _rows = [for (final r in rows) r.userId == uid ? f(r) : r]);
  }

  Future<void> _override(AttendanceRecord r) async {
    final choice = await showUSheet<_Override>(
      context: context,
      builder: (_) => _OverrideSheet(record: r),
    );
    if (choice == null || !mounted) return;
    setState(() => _actionError = null);
    try {
      final res = await _repo.patchRecord(
        widget.attendanceId,
        r.userId,
        rev: r.rev,
        status: choice.status,
        leaveType: choice.leaveType,
        confirmGps: choice.confirmGps,
      );
      _replace(r.userId, (old) => old.merge(res));
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _actionError = e);
      // Someone (or a check-in) changed the row: show the current version.
      if (e is AppError && e.code == 'common.errConflict') await reload();
    }
  }

  Widget _name(AttendanceRecord r, {TextStyle? style}) => AiMarked(
    courseId: widget.courseId,
    target: 'attendance',
    id: '${widget.attendanceId}/${r.userId}',
    child: Text(r.displayName, style: style),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // A co-teacher's override, or mine from another screen: read the sheet's rows once.
    listenCourseChanged(ref, widget.courseId, 'attendance', reload, active: () => mounted, onlyId: widget.attendanceId);
    listenAiUndone(ref, widget.courseId, const {'attendance'}, reload);
    ref.listen(liveProvider(widget.courseId).select((s) => s.lastChange), (_, c) {
      if (c != null && c.attendanceId == widget.attendanceId) {
        // The change carries no rev: fetch it lazily (a stale rev just reloads on 409).
        _replace(c.userId, (old) => old.merge({'status': c.status, 'gps_flag': c.gpsFlag}));
      }
    });
    final rows = _rows;
    if (rows == null) {
      if (_loadError != null) return ErrorView(error: _loadError!, onRetry: reload, describe: ErrorCodeMapper.describe);
      return const SkeletonList(count: 6, itemHeight: 56);
    }
    if (rows.isEmpty) {
      // D22: an empty sheet means an empty roster; the next step is the roster page, not this sheet.
      return EmptyView(
        key: const ValueKey('records-empty'),
        icon: AppIcons.userPlus,
        message: l10n.rosterEmpty,
        hint: l10n.emptyRosterHint,
        action: UButton(
          key: const ValueKey('records-empty-roster'),
          onPressed: () => context.go('/courses/${widget.courseId}/roster'),
          icon: AppIcons.users,
          label: Text(l10n.emptyGoRoster),
        ),
      );
    }
    return Column(
      children: [
        if (_actionError != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ErrorBanner(error: _actionError),
          ),
        Expanded(
          child: URefresh(
            onRefresh: reload,
            child: ListView.builder(
              key: const ValueKey('records'),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              itemCount: rows.length,
              itemBuilder: (context, i) {
                final r = rows[i];
                final flag = gpsFlagLabel(l10n, r.gpsFlag);
                final subtitle = Text(
                  [
                    if (r.studentNo != null) r.studentNo!,
                    if (r.checkedInAt != null) clockTime(r.checkedInAt!),
                    if (r.leaveType != null) r.leaveType!,
                    if (flag != null) r.distanceM == null ? flag : '$flag (${r.distanceM} m)',
                  ].join(' · '),
                  style: r.suspicious ? Theme.of(context).textTheme.bodyMedium?.copyWith(color: suspiciousColor(context)) : null,
                );
                final trailing = PaperTag(attStatusLabel(l10n, r.status), variant: statusTagVariant(r.status));
                // Suspicious GPS rows keep a caution frame on the object card (a tint before).
                final Widget row = r.suspicious
                    ? UObjectCard(
                        onTap: () => _override(r),
                        frame: suspiciousColor(context),
                        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                        child: Row(
                          children: [
                            SeatNo(r.seatNo),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _name(r, style: Theme.of(context).textTheme.bodyLarge),
                                  Padding(padding: const EdgeInsets.only(top: 2), child: subtitle),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            trailing,
                          ],
                        ),
                      )
                    : UObjectRow(
                        leading: SeatNo(r.seatNo),
                        title: _name(r),
                        subtitle: subtitle,
                        trailing: trailing,
                        onTap: () => _override(r),
                      );
                return Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: widget.maxWidth),
                    child: Padding(
                      key: ValueKey('record-${r.userId}'),
                      padding: EdgeInsets.only(top: i == 0 ? 0 : 12),
                      child: row,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _Override {
  const _Override({this.status, this.leaveType, this.confirmGps = false});
  final String? status;
  final String? leaveType;
  final bool confirmGps;
}

class _OverrideSheet extends StatefulWidget {
  const _OverrideSheet({required this.record});
  final AttendanceRecord record;

  @override
  State<_OverrideSheet> createState() => _OverrideSheetState();
}

class _OverrideSheetState extends State<_OverrideSheet> {
  final _leaveType = TextEditingController();

  @override
  void dispose() {
    _leaveType.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final r = widget.record;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(r.displayName, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in const ['on_time', 'late', 'absent'])
                  UChip(
                    key: ValueKey('set-$s'),
                    label: attStatusLabel(l10n, s),
                    selected: r.status == s,
                    onSelected: (_) => Navigator.of(context).pop(_Override(status: s)),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: UTextField(
                    key: const ValueKey('leave-type'),
                    controller: _leaveType,
                    maxLength: 30,
                    label: l10n.attLeaveType,
                    helper: l10n.optional,
                  ),
                ),
                const SizedBox(width: 8),
                UButton.secondary(
                  key: const ValueKey('set-leave'),
                  onPressed: () =>
                      Navigator.of(context)
                          .pop(_Override(status: 'leave', leaveType: _leaveType.text.trim().isEmpty ? null : _leaveType.text.trim())),
                  label: Text(l10n.attLeave),
                ),
              ],
            ),
            if (r.suspicious) ...[
              const SizedBox(height: 8),
              UButton.secondary(
                key: const ValueKey('confirm-gps'),
                icon: AppIcons.mapPinCheck,
                label: Text(l10n.gpsConfirmAction),
                onPressed: () => Navigator.of(context).pop(const _Override(confirmGps: true)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
