import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_controller.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'create_attendance_dialog.dart';

/// Opens the dialog that starts a sheet, the same as on the attendance tab; [onLeave] runs once one was made. A sheet marked by
/// hand goes on to its records page; a live one appears at once from the create response.
Future<void> startAttendance(BuildContext context, WidgetRef ref, String courseId, {VoidCallback? onLeave}) async {
  final sheet = await showCreateAttendanceDialog(context, courseId: courseId);
  if (sheet == null || !context.mounted) return;
  final router = GoRouter.of(context);
  final live = ref.read(liveProvider(courseId).notifier);
  onLeave?.call();
  // Manual sheets are marked by hand on their records page; live ones appear at once from the
  // create response (the `attendance.opened` event / snapshot then confirms the counts).
  if (sheet.mode == 'manual') {
    await router.push('/courses/$courseId/attendance/${sheet.id}');
  } else {
    live.recordAttendanceOpened(
      id: sheet.id,
      title: sheet.title,
      mode: sheet.mode,
      openedAt: sheet.openedAt ?? 0,
      onTimeUntil: sheet.onTimeUntil ?? 0,
      closesAt: sheet.closesAt ?? 0,
      codeRequired: sheet.codeRequired,
    );
    unawaited(live.pollOnce());
  }
}

/// Staff, on the live page, while a sheet is open: that it runs, and the way to it.
class AttendanceShortcut extends ConsumerWidget {
  const AttendanceShortcut({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final open = ref.watch(liveProvider(courseId).select((s) => s.openAttendance?.isOpen ?? false));
    if (!open) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: UObjectCard(
        key: const ValueKey('attendance-running'),
        frame: c.brick,
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(AppIcons.userCheck, color: c.brick),
            const SizedBox(width: 12),
            Expanded(
              child: UTextAction(
                text: Text(l10n.liveAttendanceRunning),
                action: UButton.secondary(
                  key: const ValueKey('go-attendance'),
                  onPressed: () => context.go('/courses/$courseId/attendance'),
                  label: Text(l10n.liveGoAttendance),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
