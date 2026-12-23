import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/capabilities.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'seb_repository.dart';

/// What [SebGate] learned about the exam's protection, for the exam page below it to show.
class ExamProtectionScope extends InheritedWidget {
  const ExamProtectionScope({super.key, required this.status, required super.child});
  final SebStatus? status;

  static SebStatus? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ExamProtectionScope>()?.status;

  @override
  bool updateShouldNotify(ExamProtectionScope old) => old.status != status;
}

/// What the exam monitor records on this device (SDD §22.28 / §22.68), as the notice before the paper and the protection
/// dialog list it: the Web's clipboard, blurred window and (when the exam asks for it) full screen, the App's split screen,
/// screenshots and recording, the desktop apps' blurred window.
List<String> examMonitorLines(AppLocalizations l10n, {required bool fullscreen, bool? web}) {
  final onWeb = web ?? kIsWeb;
  final onDesktop = !onWeb && PlatformCapabilities.current().isDesktop;
  return [
    l10n.examMonitorGateLeave,
    l10n.examMonitorGateDevices,
    l10n.examMonitorGateDeviceType,
    if (onWeb) ...[l10n.examMonitorGateClipboard, l10n.examMonitorGateBlur, if (fullscreen) l10n.examMonitorGateFullscreen],
    if (onDesktop) l10n.examMonitorGateDesktop else if (!onWeb) l10n.examMonitorGateApp,
    l10n.examMonitorGatePicker,
  ];
}

/// One quiet line on the exam page, "Exam protection: Standard", and a help button that explains what is recorded. Nothing when
/// the exam has no protection on.
class ExamProtectionRow extends StatelessWidget {
  const ExamProtectionRow({super.key, required this.monitorOn, this.fullscreen = false});

  /// The exam's own monitor (the Standard level, SDD §22.28).
  final bool monitorOn;

  /// The monitor asks for full screen on the Web.
  final bool fullscreen;

  @override
  Widget build(BuildContext context) {
    final s = ExamProtectionScope.of(context);
    final full = s != null && s.required && s.satisfied;
    if (!full && !monitorOn) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Row(
      key: const ValueKey('exam-protection'),
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(AppIcons.shieldCheck, size: 16, color: muted),
        const SizedBox(width: 6),
        Text(
          l10n.examProtectionLabel(full ? l10n.secLevelFull : l10n.secLevelStandard),
          style: theme.textTheme.bodyMedium?.copyWith(color: muted),
        ),
        UIconButton(
          key: const ValueKey('exam-protection-help'),
          icon: AppIcons.circleQuestionMark,
          size: 16,
          compact: true,
          color: muted,
          tooltip: l10n.examProtectionHelp,
          onPressed: () => showUDialog<void>(
            context: context,
            builder: (ctx) => _ProtectionDialog(full: full, monitorOn: monitorOn, fullscreen: fullscreen),
          ),
        ),
      ],
    );
  }
}

class _ProtectionDialog extends StatelessWidget {
  const _ProtectionDialog({required this.full, required this.monitorOn, required this.fullscreen});
  final bool full;
  final bool monitorOn;
  final bool fullscreen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final records = monitorOn ? examMonitorLines(l10n, fullscreen: fullscreen) : const <String>[];
    return UDialog(
      key: const ValueKey('exam-protection-dialog'),
      title: Text(l10n.examProtectionLabel(full ? l10n.secLevelFull : l10n.secLevelStandard)),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          if (full) Text(l10n.examProtectionFull),
          if (records.isNotEmpty) ...[
            Text(l10n.examProtectionRecords),
            for (final r in records) Text('・$r'),
            Text(l10n.examMonitorGateNoAction),
          ],
        ],
      ),
      actions: [UButton(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.examProtectionOk))],
    );
  }
}
