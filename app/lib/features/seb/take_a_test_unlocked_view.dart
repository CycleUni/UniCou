import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/network/take_a_test.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// Group Policies that keep Take a Test from locking the PC, by their English names, which IT staff can search for:
/// https://learn.microsoft.com/en-us/education/windows/take-a-test-app-technical
const _policies = [
  "Interactive logon: Don't require CTRL+ALT+DEL",
  'Turn off app notifications on the lock screen',
  'Do not display the lock screen',
  'Remove Lock Computer',
];

/// Shown inside a Take a Test that has not locked the PC (docs/05-seb-api.md §8): Windows locks all or nothing, and where
/// it fails the exam is left in an ordinary window. A page cannot mend that, only say what to do. The lock may also come a
/// moment after the page, so it waits first, and goes on by itself whenever the PC is locked after all.
class TakeATestUnlockedView extends ConsumerStatefulWidget {
  const TakeATestUnlockedView({super.key, required this.onRecheck, this.seb = false});

  /// Asks the server again; the exam takes this screen's place when it agrees.
  final Future<void> Function() onRecheck;

  /// The exam can be taken in Safe Exam Browser too.
  final bool seb;

  /// How long the lock may take before this says that it did not come.
  static const patience = Duration(seconds: 6);

  /// Between two questions to Take a Test whether the PC is locked.
  static const interval = Duration(seconds: 2);

  @override
  ConsumerState<TakeATestUnlockedView> createState() => _TakeATestUnlockedViewState();
}

class _TakeATestUnlockedViewState extends ConsumerState<TakeATestUnlockedView> {
  late final Timer _patience;
  Timer? _next;
  bool _waiting = true;
  bool _busy = false;
  bool _failed = false;

  /// After the last try the PC was found locked, but the server did not agree yet.
  bool _refused = false;

  /// Polls that found the PC locked. The server may refuse all the same: it is asked at the first and then at every fifth.
  int _lockedPolls = 0;

  @override
  void initState() {
    super.initState();
    _patience = Timer(TakeATestUnlockedView.patience, () => setState(() => _waiting = false));
    unawaited(_poll());
  }

  @override
  void dispose() {
    _patience.cancel();
    _next?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    final secure = await ref.read(takeATestSecureProvider)() ?? false;
    if (!mounted) return;
    if (secure && _lockedPolls % 5 == 0) await widget.onRecheck();
    if (!mounted) return;
    _lockedPolls = secure ? _lockedPolls + 1 : 0;
    _next = Timer(TakeATestUnlockedView.interval, _poll);
  }

  Future<void> _retry() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    await ref.read(requestTakeATestLockdownProvider)();
    final locked = await _secure();
    if (locked && mounted) await widget.onRecheck();
    // Still here: not locked, or the server does not think so.
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failed = true;
      _refused = locked;
    });
  }

  Future<bool> _secure() async => mounted && (await ref.read(takeATestSecureProvider)() ?? false);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    if (_waiting) {
      return UFitScroll.middle(
        key: const ValueKey('tat-waiting'),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const USpinner(),
            const SizedBox(height: 16),
            Text(l10n.tatUnlockedWaiting, textAlign: TextAlign.center, style: text.bodyMedium),
          ],
        ),
      );
    }
    return UFitScroll.middle(
      key: const ValueKey('tat-insecure'),
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Icon(AppIcons.circleAlert, size: 48, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text(l10n.tatUnlockedTitle, textAlign: TextAlign.center, style: text.titleLarge),
            const SizedBox(height: 8),
            Text(l10n.tatUnlockedBody, textAlign: TextAlign.center, style: text.bodyMedium),
            const SizedBox(height: 20),
            UButton(
              key: const ValueKey('tat-lock-retry'),
              onPressed: _busy ? null : _retry,
              busy: _busy,
              icon: AppIcons.shieldCheck,
              label: Text(l10n.tatUnlockedRetry),
            ),
            const SizedBox(height: 8),
            if (_failed)
              Semantics(
                liveRegion: true,
                child: Text(
                  _refused ? l10n.tatUnlockedRetryRefused : l10n.tatUnlockedRetryFailed,
                  key: const ValueKey('tat-lock-failed'),
                  textAlign: TextAlign.center,
                  style: text.bodyMedium!.tinted(context.appColors.danger),
                ),
              )
            else
              Text(l10n.tatUnlockedRetryHint, textAlign: TextAlign.center, style: text.bodySmall),
            const SizedBox(height: 16),
            Text(
              widget.seb ? l10n.tatUnlockedElseSeb : l10n.tatUnlockedElse,
              key: const ValueKey('tat-unlocked-else'),
              textAlign: TextAlign.center,
              style: text.bodyMedium,
            ),
            const SizedBox(height: 16),
            UExpander(
              key: const ValueKey('tat-unlocked-it'),
              title: Text(l10n.tatUnlockedIt),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(l10n.tatUnlockedItPolicies, style: text.bodySmall),
                      for (final policy in [..._policies, l10n.tatUnlockedItUac]) ...[
                        const SizedBox(height: 4),
                        Text('• $policy', style: text.bodySmall),
                      ],
                      const SizedBox(height: 12),
                      Text(l10n.tatUnlockedItLog, style: text.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
