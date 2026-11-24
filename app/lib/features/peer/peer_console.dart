import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paper/paper.dart';
import '../../shared/widgets/countdown.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../live/activity_actions.dart';
import 'peer_models.dart';
import 'peer_repository.dart';
import 'peer_results_view.dart';

/// Reviews are not pushed to staff: the console re-reads the results this often while open.
const peerResultsPollInterval = Duration(seconds: 5);

String peerModeLabel(AppLocalizations l10n, String mode) => mode == 'intra' ? l10n.peerModeIntra : l10n.peerModeInter;

/// T-PEER-03/04 staff console for one peer review: the groups open for rating (inter: the presenting
/// group(s), switched live; intra: every group starts open), live reviewer count, stop / extend / replay,
/// and the results with ranking, averages and comments (reviewer names hideable; never for anonymous).
class PeerConsole extends ConsumerStatefulWidget {
  const PeerConsole({super.key, required this.courseId, required this.activity, this.onDone});
  final String courseId;
  final Activity activity;
  final VoidCallback? onDone;

  @override
  ConsumerState<PeerConsole> createState() => _PeerConsoleState();
}

class _PeerConsoleState extends ConsumerState<PeerConsole> {
  PeerResults? _results;
  bool _hideReviewers = false;

  /// Inter mode: several groups may present at once; off = picking one replaces the others.
  bool _multi = false;
  bool? _allowRevise;
  Set<String>? _pending;
  bool _busy = false;
  Object? _error;
  Timer? _poll;
  bool _loading = false;
  bool _dirty = false;

  String get _aid => widget.activity.id;
  PeerRepository get _peer => ref.read(peerRepositoryProvider);
  ActivitiesRepository get _repo => ref.read(activitiesRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _loadResults();
    _poll = Timer.periodic(peerResultsPollInterval, (_) {
      final live = ref.read(liveProvider(widget.courseId)).activities[_aid];
      if (live?.isOpen ?? false) _loadResults();
    });
  }

