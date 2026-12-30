import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/selection_gate.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../attendance/scan_camera.dart';
import '../attendance/scan_panel.dart';
import '../friends/friend_actions.dart';
import '../friends/site_base.dart';
import 'scan_target.dart';

/// Between Home's bell and account button: one camera for every UniCou QR (SDD §22.81). Nothing on a device whose
/// camera the app cannot use.
class ScanButton extends ConsumerWidget {
  const ScanButton({super.key});

  /// Whether it is there, for the header's arithmetic.
  static bool shown(WidgetRef ref) => ref.watch(attendanceCameraProvider).available;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!shown(ref)) return const SizedBox.shrink();
    return UIconButton(
      key: const ValueKey('home-scan'),
      icon: AppIcons.scanQrCode,
      compact: true,
      tooltip: AppLocalizations.of(context).scanTitle,
      onPressed: () => unawaited(_scan(context, ref)),
    );
  }

  Future<void> _scan(BuildContext context, WidgetRef ref) async {
    final target = await Navigator.of(context, rootNavigator: true).push<ScanTarget>(
      PageRouteBuilder(
        pageBuilder: (_, animation, secondaryAnimation) =>
            RouteSelectionGate(animation: animation, secondaryAnimation: secondaryAnimation, child: const ScanPage()),
      ),
    );
    if (target == null || !context.mounted) return;
    switch (target) {
      case ScannedPage(:final location):
        await context.push<void>(location);
      case ScannedBarePass(:final pass):
        await sendFriendRequest(context, ref, pass: pass);
    }
  }
}

/// The camera; it stays on until it reads one of UniCou's codes and then closes with what that code is for.
class ScanPage extends ConsumerStatefulWidget {
  const ScanPage({super.key});

  @override
  ConsumerState<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends ConsumerState<ScanPage> {
  bool _done = false;
  bool _unknown = false;
  CameraProblem? _problem;

  void _onCode(String raw) {
    if (_done) return;
    final target = parseScan(raw, site: ref.read(siteBaseProvider));
    if (target == null) {
      if (!_unknown) setState(() => _unknown = true);
      return;
    }
    _done = true;
    Navigator.of(context).pop(target);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final problem = _problem;
    return UPage(
      title: Text(l10n.scanTitle),
      body: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          key: const ValueKey('scan-page'),
          padding: const EdgeInsets.all(16).clearOfBottom(context),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (problem == null)
                    ScanPanel(
                      open: ref.watch(attendanceCameraProvider).open,
                      height: math.max(160, math.min(box.maxHeight * 0.62, 520)),
                      // In the hint's place, so it is seen without scrolling on a small screen.
                      hint: _unknown ? l10n.scanUnknown : l10n.scanHint,
                      openingHint: l10n.scanOpening,
                      onCode: _onCode,
                      onStarted: () => ref.read(cameraTroubleProvider.notifier).set(false),
                      onProblem: (p) {
                        ref.read(cameraTroubleProvider.notifier).set(true);
                        setState(() => _problem = p);
                      },
                    )
                  else ...[
                    const SizedBox(height: 24),
                    Icon(AppIcons.camera, size: 40, color: c.muted),
                    const SizedBox(height: 12),
                    Text(
                      switch (problem) {
                        CameraProblem.denied => l10n.scanDenied,
                        CameraProblem.busy => l10n.scanBusy,
                        CameraProblem.unavailable => l10n.scanUnavailable,
                      },
                      key: const ValueKey('scan-problem'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: UButton.secondary(
                        key: const ValueKey('scan-retry'),
                        onPressed: () => setState(() => _problem = null),
                        label: Text(l10n.retry),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
