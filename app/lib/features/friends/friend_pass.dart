import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'friends_repository.dart';
import 'site_base.dart';

/// The friend-pass barcode: a QR of `<site>/@username?pass=<token>` (SDD §22.13), as UniBooks' member pass.
Future<void> showFriendPass(BuildContext context) => showUDialog<void>(context: context, builder: (_) => const FriendPassDialog());

/// How many codes are shown in a row before the pass pauses (one fetch each), as in UniBooks.
const friendPassMaxCodes = 5;

class FriendPassDialog extends ConsumerStatefulWidget {
  const FriendPassDialog({super.key});

  @override
  ConsumerState<FriendPassDialog> createState() => _FriendPassDialogState();
}

class _FriendPassDialogState extends ConsumerState<FriendPassDialog> {
  static const _tick = Duration(milliseconds: 250);

  FriendPass? _pass;
  bool _loading = true;
  bool _paused = false;
  Object? _error;

  /// Codes shown since the dialog opened or "generate again".
  int _codes = 0;

  /// Time since the current code arrived, counted by ticks: the countdown follows the server's `expires_in_ms`,
  /// never the device clock.
  Duration _elapsed = Duration.zero;
  Timer? _expiry;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _stop() {
    _expiry?.cancel();
    _ticker?.cancel();
  }

  Future<void> _load() async {
    _stop();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final pass = await ref.read(friendsRepositoryProvider).pass();
      if (!mounted) return;
      setState(() {
        _pass = pass;
        _loading = false;
        _paused = false;
        _codes++;
        _elapsed = Duration.zero;
      });
      _expiry = Timer(pass.expiresIn, _expired);
      _ticker = Timer.periodic(_tick, (_) {
        if (mounted) setState(() => _elapsed += _tick);
      });
    } on Object catch (e) {
      // Paused shows the button, so a failed fetch can be retried.
      if (mounted) {
        setState(() {
          _loading = false;
          _paused = true;
          _error = e;
        });
      }
    }
  }

  void _expired() {
    _ticker?.cancel();
    if (!mounted) return;
    if (_codes < friendPassMaxCodes) {
      _load();
    } else {
      setState(() => _paused = true);
    }
  }

  void _regenerate() {
    _codes = 0;
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final theme = Theme.of(context);
    final me = ref.watch(authStateProvider);
    final pass = _pass;
    final username = pass?.username ?? (me is SignedIn ? me.username : null);
    final name = me is SignedIn ? me.displayName : '';
    final step = Duration(seconds: pass?.stepSeconds ?? 30);
    final left = pass == null ? Duration.zero : pass.expiresIn - _elapsed;
    final leftMs = left.inMilliseconds.clamp(0, step.inMilliseconds);
    final seconds = (leftMs / 1000).ceil();
    final data = pass == null || username == null ? null : profileLink(ref.watch(siteBaseProvider), username, pass: pass.token).toString();
    // Dark modules on the light paper in either theme: cameras read dark-on-light codes best.
    const qrInk = Color(0xFF1F1D1A);
    final qrPaper = AppColors.light.card;
    return UDialog(
      key: const ValueKey('friend-pass-dialog'),
      title: Text(l10n.friendsMyPass),
      maxWidth: 380,
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(name, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
          if (username != null)
            Text(
              '@$username',
              key: const ValueKey('friend-pass-username'),
              style: TextStyle(color: c.muted),
              textAlign: TextAlign.center,
            ),
          const SizedBox(height: 12),
          Center(
            child: SizedBox.square(
              dimension: 232,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: qrPaper,
                  borderRadius: BorderRadius.circular(AppRadius.dialog),
                  border: Border.all(color: c.line),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (data != null)
                      Opacity(
                        opacity: _paused ? 0.12 : 1,
                        child: QrImageView(
                          key: ValueKey('friend-pass-qr-${pass!.token}'),
                          data: data,
                          size: 216,
                          padding: const EdgeInsets.all(8),
                          backgroundColor: qrPaper,
                          eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: qrInk),
                          dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: qrInk),
                        ),
                      ),
                    if (_loading && !_paused) const USpinner(),
                    if (_paused)
                      Padding(
                        key: const ValueKey('friend-pass-paused'),
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(AppIcons.circlePause, color: qrInk),
                            const SizedBox(height: 8),
                            Text(
                              _error == null ? l10n.friendsPassPaused : ErrorCodeMapper.describe(context, _error!),
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: qrInk),
                            ),
                            const SizedBox(height: 8),
                            UButton(
                              key: const ValueKey('friend-pass-regenerate'),
                              onPressed: _loading ? null : _regenerate,
                              icon: AppIcons.refreshCw,
                              label: Text(l10n.friendsPassRegenerate),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (!_paused && pass != null) ...[
            UProgressBar(key: const ValueKey('friend-pass-bar'), value: leftMs / step.inMilliseconds),
            const SizedBox(height: 4),
            Text(
              l10n.friendsPassCountdown(seconds),
              key: const ValueKey('friend-pass-countdown'),
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 8),
          Text(
            l10n.friendsPassHelp,
            style: theme.textTheme.bodyMedium?.copyWith(color: c.muted),
            textAlign: TextAlign.center,
          ),
        ],
      ),
      actions: [UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.close))],
    );
  }
}
