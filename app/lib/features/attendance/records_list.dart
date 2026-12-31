import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart' show AttendanceChange;
import '../../core/realtime/reload_gate.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../ai_changes/ai_changes_repository.dart' show listenAiUndone;
import '../ai_changes/ai_mark.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider;
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';

/// Every record of one sheet (≤ roster size, so all pages are loaded) with staff overrides
/// (T-ATT-02/05/08). While the sheet is live, `attendance.updated` changes patch rows in place: of the version read and the one
/// heard, the newer counts, in whatever order they arrive.
class RecordsList extends ConsumerStatefulWidget {
  const RecordsList({super.key, required this.courseId, required this.attendanceId, this.onCounts, this.onChanged, this.head, this.about});

  final String courseId;
  final String attendanceId;

  /// Server counts when the list came from the DO (live sheets).
  final ValueChanged<Map<String, int>?>? onCounts;

  /// Something was written here.
  final VoidCallback? onChanged;

  /// The sheet's own card; it scrolls with the rows.
  final Widget? head;

  /// The sheet in one line, under what a toast says about it.
  final String? about;

  @override
  ConsumerState<RecordsList> createState() => RecordsListState();
}

/// What the list is narrowed to. No chip for "on time": that is who nobody looks for.
enum _Filter {
  all,
  absent,
  late,
  leave,
  review;

  bool matches(AttendanceRecord r) => switch (this) {
    all => true,
    review => r.suspicious,
    _ => r.status == name,
  };

  String label(AppLocalizations l10n) => switch (this) {
    all => l10n.attFilterAll,
    review => l10n.attFilterReview,
    _ => attStatusLabel(l10n, name),
  };
}

class RecordsListState extends ConsumerState<RecordsList> {
  List<AttendanceRecord>? _rows;
  Object? _loadError;
  Object? _actionError;
  final _search = TextEditingController();
  _Filter _filter = _Filter.all;
  String? _phase;

  /// From the press to the answer, the question included: a second press does nothing.
  bool _marking = false;

  /// Every read goes through here, so a reason to read that comes up during one is not lost: it is read once more afterwards.
  late final _gate = ReloadGate(_load, steadyGap: const Duration(seconds: 10));

