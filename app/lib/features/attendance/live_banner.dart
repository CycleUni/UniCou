import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_state.dart';
import '../../l10n/gen/app_localizations.dart';

/// "Live connection lost" banner after 3 failed reconnects; data keeps coming from polling (SDD §10.8).
class LiveBanner extends StatelessWidget {
  const LiveBanner({super.key, required this.state});
  final LiveState state;

  @override
  Widget build(BuildContext context) {
    if (!state.degraded) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return MaterialBanner(
      key: const ValueKey('live-banner'),
      leading: const Icon(Icons.wifi_off),
      content: Text(l10n.liveDegraded),
      actions: const [SizedBox.shrink()],
    );
  }
}
