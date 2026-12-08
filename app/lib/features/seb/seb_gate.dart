import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/platform/file_saver.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import 'browser_watch.dart';
import 'seb_repository.dart';

const _sebDownloadPage = 'https://safeexambrowser.org/download_en.html';

/// Puts the student on a "use Safe Exam Browser" screen when the activity requires it and this request does not
/// come from SEB; otherwise shows [child]. Inside SEB the web app's requests carry its keys (see `SebInterceptor`),
/// so the status the server answers says whether SEB is running with this exam's settings. A failed status check
/// never blocks the page: the server refuses the exam's content on its own.
class SebGate extends ConsumerStatefulWidget {
  const SebGate({super.key, required this.activityId, required this.child});
  final String activityId;
  final Widget child;

  @override
  ConsumerState<SebGate> createState() => _SebGateState();
}

class _SebGateState extends ConsumerState<SebGate> {
  SebStatus? _status;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    try {
      final s = await ref.read(sebRepositoryProvider).status(widget.activityId);
      if (mounted) setState(() => _status = s);
    } on Object {
      if (mounted) setState(() => _status = null);
    } finally {
      if (mounted) setState(() => _checked = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_checked) return const ULoading();
    final s = _status;
    if (s == null || !s.required || s.satisfied) {
      if (s == null || !s.browser.enabled) return widget.child;
      return BrowserWatch(key: const ValueKey('browser-watch'), activityId: widget.activityId, checks: s.browser, child: widget.child);
    }
    return SebRequiredView(
      key: const ValueKey('seb-required'),
      activityId: widget.activityId,
      seb: s.sebAvailable,
      takeATest: s.tatAvailable,
      onRecheck: () {
        setState(() => _checked = false);
        _check();
      },
    );
  }
}

/// The screen itself: what to install, the button that opens SEB with this exam's settings, and the file for
/// anyone whose browser does not hand the `seb://` link to SEB.
class SebRequiredView extends ConsumerStatefulWidget {
  const SebRequiredView({super.key, required this.activityId, required this.onRecheck, this.seb = true, this.takeATest = false});
  final String activityId;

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
      final ok = await launchUrl(Uri.parse(launch.launchUrl), mode: LaunchMode.externalApplication);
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
      final ok = await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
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
      final bytes = await ref.read(sebRepositoryProvider).configFile(widget.activityId);
      await save('exam.seb', bytes, 'application/seb');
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
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Icon(AppIcons.shieldCheck, size: 48, color: theme.colorScheme.primary),
              const SizedBox(height: 12),
              Text(l10n.sebGateTitle, textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              Text(widget.seb ? l10n.sebGateBody : l10n.tatGateBody, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 20),
              if (widget.seb) ...[
                UButton(
                  key: const ValueKey('seb-open'),
                  onPressed: _busy ? null : _open,
                  busy: _busy,
                  icon: AppIcons.shieldCheck,
                  label: Text(l10n.sebOpenInSeb),
                ),
                const SizedBox(height: 8),
              ],
              if (widget.takeATest) ...[
                widget.seb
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
              ],
              if (widget.seb) ...[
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
              UButton.quiet(key: const ValueKey('seb-recheck'), onPressed: widget.onRecheck, label: Text(l10n.sebGateRecheck)),
              if (_error != null) ...[const SizedBox(height: 12), ErrorView(error: _error!, describe: ErrorCodeMapper.describe)],
            ],
          ),
        ),
      ),
    );
  }
}
