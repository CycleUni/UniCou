import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../courses/course_banner.dart';

/// "Live connection lost" banner after 3 failed reconnects; data keeps coming from polling (SDD §10.8).
class LiveBanner extends StatelessWidget {
  const LiveBanner({super.key, required this.state});
  final LiveState state;

  @override
  Widget build(BuildContext context) {
    if (!state.degraded) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    return CourseBanner(
      key: const ValueKey('live-banner'),
      icon: AppIcons.wifiOff,
      message: Text(l10n.liveDegraded),
      background: c.cautionSoft,
      foreground: c.onCautionSoft,
    );
  }
}