  AttendanceRepository get _repo => ref.read(attendanceRepositoryProvider);

  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void dispose() {
    _gate.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> reload() => _gate.now();

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loadError = null);
    final heard = ref.read(liveProvider(widget.courseId)).lastChange?.serial ?? 0;
    try {
      final rows = <AttendanceRecord>[];
      String? cursor;
      Map<String, int>? counts;
      String? phase;
      do {
        final page = await _repo.records(widget.attendanceId, cursor: cursor);
        rows.addAll(page.items);
        counts ??= page.counts;
        phase ??= page.phase;
        cursor = page.nextCursor;
      } while (cursor != null);
      if (!mounted) return;
      setState(() {
        _rows = _newest(rows, heard);
        _phase = phase;
      });
      widget.onCounts?.call(counts);
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  /// [read] with what is known to be newer: a row changed here meanwhile, and the changes heard. One that names no version is newer
  /// when it was heard after the read began (its serial is past [heard]).
  List<AttendanceRecord> _newest(List<AttendanceRecord> read, int heard) {
    final shown = {for (final r in _rows ?? const <AttendanceRecord>[]) r.userId: r};
    final changes = ref.read(liveProvider(widget.courseId)).attendanceChanges[widget.attendanceId] ?? const {};
    return [
      for (final r in read)
        if ((shown[r.userId]?.rev ?? r.rev) > r.rev)
          shown[r.userId]!
        else if (changes[r.userId] case final c? when c.rev != null || c.serial > heard)
          r.mergeNewer(c.fields)
        else
          r,
    ];
  }

  void _onChanges(Map<String, AttendanceChange>? before, Map<String, AttendanceChange>? now) {
    final rows = _rows;
    // Still loading: the read takes them in when it ends.
    if (rows == null || now == null) return;
    setState(
      () => _rows = [
        for (final r in rows)
          if (now[r.userId] case final c? when !identical(c, before?[r.userId])) r.mergeNewer(c.fields) else r,
      ],
    );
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
      _replace(r.userId, (old) => old.mergeNewer(res));
      if (mounted) widget.onChanged?.call();
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _actionError = e);
      // Someone (or a check-in) changed the row: show the current version.
      if (e is AppError && e.code == 'common.errConflict') await reload();
    }
  }

  /// On time for the absences nobody has touched, with a way back in the toast.
  Future<void> _markRest(int n) async {
    if (_marking) return;
    _marking = true;
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final repo = _repo;
    final atid = widget.attendanceId;
    try {
      final ok = await confirm(
        context,
        title: l10n.attMarkRestTitle,
        message: l10n.attMarkRestConfirm(n),
        confirmLabel: l10n.attMarkRest(n),
      );
      if (!ok || !mounted) return;
      setState(() => _actionError = null);
      final changed = await repo.markRestOnTime(atid);
      if (changed.isEmpty) {
        toast.show(l10n.attMarkRestNone);
      } else {
        var undone = false;
        toast.show(
          l10n.attMarkRestDone(changed.length),
          // Also tells two sheets apart: a toast that says the same as the one on screen is not shown, and its way back would be lost.
          detail: widget.about,
          actionLabel: l10n.attUndo,
          duration: const Duration(seconds: 8),
          onAction: () {
            if (undone) return;
            undone = true;
            unawaited(_undoMark(repo, atid, changed, l10n, toast));
          },
        );
      }
    } on Object catch (e) {
      if (mounted) setState(() => _actionError = e);
    } finally {
      _marking = false;
    }
    if (!mounted) return;
    widget.onChanged?.call();
    await reload();
  }

  /// Works after the page is left too, as the toast stays. After a failure it can be tried again: only rows still as they were marked
  /// go back, so a second time does no harm.
  Future<void> _undoMark(AttendanceRepository repo, String atid, List<MarkedRecord> changed, AppLocalizations l10n, UToaster toast) async {
    try {
      final n = await repo.undoBulk(atid, changed);
      toast.show(n == changed.length ? l10n.attMarkRestUndone(n) : l10n.attMarkRestPartlyUndone(n));
    } on Object catch (e) {
      var again = false;
      toast.showError(
        l10n,
        e,
        actionLabel: l10n.retry,
        onAction: () {
          if (again) return;
          again = true;
          unawaited(_undoMark(repo, atid, changed, l10n, toast));
        },
      );
    }
    if (!mounted) return;
    widget.onChanged?.call();
    await reload();
  }

  Widget _name(AttendanceRecord r) =>
      AiMarked(courseId: widget.courseId, target: 'attendance', id: '${widget.attendanceId}/${r.userId}', child: Text(r.displayName));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // A co-teacher's override, or mine from another screen: read the sheet's rows once.
    listenCourseChanged(ref, widget.courseId, 'attendance', reload, active: () => mounted, onlyId: widget.attendanceId);
    listenAiUndone(ref, widget.courseId, const {'attendance'}, reload);
    final live = liveProvider(widget.courseId);
    ref.listen<Map<String, AttendanceChange>?>(live.select((s) => s.attendanceChanges[widget.attendanceId]), _onChanges);
    // Why a record is to be reviewed is not in the change, and a shared device marks the student before as well.
    ref.listen(live.select((s) => s.attendance[widget.attendanceId]?.counts?['needs_review']), (before, now) {
      if (now != null && now > (before ?? _rows?.where((r) => r.suspicious).length ?? 0)) _gate.poke();
    });
    // What was said while the socket was away, or is polled instead of it, comes without the changed records.
    ref.listen(live.select((s) => s.reconnectRevision), (before, now) {
      if (now != before) reload();
    });
    ref.listen(live.select((s) => s.resyncRevision), (_, _) {
      if (ref.read(live).degraded) _gate.poke();
    });
    // Settled: the stored records are final.
    ref.listen(live.select((s) => s.attendance.containsKey(widget.attendanceId)), (_, there) {
      if (!there) reload();
    });
    return URefresh(
      onRefresh: reload,
      child: UHeadBody(
        head: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?widget.head,
            if (_actionError != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ErrorBanner(error: _actionError),
              ),
            if (_rows?.isNotEmpty ?? false) _tools(l10n, _rows!),
          ],
        ),
        slivers: [_body(l10n)],
      ),
    );
  }

  /// Search and filters; they scroll with the rows.
  Widget _tools(AppLocalizations l10n, List<AttendanceRecord> rows) {
    // While students can check in a mark of the teacher's would take the place of their own.
    final rest = _phase == 'closed' && !ref.watch(courseArchivedProvider(widget.courseId))
        ? rows.where((r) => r.untouchedAbsence).length
        : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _filters(l10n, rows),
        if (rest > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: UButton.secondary(
              key: const ValueKey('mark-rest'),
              onPressed: () => _markRest(rest),
              icon: AppIcons.checkCheck,
              label: Text(l10n.attMarkRest(rest)),
            ),
          ),
      ],
    );
  }

  Widget _filters(AppLocalizations l10n, List<AttendanceRecord> rows) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    child: LayoutBuilder(
      builder: (context, box) => Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: box.maxWidth < 600 ? box.maxWidth : 320,
            child: UTextField(
              key: const ValueKey('records-search'),
              controller: _search,
              onChanged: (_) => setState(() {}),
              prefixIcon: AppIcons.search,
              hint: l10n.attRecordsSearchHint,
            ),
          ),
          for (final f in _Filter.values)
            UChip(
              key: ValueKey('records-filter-${f.name}'),
              label: '${f.label(l10n)} ${rows.where(f.matches).length}',
              selected: _filter == f,
              // Pressing the chosen one again shows everybody.
              onSelected: (on) => setState(() => _filter = on ? f : _Filter.all),
            ),
        ],
      ),
    ),
  );

  List<AttendanceRecord> _shown(List<AttendanceRecord> rows) {
    final q = _search.text.trim().toLowerCase();
    return [
      for (final r in rows)
        if (_filter.matches(r) &&
            (q.isEmpty || r.displayName.toLowerCase().contains(q) || (r.studentNo?.toLowerCase().contains(q) ?? false)))
          r,
    ];
  }

  Widget _body(AppLocalizations l10n) {
    final all = _rows;
    if (all == null) {
      return UFillSliver(
        child: _loadError != null
            ? ErrorView(error: _loadError!, onRetry: reload, describe: ErrorCodeMapper.describe)
            : const SkeletonList(count: 6, itemHeight: 56, ruled: true),
      );
    }
    if (all.isEmpty) {
      // D22: an empty sheet means an empty roster; the next step is the roster page, not this sheet.
      return UFillSliver(
        child: EmptyView(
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
        ),
      );
    }
    final rows = _shown(all);
    if (rows.isEmpty) {
      return UFillSliver(
        child: EmptyView(
          key: const ValueKey('records-no-match'),
          icon: AppIcons.searchX,
          kind: EmptyKind.notFound,
          message: l10n.attRecordsNoMatch,
          action: UButton.secondary(
            key: const ValueKey('records-clear-filters'),
            onPressed: () => setState(() {
              _search.clear();
              _filter = _Filter.all;
            }),
            label: Text(l10n.emptyClearFilters),
          ),
        ),
      );
    }
    return SliverPadding(
      key: const ValueKey('records'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      sliver: SliverList.builder(
        itemCount: rows.length,
        itemBuilder: (context, i) {
          final r = rows[i];
          final subtitle = Text(
            [
              if (r.studentNo != null) r.studentNo!,
              if (r.checkedInAt != null) clockTime(r.checkedInAt!),
              if (r.leaveType != null) r.leaveType!,
              ..._remarks(l10n, r),
            ].join(' · '),
            style: r.suspicious ? Theme.of(context).textTheme.bodyMedium?.copyWith(color: suspiciousColor(context)) : null,
          );
          final trailing = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (r.suspicious) ...[Icon(AppIcons.circleAlert, size: 18, color: suspiciousColor(context)), const SizedBox(width: 8)],
              PaperTag(attStatusLabel(l10n, r.status), variant: statusTagVariant(r.status)),
            ],
          );
          return PageColumn.inset(
            width: PageWidth.list,
            child: UListRow(
              key: ValueKey('record-${r.userId}'),
              first: i == 0,
              leading: SeatNo(r.seatNo),
              title: _name(r),
              subtitle: subtitle,
              trailing: trailing,
              onTap: () => _override(r),
            ),
          );
        },
      ),
    );
  }
}

