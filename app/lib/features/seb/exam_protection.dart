import 'package:material_ui/material_ui.dart';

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

/// One quiet line on the exam page, 「考試防護：標準」, and a help button that explains what is recorded. Nothing when
/// the exam has no protection on.
class ExamProtectionRow extends StatelessWidget {
  const ExamProtectionRow({super.key, required this.monitorOn});

  /// The exam's own monitor (leaving the page, more than one device, device type).
  final bool monitorOn;

  @override
  Widget build(BuildContext context) {
    final s = ExamProtectionScope.of(context);
    final full = s != null && s.required && s.satisfied;
    final browser = s?.browser.enabled == true ? s!.browser : null;
    if (!full && !monitorOn && browser == null) return const SizedBox.shrink();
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
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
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
            builder: (ctx) => _ProtectionDialog(full: full, monitorOn: monitorOn, browser: browser),
          ),
        ),
      ],
    );
  }
}

class _ProtectionDialog extends StatelessWidget {
  const _ProtectionDialog({required this.full, required this.monitorOn, required this.browser});
  final bool full;
  final bool monitorOn;
  final BrowserChecks? browser;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final b = browser;
    final records = [
      if (monitorOn) ...[l10n.examMonitorGateLeave, l10n.examMonitorGateDevices, l10n.examMonitorGateDeviceType],
      if (b != null && b.tabSwitch && !monitorOn) l10n.examProtectionTabSwitch,
      if (b != null && b.fullscreen) l10n.examProtectionFullscreen,
      if (b != null && b.clipboard) l10n.examProtectionClipboard,
      if (b != null && b.contextMenu) l10n.examProtectionContextMenu,
    ];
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
