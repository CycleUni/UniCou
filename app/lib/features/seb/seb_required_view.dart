import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/take_a_test.dart';
import '../../core/platform/file_saver.dart';
import '../../core/platform/safe_launch.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import '../exam/monitor_device.dart';
import 'seb_repository.dart';

// Fetched together (seb_gate.dart).
export 'take_a_test_unlocked_view.dart';

const _sebDownloadPage = 'https://safeexambrowser.org/download_en.html';

/// Which of the exam's ways in this device can use: SEB runs on Windows, macOS and iOS (also as the iOS App's way
/// out to it), Take a Test only on Windows. Android, ChromeOS and Linux have neither, so the student is told to
/// use a computer. An OS the App cannot tell keeps both, as before.
({bool seb, bool takeATest}) secMethodsOnThisDevice({required bool seb, required bool takeATest, MonitorDeviceType? device}) {
  final d = device ?? monitorDeviceType();
  final os = d.os;
  if (os == 'other') return (seb: seb, takeATest: takeATest && d.client == 'web');
  return (seb: seb && const {'windows', 'macos', 'ios'}.contains(os), takeATest: takeATest && os == 'windows' && d.client == 'web');
}

/// The screen itself: what to install, the button that opens SEB with this exam's settings, and the student's own
/// settings file for anyone whose browser does not hand the `seb://` link to SEB (docs/05-seb-api.md §2.5: only the
/// key of their own latest file gets them in; the class-wide file is for staff).
class SebRequiredView extends ConsumerStatefulWidget {
  const SebRequiredView({
    super.key,
    required this.activityId,
    required this.onRecheck,
    this.seb = true,
    this.takeATest = false,
    this.device,
    this.reason,
  });
  final String activityId;

  /// Why the last check failed (`GET …/seb/status`), when it says more than "not in SEB": `seb.network`.
  final String? reason;

  /// This device's type (tests); by default the one the App runs on.
  final MonitorDeviceType? device;

  /// Which ways in this exam offers: Safe Exam Browser and / or Windows Take a Test.
  final bool seb;
  final bool takeATest;
  final VoidCallback onRecheck;

  @override
  ConsumerState<SebRequiredView> createState() => _SebRequiredViewState();
}

class _SebRequiredViewState extends ConsumerState<SebRequiredView> {
  bool _busy = false;
  Object? _error;

  Future<void> _open() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final launch = await ref.read(sebRepositoryProvider).launch(widget.activityId);
      final ok = await launchAllowed(launch.launchUrl);
      if (!ok) toast.show(l10n.sebLaunchFailed);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openTakeATest() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final link = await ref.read(sebRepositoryProvider).tatLaunch(widget.activityId);
      final ok = await launchAllowed(link, schemes: takeATestLaunchSchemes);
      if (!ok) toast.show(l10n.tatLaunchFailed);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download() async {
    final save = ref.read(fileSaverProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final bytes = await ref.read(sebRepositoryProvider).personalConfigFile(widget.activityId);
      await save('exam.seb', bytes, 'application/seb');
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A short code to type in the exam browser (docs/05-seb-api.md §4.3): for a settings file without the student's own
  /// sign-in (both keys must match, or the shared file) or one whose code ran out. Works from any signed-in device.
  Future<void> _shortCode() async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final c = await ref.read(sebRepositoryProvider).shortCode(widget.activityId);
      if (!mounted) return;
      await showUDialog<void>(
        context: context,
        builder: (ctx) => UDialog(
          title: Text(l10n.examShortCodeTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              USelectableText(
                c.code,
                key: const ValueKey('seb-short-code'),
                textAlign: TextAlign.center,
                style: Theme.of(ctx).textTheme.headlineMedium?.numerals.copyWith(letterSpacing: 4),
              ),
              const SizedBox(height: 12),
              Text(l10n.examShortCodeHelp((c.expiresIn / 60).ceil())),
            ],
          ),
          actions: [UButton(onPressed: () => Navigator.of(ctx).pop(), label: Text(l10n.examShortCodeDone))],
        ),
      );
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final ways = secMethodsOnThisDevice(seb: widget.seb, takeATest: widget.takeATest, device: widget.device);
    final seb = ways.seb;
    final tat = ways.takeATest;
    // Already in it (and outside the classroom network): there is nothing to open again.
    final inTat = tat && ref.watch(inTakeATestProvider);
    return UFitScroll.middle(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(AppIcons.shieldCheck, size: 48, color: theme.colorScheme.primary),
            const SizedBox(height: 12),
            Text(
              seb ? l10n.sebGateTitle : (tat ? l10n.tatGateTitle : (widget.seb ? l10n.secGateTitle : l10n.secGateNeedWindowsTitle)),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge,
            ),
            if (seb || !inTat) ...[
              const SizedBox(height: 8),
              Text(
                seb ? l10n.sebGateBody : (tat ? l10n.tatGateBody : (widget.seb ? l10n.secGateNeedComputer : l10n.tatGateNeedWindows)),
                key: ValueKey(seb || tat ? 'sec-gate-body' : 'sec-gate-need-computer'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium,
              ),
            ],
            // D16: why an install is being asked for at all, and to sort it out before the exam —
            // not only what to tap. Only where SEB itself is the way in.
            if (seb) ...[
              const SizedBox(height: 8),
              Text(l10n.sebGateWhy, key: const ValueKey('seb-gate-why'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
            ],
            if (widget.reason == 'seb.network') ...[
              const SizedBox(height: 8),
              Text(
                l10n.sebGateOutsideNetwork,
                key: const ValueKey('seb-gate-network'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: 20),
            if (seb) ...[
              UButton(
                key: const ValueKey('seb-open'),
                onPressed: _busy ? null : _open,
                busy: _busy,
                icon: AppIcons.shieldCheck,
                label: Text(l10n.sebOpenInSeb),
              ),
              const SizedBox(height: 8),
            ],
            if (tat && !inTat) ...[
              seb
                  ? UButton.secondary(
                      key: const ValueKey('tat-open'),
                      onPressed: _busy ? null : _openTakeATest,
                      icon: AppIcons.monitorSmartphone,
                      label: Text(l10n.tatOpen),
                    )
                  : UButton(
                      key: const ValueKey('tat-open'),
                      onPressed: _busy ? null : _openTakeATest,
                      busy: _busy,
                      icon: AppIcons.monitorSmartphone,
                      label: Text(l10n.tatOpen),
                    ),
              const SizedBox(height: 8),
              Text(l10n.tatGateHow, key: const ValueKey('tat-gate-how'), textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
              const SizedBox(height: 8),
            ],
            if (seb) ...[
              UButton.secondary(
                key: const ValueKey('seb-download'),
                onPressed: _busy ? null : _download,
                icon: AppIcons.download,
                label: Text(l10n.sebGateDownload),
              ),
              const SizedBox(height: 8),
              UButton.quiet(
                key: const ValueKey('seb-get'),
                onPressed: () => launchUrl(Uri.parse(_sebDownloadPage), mode: LaunchMode.externalApplication),
                label: Text(l10n.sebGetSeb),
              ),
            ],
            UButton.quiet(
              key: const ValueKey('seb-short-code-get'),
              onPressed: _busy ? null : _shortCode,
              label: Text(l10n.examShortCodeGet),
            ),
            UButton.quiet(key: const ValueKey('seb-recheck'), onPressed: widget.onRecheck, label: Text(l10n.sebGateRecheck)),
            if (_error != null) ...[const SizedBox(height: 12), ErrorView(error: _error!, describe: ErrorCodeMapper.describe)],
          ],
        ),
      ),
    );
  }
}
