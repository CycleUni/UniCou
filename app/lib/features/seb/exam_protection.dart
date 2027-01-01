import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/capabilities.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../exam/exam_fullscreen.dart';
import 'seb_repository.dart';

/// What [SebGate] learned about the exam's protection, for the exam page below it to show.
class ExamProtectionScope extends InheritedWidget {
  const ExamProtectionScope({super.key, required this.status, required super.child});
  final SebStatus? status;

  static SebStatus? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ExamProtectionScope>()?.status;

  @override
  bool updateShouldNotify(ExamProtectionScope old) => old.status != status;
}

/// What the exam monitor records and does on this device (SDD §22.28 / §22.68), as the notice before the paper and the
/// protection dialog list it: the Web's clipboard, blurred window, printing, several screens and (when the exam asks for it)
/// full screen, the App's split screen, screenshots and recording, the desktop apps' blurred window. [cover] is only on the
/// Web and in the desktop apps. [fullscreenSupported]: this browser has a full screen.
List<String> examMonitorLines(
  AppLocalizations l10n, {
  required bool fullscreen,
  required bool cover,
  required bool watermark,
  bool fullscreenSupported = true,
  bool? web,
}) {
  final onWeb = web ?? kIsWeb;
  final onDesktop = !onWeb && PlatformCapabilities.current().isDesktop;
  return [
    l10n.examMonitorGateLeave,
    l10n.examMonitorGateDevices,
    l10n.examMonitorGateDeviceType,
    if (onWeb) ...[
      l10n.examMonitorGateClipboard,
      l10n.examMonitorGateBlur,
      if (fullscreen) fullscreenSupported ? l10n.examMonitorGateFullscreen : l10n.examMonitorGateNoFullscreen,
      l10n.examMonitorGatePrint,
      l10n.examMonitorGateScreens,
    ],
    if (cover && (onWeb || onDesktop)) l10n.examMonitorGateCover,
    if (watermark) l10n.examMonitorGateWatermark,
    if (onDesktop)
      l10n.examMonitorGateDesktop
    else if (!onWeb)
      defaultTargetPlatform == TargetPlatform.iOS ? l10n.examMonitorGateIos : l10n.examMonitorGateAndroid,
    l10n.examMonitorGatePicker,
    l10n.examMonitorGateItems,
    l10n.examMonitorGateBeat,
  ];
}

/// What this device does not record, and what the App keeps out of pictures of the screen.
List<String> examMonitorNotes(AppLocalizations l10n, {bool? web}) {
  if (web ?? kIsWeb) return [l10n.examMonitorNotRecordedWeb];
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => [l10n.examMonitorCaptureAndroid, l10n.examMonitorNotRecordedApp],
    TargetPlatform.iOS => [l10n.examMonitorNotRecordedApp],
    TargetPlatform.windows => [l10n.examMonitorCaptureWindows, l10n.examMonitorNotRecordedDesktop],
    _ => [l10n.examMonitorNotRecordedDesktop],
  };
}

/// [examMonitorLines] on this device: an exam-only session is not asked for full screen and has no cover.
List<String> _linesHere(WidgetRef ref, AppLocalizations l10n, {required bool fullscreen, required bool cover, required bool watermark}) {
  final examOnly = ref.watch(examOnlySessionProvider);
  return examMonitorLines(
    l10n,
    fullscreen: fullscreen && !examOnly,
    cover: cover && !examOnly,
    watermark: watermark,
    fullscreenSupported: ref.watch(examBrowserProvider)?.supported ?? false,
    web: ref.watch(examBrowserProvider) != null,
  );
}

/// What the exam monitor records and that it decides nothing, for the student to read before the paper: on the entry page,
/// or on the paper of a student who started on another device.
class ExamMonitorNotice extends ConsumerWidget {
  const ExamMonitorNotice({super.key, required this.fullscreen, required this.cover, required this.watermark});
  final bool fullscreen;
  final bool cover;
  final bool watermark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(AppIcons.eye, size: 20, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(child: Text(l10n.examMonitorGateTitle, style: theme.textTheme.titleMedium)),
          ],
        ),
        const SizedBox(height: 8),
        Text(l10n.examMonitorGateIntro),
        const SizedBox(height: 8),
        for (final line in _linesHere(ref, l10n, fullscreen: fullscreen, cover: cover, watermark: watermark))
          Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('• $line')),
        const SizedBox(height: 4),
        for (final note in examMonitorNotes(l10n, web: ref.watch(examBrowserProvider) != null))
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(note, style: theme.textTheme.bodyMedium),
          ),
        Text(l10n.examMonitorGateNoAction, style: theme.textTheme.bodyMedium),
      ],
    );
  }
}

/// Beside the exam's title, "Exam protection: Standard" and a help button that explains what is recorded; [short], a button
/// with a shield alone, named the same. Nothing when the exam has no protection on.
class ExamProtectionRow extends StatelessWidget {
  const ExamProtectionRow({
    super.key,
    required this.monitorOn,
    this.fullscreen = false,
    this.cover = false,
    this.watermark = false,
    this.short = false,
  });

  /// The exam's own monitor (the Standard level, SDD §22.28).
  final bool monitorOn;

  /// The monitor asks for full screen on the Web.
  final bool fullscreen;

  /// The monitor's cover over a window not in use, and its watermark.
  final bool cover;
  final bool watermark;
  final bool short;

  @override
  Widget build(BuildContext context) {
    final s = ExamProtectionScope.of(context);
    final full = s != null && s.required && s.satisfied;
    if (!full && !monitorOn) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final label = l10n.examProtectionLabel(full ? l10n.secLevelFull : l10n.secLevelStandard);
    return Row(
      key: const ValueKey('exam-protection'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!short) ...[
          Icon(AppIcons.shieldCheck, size: 16, color: muted),
          const SizedBox(width: 6),
          Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: muted), maxLines: 1),
        ],
        UIconButton(
          key: const ValueKey('exam-protection-help'),
          icon: short ? AppIcons.shieldCheck : AppIcons.circleQuestionMark,
          size: short ? 20 : 16,
          compact: true,
          color: muted,
          tooltip: short ? label : l10n.examProtectionHelp,
          onPressed: () => showUDialog<void>(
            context: context,
            builder: (ctx) =>
                _ProtectionDialog(full: full, monitorOn: monitorOn, fullscreen: fullscreen, cover: cover, watermark: watermark),
          ),
        ),
      ],
    );
  }
}

class _ProtectionDialog extends ConsumerWidget {
  const _ProtectionDialog({
    required this.full,
    required this.monitorOn,
    required this.fullscreen,
    required this.cover,
    required this.watermark,
  });
  final bool full;
  final bool monitorOn;
  final bool fullscreen;
  final bool cover;
  final bool watermark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final records = monitorOn ? _linesHere(ref, l10n, fullscreen: fullscreen, cover: cover, watermark: watermark) : const <String>[];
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
            for (final note in examMonitorNotes(l10n, web: ref.watch(examBrowserProvider) != null)) Text(note),
            Text(l10n.examMonitorGateNoAction),
          ],
        ],
      ),
      actions: [UButton(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.examProtectionOk))],
    );
  }
}
