import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_socket.dart' show LiveStatus;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// Whether the data a projector page last fetched over REST is fresh: when the last fetch worked and
/// whether the latest one failed. Pages keep one in their state, so a failed refresh is shown instead of
/// swallowed while the last good data stays on screen.
@immutable
class ProjectorSync {
  const ProjectorSync({this.lastOk, this.failed = false});

  final DateTime? lastOk;
  final bool failed;

  ProjectorSync ok([DateTime? now]) => ProjectorSync(lastOk: now ?? DateTime.now());
  ProjectorSync fail() => ProjectorSync(lastOk: lastOk, failed: true);
}

String _clock(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// A conspicuous strip for the classroom: shown only while the live socket is reconnecting or closed, or
/// the last REST refresh failed. It says so in words with an icon (never colour alone) and gives the time
/// of the data still on screen: [lastUpdated] when the page knows it, else the moment the connection was lost.
/// Renders nothing while everything is fine.
class ProjectorStatusBadge extends StatefulWidget {
  const ProjectorStatusBadge({super.key, required this.status, this.refreshFailed = false, this.lastUpdated});

  final LiveStatus status;

  /// The page's latest REST refresh failed (it keeps what it already has).
  final bool refreshFailed;

  /// When the data on screen was last known to be current.
  final DateTime? lastUpdated;

  static bool offline(LiveStatus s) => s == LiveStatus.reconnecting || s == LiveStatus.closed;

  @override
  State<ProjectorStatusBadge> createState() => _ProjectorStatusBadgeState();
}

class _ProjectorStatusBadgeState extends State<ProjectorStatusBadge> {
  DateTime? _wentBadAt;

  bool get _bad => ProjectorStatusBadge.offline(widget.status) || widget.refreshFailed;

  @override
  void initState() {
    super.initState();
    if (_bad) _wentBadAt = DateTime.now();
  }

  @override
  void didUpdateWidget(ProjectorStatusBadge old) {
    super.didUpdateWidget(old);
    final wasBad = ProjectorStatusBadge.offline(old.status) || old.refreshFailed;
    if (_bad && !wasBad) _wentBadAt = DateTime.now();
    if (!_bad) _wentBadAt = null;
  }

  @override
  Widget build(BuildContext context) {
    if (!_bad) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final offline = ProjectorStatusBadge.offline(widget.status);
    final text = !offline
        ? l10n.projectorRefreshFailed
        : widget.status == LiveStatus.closed
        ? l10n.projectorDisconnected
        : l10n.projectorReconnecting;
    final at = widget.lastUpdated ?? _wentBadAt;
    final label = at == null ? text : '$text · ${l10n.projectorLastUpdated(_clock(at))}';
    return Semantics(
      liveRegion: true,
      label: label,
      excludeSemantics: true,
      child: Container(
        key: const ValueKey('projector-status'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: c.brickSoft,
          border: Border.all(color: c.brick, width: 2),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(offline ? AppIcons.wifiOff : AppIcons.refreshCw, color: c.brick, size: 28),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(color: c.brick, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
