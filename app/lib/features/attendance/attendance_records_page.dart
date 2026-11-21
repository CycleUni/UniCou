import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/widgets/confirm_dialog.dart';
import 'attendance_repository.dart';
import 'records_list.dart';

/// T-ATT-02/05/06: one sheet's records with overrides; works for live and closed sheets.
class AttendanceRecordsPage extends ConsumerStatefulWidget {
  const AttendanceRecordsPage({super.key, required this.courseId, required this.attendanceId});
  final String courseId;
  final String attendanceId;

  @override
  ConsumerState<AttendanceRecordsPage> createState() => _AttendanceRecordsPageState();
}

class _AttendanceRecordsPageState extends ConsumerState<AttendanceRecordsPage> {
  Object? _error;

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(context, title: l10n.attDelete, message: l10n.attDeleteConfirm, confirmLabel: l10n.delete, destructive: true);
    if (!ok) return;
    try {
      await ref.read(attendanceRepositoryProvider).delete(widget.attendanceId);
      if (mounted) context.pop(true);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.attRecords),
        actions: [
          IconButton(
            key: const ValueKey('delete-sheet'),
            tooltip: l10n.attDelete,
            icon: const Icon(Icons.delete_outline),
            onPressed: _delete,
          ),
        ],
      ),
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
