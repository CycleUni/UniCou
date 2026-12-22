import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveStop;
import '../../core/realtime/live_state.dart';
import '../../core/routing/routes.dart';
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
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    // D35: a terminal stop is not a reconnect problem. Say what happened and offer the way back;
    // inside a course the shell replaces the page with the full explanation.
    if (state.stop == LiveStop.forbidden || state.stop == LiveStop.courseGone) {
      final gone = state.stop == LiveStop.courseGone;
      return CourseBanner(
        key: ValueKey(gone ? 'live-course-gone' : 'live-course-forbidden'),
        icon: gone ? AppIcons.searchX : AppIcons.lock,
        message: Text(gone ? l10n.courseRemovedTitle : l10n.courseForbiddenTitle),
        background: c.cautionSoft,
        foreground: c.onCautionSoft,
        actions: [
          UButton.quiet(
            key: const ValueKey('live-course-back'),
            onPressed: () => context.go(Routes.courses),
            label: Text(l10n.backToCourses),
          ),
        ],
      );
    }
    if (!state.degraded) return const SizedBox.shrink();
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
