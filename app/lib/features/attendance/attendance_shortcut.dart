import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_controller.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider;
import 'create_attendance_dialog.dart';

/// Staff, on the live console: a way across to attendance without leaving the class flow. While a sheet is
/// open: a banner with "go to attendance"; otherwise one quiet "start attendance" that opens the same dialog
/// as the attendance tab (hidden in an archived course, which cannot open sheets).
class AttendanceShortcut extends ConsumerWidget {
  const AttendanceShortcut({super.key, required this.courseId});
  final String courseId;

  Future<void> _start(BuildContext context, WidgetRef ref) async {
    final sheet = await showCreateAttendanceDialog(context, courseId: courseId);
    if (sheet == null || !context.mounted) return;
    // Manual sheets are marked by hand on their records page; live ones appear via `attendance.opened`.
    if (sheet.mode == 'manual') {
      await context.push('/courses/$courseId/attendance/${sheet.id}');
    } else {
      await ref.read(liveProvider(courseId).notifier).pollOnce();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final open = ref.watch(liveProvider(courseId).select((s) => s.openAttendance?.isOpen ?? false));
    if (open) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: DecoratedBox(
          key: const ValueKey('attendance-running'),
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(color: c.brick, width: context.ruleWidth),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: [
                Icon(AppIcons.userCheck, color: c.brick),
                const SizedBox(width: 12),
                Expanded(child: Text(l10n.liveAttendanceRunning)),
                const SizedBox(width: 8),
                UButton.secondary(
                  key: const ValueKey('go-attendance'),
                  onPressed: () => context.go('/courses/$courseId/attendance'),
                  label: Text(l10n.liveGoAttendance),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (ref.watch(courseArchivedProvider(courseId))) return const SizedBox.shrink();
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: UButton.quiet(
          key: const ValueKey('live-start-attendance'),
          onPressed: () => _start(context, ref),
          icon: AppIcons.userCheck,
          label: Text(l10n.attStart),
        ),
      ),
    );
  }
}