List<String> _remarks(AppLocalizations l10n, AttendanceRecord r) =>
    reviewTexts(l10n, gpsFlag: r.gpsFlag, reasons: r.reviewReasons, distanceM: r.distanceM);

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
      // Large text and the reasons to review need more than a small phone has.
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(r.displayName, style: Theme.of(context).textTheme.titleMedium),
            if (r.suspicious) ...[
              const SizedBox(height: 4),
              Text(
                _remarks(l10n, r).join(' · '),
                key: const ValueKey('review-reasons'),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: suspiciousColor(context)),
              ),
              Text(l10n.attReviewNote, style: Theme.of(context).textTheme.bodySmall),
            ],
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
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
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
                UFieldLabelRoom(
                  label: l10n.attLeaveType,
                  child: UButton.secondary(
                    key: const ValueKey('set-leave'),
                    onPressed: () =>
                        Navigator.of(context)
                            .pop(_Override(status: 'leave', leaveType: _leaveType.text.trim().isEmpty ? null : _leaveType.text.trim())),
                    label: Text(l10n.attLeave),
                  ),
                ),
              ],
            ),
            if (r.suspicious) ...[
              const SizedBox(height: 8),
              UButton.secondary(
                key: const ValueKey('confirm-gps'),
                icon: r.gpsFlag == 'none' ? AppIcons.circleCheck : AppIcons.mapPinCheck,
                label: Text(reviewConfirmLabel(l10n, r.reviewReasons)),
                onPressed: () => Navigator.of(context).pop(const _Override(confirmGps: true)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
