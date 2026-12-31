import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/projector/projector_qr.dart';
import '../../shared/projector/projector_shell.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/projected_code.dart';
import '../activities/activities_repository.dart';
import '../friends/site_base.dart';

/// The address guests type, without the scheme and the code.
String _address(Uri link) => '${link.hasPort ? '${link.host}:${link.port}' : link.host}${link.path}';

/// The teacher's console while guests may answer: where they go, the code, how many came in (counted apart from the
/// class), copy and full screen.
class GuestShare extends ConsumerStatefulWidget {
  const GuestShare({super.key, required this.activityId, required this.code, required this.title, required this.answered});

  final String activityId;
  final String code;
  final String title;

  /// A change means somebody answered: a moment to count the guests again.
  final int answered;

  @override
  ConsumerState<GuestShare> createState() => _GuestShareState();
}

class _GuestShareState extends ConsumerState<GuestShare> {
  int? _guests;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_count());
    // Coming in sends no hint.
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (TickerMode.valuesOf(context).enabled) unawaited(_count());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _count() async {
    try {
      final n = await ref.read(activitiesRepositoryProvider).guestCount(widget.activityId);
      if (mounted) setState(() => _guests = n);
    } on Object {
      // The last number stays.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final link = guestLink(ref.watch(siteBaseProvider));
    final guests = _guests;
    return Wrap(
      key: const ValueKey('guest-share'),
      spacing: 12,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(widget.code, key: const ValueKey('guest-share-code'), style: theme.textTheme.titleLarge?.copyWith(letterSpacing: 3)),
        Text(_address(link), style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.muted)),
        if (guests != null) Text(l10n.guestCount(guests), key: const ValueKey('guest-count'), style: theme.textTheme.bodyMedium),
        UIconButton(
          key: const ValueKey('guest-copy'),
          icon: AppIcons.copy,
          tooltip: l10n.guestLinkCopy,
          onPressed: () {
            unawaited(Clipboard.setData(ClipboardData(text: guestLink(ref.read(siteBaseProvider), code: widget.code).toString())));
            showToast(context, l10n.copied);
          },
        ),
        UIconButton(
          key: const ValueKey('guest-fullscreen'),
          icon: AppIcons.maximize,
          tooltip: l10n.joinCodePresent,
          onPressed: () => showGuestCodeFullScreen(context, title: widget.title, code: widget.code),
        ),
      ],
    );
  }
}

/// The guest code alone with its QR, as large as the screen allows.
Future<void> showGuestCodeFullScreen(BuildContext context, {required String title, required String code}) {
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (context) => ProjectorMode(
        child: Consumer(
          builder: (context, ref, _) {
            final l10n = AppLocalizations.of(context);
            final theme = Theme.of(context);
            final link = guestLink(ref.watch(siteBaseProvider), code: code);
            return ProjectorShell(
              key: const ValueKey('guest-code-fullscreen'),
              title: title.isEmpty ? null : title,
              child: ProjectorCodeLayout(
                qrData: link.toString(),
                qrLabel: l10n.projectorQrJoinLabel(code),
                caption: l10n.projectorScanToJoin,
                main: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_address(link), style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
                      const SizedBox(height: 32),
                      ProjectedCode(code: code),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

/// The projector's foot while guests may answer: QR, address and code. No names and no count.
class GuestProjectorStrip extends ConsumerWidget {
  const GuestProjectorStrip({super.key, required this.code});

  final String code;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final link = guestLink(ref.watch(siteBaseProvider), code: code);
    return Row(
      key: const ValueKey('guest-projector-strip'),
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ProjectorQr(data: link.toString(), label: l10n.projectorQrJoinLabel(code), size: 112),
        const SizedBox(width: 16),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_address(link), style: theme.textTheme.titleMedium?.copyWith(color: context.appColors.muted)),
              Text(code, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 6)),
            ],
          ),
        ),
      ],
    );
  }
}
