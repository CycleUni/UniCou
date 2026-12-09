import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../courses/course_banner.dart';

/// "Live connection lost" banner after 3 failed reconnects (SDD §10.8). While the automatic tries last it only
/// says so; once they are used up it offers a retry button.
class LiveBanner extends ConsumerWidget {
  const LiveBanner({super.key, required this.courseId, required this.state});
  final String courseId;
  final LiveState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!state.degraded) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    return CourseBanner(
      key: const ValueKey('live-banner'),
      icon: AppIcons.wifiOff,
      message: Text(state.stalled ? l10n.liveDegraded : l10n.liveReconnecting),
      background: c.cautionSoft,
      foreground: c.onCautionSoft,
      actions: [
        if (state.stalled)
          UButton.quiet(
            key: const ValueKey('live-retry'),
            onPressed: () => ref.read(liveProvider(courseId).notifier).retry(),
            label: Text(l10n.liveRetry),
          ),
      ],
    );
  }
}
