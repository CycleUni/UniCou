import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_controller.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/countdown.dart';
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

/// Staff, on the live page, while a sheet is open: the time left, who has checked in, and the ways to the code and the sheet.
class AttendanceRunningCard extends ConsumerWidget {
  const AttendanceRunningCard({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final (sheet, offsetMs) = ref.watch(liveProvider(courseId).select((s) => (s.openAttendance, s.offsetMs)));
    if (sheet == null) return const SizedBox.shrink();
    final counts = sheet.counts;
    final roster = counts?['roster'] ?? 0;
    final arrived = (counts?['on_time'] ?? 0) + (counts?['late'] ?? 0);
    final figures = text.titleMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: UObjectCard(
        key: const ValueKey('attendance-running'),
        frame: c.brick,
        padding: const EdgeInsets.all(12),
        // One line where it fits; the buttons go under the figures on a phone.
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 8,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 4,
              children: [
                Icon(AppIcons.userCheck, color: c.brick),
                Text(l10n.liveAttendanceRunning),
                // A sheet marked by hand has no end.
                if (sheet.closesAt > 0) Countdown(endsAt: sheet.closesAt, offsetMs: offsetMs, style: figures),
                if (roster > 0)
                  Text(l10n.classCheckedIn(arrived, roster), semanticsLabel: l10n.classCheckedInSemantics(arrived, roster), style: figures),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (sheet.codeRequired)
                  UButton.secondary(
                    key: const ValueKey('running-show-code'),
                    onPressed: () => context.push('/courses/$courseId/attendance/${sheet.id}/code'),
                    label: Text(l10n.attShowCode),
                  ),
                UButton.secondary(
                  key: const ValueKey('go-attendance'),
                  onPressed: () => context.go('/courses/$courseId/attendance'),
                  label: Text(l10n.liveGoAttendance),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
