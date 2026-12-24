import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/theme.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveStatus;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// Whether the data a projector page last fetched over REST is fresh: when the last fetch worked and
/// whether the latest one failed. Pages keep one in their state, so a failed refresh is shown instead of
/// swallowed while the last good data stays on screen.
@immutable
class ProjectorSync {
  const ProjectorSync({this.lastOk, this.failed = false, this.retry});

  final DateTime? lastOk;
  final bool failed;

  /// Reads again now: the badge shows a button for it (the page no longer tries by itself).
  final VoidCallback? retry;

  ProjectorSync ok([DateTime? now]) => ProjectorSync(lastOk: now ?? DateTime.now());
  ProjectorSync fail({VoidCallback? retry}) => ProjectorSync(lastOk: lastOk, failed: true, retry: retry);
}

String _clock(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// A conspicuous strip for the classroom: shown only while the live socket is reconnecting or closed, or
/// the last REST refresh failed. It says so in words with an icon (never color alone) and gives the time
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
    return SelectionContainer.disabled(
      child: Semantics(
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
      ),
    );
  }
}

/// The strip every projector page starts with: close button, an optional muted [title], the connection
/// [ProjectorStatusBadge] and a [trailing] widget (the count, the countdown or the phase).
/// Keeps the `projector-close` key. Must sit inside [ProjectorMode]. [courseId] is optional: a page with no
/// course (the join code) has no live connection, so no badge for it (a failed refresh still shows).
/// [onFullscreen] adds a full-screen button (the browser only allows it from a click or a key).
class ProjectorTopBar extends ConsumerWidget {
  const ProjectorTopBar({
    super.key,
    this.courseId,
    this.title,
    this.trailing,
    this.sync = const ProjectorSync(),
    this.onFullscreen,
    this.onClose,
  });

  final String? courseId;
  final String? title;
  final Widget? trailing;
  final ProjectorSync sync;
  final VoidCallback? onFullscreen;

  /// Leaving the projector; the shell passes its one guarded way out. Without it the button pops.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = courseId;
    final status = id == null ? LiveStatus.open : ref.watch(liveProvider(id).select((s) => s.status));
    final theme = Theme.of(context);
    final c = context.appColors;
    final t = title?.trim() ?? '';
    // Projector chrome, like the page head: title, badge and trailing count never join a selection.
    return SelectionContainer.disabled(
      child: LayoutBuilder(
        builder: (context, box) => Row(
          children: [
            UIconButton(
              key: const ValueKey('projector-close'),
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              icon: AppIcons.x,
              color: c.muted,
              onPressed: onClose ?? () => Navigator.of(context).maybePop(),
            ),
            if (t.isNotEmpty) ...[
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    t,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(color: c.muted),
                  ),
                ),
              ),
            ] else
              const Spacer(),
            // Narrow (portrait) screens: the badge is cut short, then all of it shrinks, instead of overflowing the strip.
            ConstrainedBox(
              // Never more than what the close button leaves: a status strip beside the page takes width too (iPhone Duo).
              constraints: BoxConstraints(
                maxWidth: math.max(0, math.min(MediaQuery.sizeOf(context).width * 0.68, box.maxWidth - context.ui.minTarget - 8)),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.45),
                      child: ProjectorStatusBadge(status: status, refreshFailed: sync.failed, lastUpdated: sync.lastOk),
                    ),
                    if (sync.failed && sync.retry != null)
                      UIconButton(
                        key: const ValueKey('projector-retry'),
                        tooltip: AppLocalizations.of(context).retry,
                        icon: AppIcons.rotateCcw,
                        color: c.brick,
                        onPressed: sync.retry,
                      ),
                    if (onFullscreen != null)
                      UIconButton(
                        key: const ValueKey('projector-fullscreen'),
                        tooltip: AppLocalizations.of(context).projectorFullscreen,
                        icon: AppIcons.maximize,
                        color: c.muted,
                        onPressed: onFullscreen,
                      ),
                    if (trailing != null) ...[const SizedBox(width: 12), trailing!],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