  @override
  void didUpdateWidget(PeerConsole old) {
    super.didUpdateWidget(old);
    if (old.activity.status != widget.activity.status || old.activity.runNo != widget.activity.runNo) _loadResults();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  /// Coalesced: one request in flight, one more queued.
  Future<void> _loadResults() async {
    if (_loading) {
      _dirty = true;
      return;
    }
    _loading = true;
    try {
      do {
        _dirty = false;
        final r = await _peer.results(_aid, hideReviewers: _hideReviewers);
        if (!mounted) return;
        setState(() => _results = r);
      } while (_dirty && mounted);
    } on Object catch (e) {
      if (mounted && _results == null) setState(() => _error = e);
    } finally {
      _loading = false;
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Replaces the whole set of reviewable groups (換組須先取消上一組: the server closes the dropped ones).
  Future<void> _setTargets(Set<String> ids) => _run(() async {
    setState(() => _pending = ids);
    try {
      await _peer.setTargets(_aid, ids.toList());
    } finally {
      if (mounted) setState(() => _pending = null);
    }
    unawaited(_loadResults());
  });

  Future<void> _patch(Future<Map<String, dynamic>> Function() call) => _run(() async {
    final s = await call();
    if (mounted && s['allow_revise'] is bool) setState(() => _allowRevise = s['allow_revise'] as bool);
  });

  Future<void> _reset() async {
    final reset = await confirmResetActivity(context, ref, _aid);
    if (reset == null || !mounted) return;
    setState(() => _results = null);
    unawaited(_loadResults());
  }

  void _onLive(LiveActivity? prev, LiveActivity? next) {
    // Settled: results now come from D1; targets switched: who is presenting changed.
    if (next == null && prev != null) _loadResults();
    if (next != null && prev?.peer?['targets'] != next.peer?['targets']) _loadResults();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final liveState = ref.watch(liveProvider(widget.courseId));
    ref.listen<LiveActivity?>(liveProvider(widget.courseId).select((s) => s.activities[_aid]), _onLive);
    final a = widget.activity;
    final liveAct = liveState.activities[_aid];
    final livePeer = liveAct?.peer == null ? null : LivePeer.fromJson(liveAct!.peer!);
    final results = _results;
    final phase = liveAct?.phase ?? a.status;
    final open = phase == 'open';
    final settling = settlingStatuses.contains(phase);
    final mode = livePeer?.mode ?? results?.mode ?? a.peer?.mode ?? 'inter';
    final endsAt = liveAct?.endsAt ?? a.endsAt;
    final allowRevise = _allowRevise ?? liveAct?.allowRevise ?? a.allowRevise;
    final current = _pending ?? {for (final t in livePeer?.targets ?? results?.currentTargets ?? const <PeerTarget>[]) t.groupId};
    final groups = results?.groups ?? const <PeerTarget>[];
    final reviewers = results?.reviewerCount ?? livePeer?.reviewerCount ?? 0;

    final header = Wrap(
      spacing: 16,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(a.title, style: theme.textTheme.titleLarge),
        PaperTag(
          actStatusLabel(l10n, phase),
          key: const ValueKey('live-phase'),
          variant: phase == 'open' ? PaperTagVariant.brick : PaperTagVariant.normal,
        ),
        PaperTag(peerModeLabel(l10n, mode), key: const ValueKey('peer-mode-chip'), icon: actTypeIcon('peer')),
        if (a.anonymous) PaperTag(l10n.actAnonymousShort),
        if (open)
          endsAt == null
              ? Text(l10n.actNoLimit, key: const ValueKey('no-limit'))
              : Countdown(key: ValueKey('cd-$endsAt'), endsAt: endsAt, offsetMs: liveState.offsetMs, style: theme.textTheme.headlineMedium),
        Text(l10n.peerReviewerCount(reviewers), key: const ValueKey('peer-reviewer-count'), style: theme.textTheme.titleMedium),
      ],
    );

    final controls = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (open) ...[
          FilledButton.icon(
            key: const ValueKey('live-stop'),
            style: FilledButton.styleFrom(backgroundColor: theme.colorScheme.error),
            onPressed: _busy ? null : () => _run(() => _repo.close(_aid)),
            icon: const Icon(Icons.stop),
            label: Text(l10n.liveStop),
          ),
          OutlinedButton(
            key: const ValueKey('live-extend-60'),
            onPressed: _busy ? null : () => _patch(() => _repo.patchLive(_aid, extendSec: 60)),
            child: Text(l10n.liveExtend(60)),
          ),
          FilterChip(
            key: const ValueKey('live-allow-revise'),
            label: Text(l10n.actAllowRevise),
            selected: allowRevise,
            onSelected: _busy ? null : (v) => _patch(() => _repo.patchLive(_aid, allowRevise: v)),
          ),
        ],
        if (phase == 'closed' || phase == 'ready')
          FilledButton.icon(
            key: const ValueKey('live-reopen'),
            onPressed: _busy ? null : () => _run(() => _repo.open(_aid)),
            icon: Icon(phase == 'ready' ? Icons.play_arrow : Icons.replay),
            label: Text(phase == 'ready' ? l10n.actPlay : l10n.actReplay),
          ),
        if (phase == 'closed')
          OutlinedButton.icon(
            key: const ValueKey('live-reset'),
            onPressed: _busy ? null : _reset,
            icon: const Icon(Icons.restart_alt),
            label: Text(l10n.liveReset),
          ),
        if (phase == 'closed' && widget.onDone != null)
          TextButton.icon(
            key: const ValueKey('console-done'),
            onPressed: widget.onDone,
            icon: const Icon(Icons.done),
            label: Text(l10n.liveDone),
          ),
        if (settling) Text(l10n.actStatusSettling, key: const ValueKey('live-settling')),
        if (!a.anonymous)
          FilterChip(
            key: const ValueKey('peer-hide-reviewers'),
            label: Text(l10n.peerHideReviewers),
            selected: _hideReviewers,
            onSelected: (v) {
              setState(() => _hideReviewers = v);
              _loadResults();
            },
          ),
        OutlinedButton.icon(
          key: const ValueKey('peer-refresh'),
          onPressed: _loadResults,
          icon: const Icon(Icons.refresh),
          label: Text(l10n.reload),
        ),
        OutlinedButton.icon(
          key: const ValueKey('live-projector'),
          onPressed: () => context.push('/courses/${widget.courseId}/live/$_aid/peer-projector'),
          icon: const Icon(Icons.present_to_all),
          label: Text(l10n.liveProjector),
        ),
      ],
    );

    final targets = open
        ? Column(
            key: const ValueKey('peer-targets'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(mode == 'intra' ? l10n.peerOpenGroupsIntra : l10n.peerPresenting, style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Text(
                current.isEmpty ? l10n.peerNoTargets : l10n.peerTargetsHint,
                key: const ValueKey('peer-targets-hint'),
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final g in groups)
                    FilterChip(
                      key: ValueKey('peer-target-${g.groupId}'),
                      label: Text(g.groupName),
                      selected: current.contains(g.groupId),
                      onSelected: _busy
                          ? null
                          : (v) => _setTargets(
                              mode == 'inter' && v && !_multi
                                  ? {g.groupId}
                                  : (v ? {...current, g.groupId} : ({...current}..remove(g.groupId))),
                            ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (mode == 'inter')
                    FilterChip(
                      key: const ValueKey('peer-multi'),
                      label: Text(l10n.peerMultiTargets),
                      selected: _multi,
                      onSelected: (v) => setState(() => _multi = v),
                    ),
                  TextButton(
                    key: const ValueKey('peer-open-all'),
                    onPressed: _busy || groups.isEmpty ? null : () => _setTargets({for (final g in groups) g.groupId}),
                    child: Text(l10n.peerOpenAll),
                  ),
                  TextButton(
                    key: const ValueKey('peer-close-all'),
                    onPressed: _busy || current.isEmpty ? null : () => _setTargets(const {}),
                    child: Text(l10n.peerCloseAll),
                  ),
                ],
              ),
            ],
          )
        : const SizedBox.shrink();

    final resultsView = results == null
        ? const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        : PeerResultsView(results: results, inline: true);

    final top = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 8),
          controls,
          ErrorBanner(error: _error),
        ],
      ),
    );
    final resultsTitle = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Text(l10n.peerResults, style: theme.textTheme.titleSmall),
    );
    if (WindowSize.of(context).showsTwoPanes) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          top,
          const Divider(height: 1),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: targets),
                ),
                const VerticalDivider(width: 1),
                Expanded(flex: 2, child: ListView(children: [resultsTitle, resultsView])),
              ],
            ),
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        top,
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: targets),
        const Divider(height: 32),
        resultsTitle,
        resultsView,
      ],
    );
  }
}
