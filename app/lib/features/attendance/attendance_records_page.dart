import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../ai_changes/ai_mark.dart';
import '../deleted/deleted_repository.dart' show DeletedKind;
import '../deleted/deleted_undo.dart';
import 'attendance_repository.dart';
import 'records_list.dart';

/// T-ATT-02/05/06: one sheet's records with overrides; works for live and closed sheets.
class AttendanceRecordsPage extends ConsumerStatefulWidget {
  const AttendanceRecordsPage({
    super.key,
    required this.courseId,
    required this.attendanceId,
    this.mode,
    this.embedded = false,
    this.onDeleted,
  });
  final String courseId;
  final String attendanceId;

  /// The sheet's mode when the opener knows it (`?mode=gps` adds the map review, T-ATT-08).
  final String? mode;

  /// Shown in the right pane of the two-pane console: no back button, and a delete tells [onDeleted] instead of popping.
  final bool embedded;
  final VoidCallback? onDeleted;

  @override
  ConsumerState<AttendanceRecordsPage> createState() => _AttendanceRecordsPageState();
}

class _AttendanceRecordsPageState extends ConsumerState<AttendanceRecordsPage> {
  Object? _error;

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(context, title: l10n.attDelete, message: l10n.attDeleteConfirm, confirmLabel: l10n.delete, destructive: true);
    if (!ok || !mounted) return;
    final notice = DeletedNotice.of(context);
    try {
      await ref.read(attendanceRepositoryProvider).delete(widget.attendanceId);
      notice.show(widget.courseId, DeletedKind.attendance, widget.attendanceId);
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UPage(
      automaticallyImplyLeading: !widget.embedded,
      title: AiMarked(courseId: widget.courseId, target: 'attendance', id: widget.attendanceId, child: Text(l10n.attRecords)),
      actions: [
        if (widget.mode == 'gps')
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
          Expanded(
            child: RecordsList(courseId: widget.courseId, attendanceId: widget.attendanceId),
          ),
        ],
      ),
    );
  }
}
