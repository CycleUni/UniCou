import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/theme.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/projector_chrome.dart';
import '../../shared/widgets/projector_countdown.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import 'peer_console.dart' show peerResultsPollInterval;
import 'peer_models.dart';
import 'peer_repository.dart';
import 'peer_results_view.dart';

/// T-PEER-03/04 projector: who is presenting (big), how many rated, and the ranking. Reviewer names
/// and comments never go on the projector (`hide_reviewers`).
class PeerProjectorPage extends ConsumerStatefulWidget {
  const PeerProjectorPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<PeerProjectorPage> createState() => _PeerProjectorPageState();
}

class _PeerProjectorPageState extends ConsumerState<PeerProjectorPage> {
  Activity? _activity;
  PeerResults? _results;
  Timer? _poll;
  LiveController? _live;
  ProjectorSync _sync = const ProjectorSync();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final live = ref.read(liveProvider(widget.courseId).notifier);
      _live = live;
      live.setView('projector');
    });
    _refresh();
    _poll = Timer.periodic(peerResultsPollInterval, (_) {
      if (ref.read(liveProvider(widget.courseId)).activities[widget.activityId]?.isOpen ?? false) _refresh();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _live?.setView('console');
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final a = _activity ?? await ref.read(activitiesRepositoryProvider).get(widget.activityId);
      final r = await ref.read(peerRepositoryProvider).results(widget.activityId, hideReviewers: true);
      if (!mounted) return;
      setState(() {
        _activity = a;
        _results = r;
        _sync = _sync.ok();
      });
    } on Object {
      // Keep what is on screen (the next change refreshes) but say the data may be stale.
      if (mounted) setState(() => _sync = _sync.fail());
    }
  }

  void _onLive(LiveActivity? prev, LiveActivity? next) {
    if ((next == null && prev != null) || (next != null && prev?.peer?['targets'] != next.peer?['targets'])) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final live = ref.watch(liveProvider(widget.courseId));
    ref.listen<LiveActivity?>(liveProvider(widget.courseId).select((s) => s.activities[widget.activityId]), _onLive);
    final a = _activity;
    final r = _results;
    final liveAct = live.activities[widget.activityId];
    final livePeer = liveAct?.peer == null ? null : LivePeer.fromJson(liveAct!.peer!);
    final phase = liveAct?.phase ?? r?.phase ?? a?.status ?? 'open';
    final endsAt = liveAct?.endsAt ?? a?.endsAt;
    final presenting = livePeer?.targets ?? r?.currentTargets ?? const <PeerTarget>[];
    // The room sees this screen: the ranking (and with it every score) only comes after the rating ended,
    // and a member of an intra-group ranking is "Member n", never a name.
    final showRanking = phase == 'closed';
    return ProjectorMode(
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final c = context.appColors;
          return UPage(
            backgroundColor: theme.scaffoldBackgroundColor,
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(40, 16, 40, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ProjectorTopBar(
                      courseId: widget.courseId,
                      title: a?.title,
                      sync: _sync,
                      trailing: phase == 'open' && endsAt != null
                          ? ProjectorCountdown(
                              key: ValueKey('cd-$endsAt'),
                              endsAt: endsAt,
                              offsetMs: live.offsetMs,
                              style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
                            )
                          : Text(
                              actStatusLabel(l10n, phase),
                              key: const ValueKey('projector-phase'),
                              style: theme.textTheme.titleLarge?.copyWith(color: c.brick),
                            ),
                    ),
                    Expanded(
                      child: r == null
                          ? const ULoading()
                          : ListView(
                              padding: const EdgeInsets.only(top: 16),
                              children: [
                                if (phase == 'open' && !r.isIntra)
                                  Text(
                                    presenting.isEmpty
                                        ? l10n.peerNoTargets
                                        : l10n.peerPresentingNow(presenting.map((t) => t.groupName).join('、')),
                                    key: const ValueKey('projector-presenting'),
                                    style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                const SizedBox(height: 8),
                                Text(
                                  l10n.peerReviewerCount(r.reviewerCount),
                                  key: const ValueKey('projector-reviewers'),
                                  style: theme.textTheme.titleLarge?.copyWith(color: c.muted),
                                ),
                                const SizedBox(height: 24),
                                if (showRanking)
                                  PeerResultsView(results: r, large: true, inline: true)
                                else
                                  Text(
                                    l10n.peerProjectorResultsLater,
                                    key: const ValueKey('projector-peer-later'),
                                    style: theme.textTheme.headlineSmall?.copyWith(color: c.muted),
                                  ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
