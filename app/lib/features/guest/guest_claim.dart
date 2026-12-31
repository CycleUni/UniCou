import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'guest_repository.dart';
import 'guest_store.dart';

/// Signed in on a device that answered as a guest: moves those answers to the account, by itself right after "sign in to
/// keep this", else only when asked (a shared device must not hand them to the next person). Nothing otherwise.
class GuestClaimNotice extends ConsumerStatefulWidget {
  const GuestClaimNotice({super.key, this.onClaimed});

  /// The answers are the account's now, and the tokens this device held are spent.
  final VoidCallback? onClaimed;

  @override
  ConsumerState<GuestClaimNotice> createState() => _GuestClaimNoticeState();
}

class _GuestClaimNoticeState extends ConsumerState<GuestClaimNotice> {
  List<GuestRecord> _held = const [];
  bool _busy = false;

  bool get _signedIn => switch (ref.read(authStateProvider)) {
    SignedIn(:final termsAccepted, :final examSession) => termsAccepted && examSession == null,
    _ => false,
  };

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!_signedIn) return;
    final store = ref.read(guestStoreProvider);
    final held = await store.read();
    if (!mounted) return;
    setState(() => _held = held);
    if (held.isNotEmpty && await store.claimIntended() && mounted) await _claim(asked: false);
  }

  Future<void> _claim({required bool asked}) async {
    if (_busy || _held.isEmpty) return;
    setState(() => _busy = true);
    final store = ref.read(guestStoreProvider);
    final held = _held;
    try {
      final results = await ref.read(guestRepositoryProvider).claim([for (final r in held) r.token]);
      await store.drop([
        for (final (i, r) in held.indexed)
          if (results[i] != 'pending') r.token,
      ]);
      final pending = results.contains('pending');
      if (!pending) await store.claimDone();
      final left = await store.read();
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      if (pending && asked) showToast(context, l10n.guestClaimLater);
      setState(() => _held = left);
      if (results.contains('claimed')) {
        showToast(context, l10n.guestClaimed);
        widget.onClaimed?.call();
      }
    } on Object catch (e) {
      if (mounted && asked) showToast(context, ErrorCodeMapper.describe(context, e), kind: UToastKind.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forget() async {
    final store = ref.read(guestStoreProvider);
    await store.drop([for (final r in _held) r.token]);
    await store.claimDone();
    if (mounted) setState(() => _held = const []);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authStateProvider, (_, _) => unawaited(_load()));
    if (_held.isEmpty || !_signedIn) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: UNotice(
        key: const ValueKey('guest-claim-notice'),
        icon: AppIcons.userCheck,
        message: Text(l10n.guestClaimNotice),
        actions: [
          UButton(key: const ValueKey('guest-claim'), busy: _busy, onPressed: () => _claim(asked: true), label: Text(l10n.guestClaimMove)),
          UButton.quiet(key: const ValueKey('guest-claim-dismiss'), onPressed: _busy ? null : _forget, label: Text(l10n.guestClaimDismiss)),
        ],
      ),
    );
  }
}
