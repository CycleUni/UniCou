import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/breakpoints.dart';
import '../../core/layout/two_panes.dart';
import '../../core/network/retry_policy.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paper/paper.dart';
import '../../shared/projector/projector_window_button.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/updates_stopped.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../live/activity_actions.dart';
import '../live/class_tools.dart';
import '../live/stop_bar.dart';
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
  const PeerConsole({
    super.key,
    required this.courseId,
    required this.activity,
    this.onDone,
    this.scrollHeader = const [],
    this.scrollFooter = const [],
  });
  final String courseId;
  final Activity activity;
  final VoidCallback? onDone;

  /// Strips above the console that scroll with it on one-pane widths (empty on two panes, where
  /// the caller keeps them fixed above the columns).
  final List<Widget> scrollHeader;

  /// Strips under its last section, likewise.
  final List<Widget> scrollFooter;

  @override
  ConsumerState<PeerConsole> createState() => _PeerConsoleState();
}

class _PeerConsoleState extends ConsumerState<PeerConsole> {
  final _targetsPanel = GlobalKey();
  final _resultsPanel = GlobalKey();
  final _stopButton = GlobalKey();

  PeerResults? _results;
  bool _hideReviewers = false;

  /// Inter mode: several groups may present at once; off = picking one replaces the others.
  bool _multi = false;
  bool? _allowRevise;
  Set<String>? _pending;

  /// Busy per action (`stop`, `targets`, `extend`, …), never one lock for the whole console.
  final Set<String> _busy = {};
  Object? _error;
  late final _poll = PollLoop(
    delays: const [peerResultsPollInterval],
    poll: () async {
      final live = ref.read(liveProvider(widget.courseId)).activities[_aid];
      if (live?.isOpen ?? false) await _read();
    },
    onStopped: () => mounted ? setState(() {}) : null,
  );
  bool _loading = false;
  bool _dirty = false;

  String get _aid => widget.activity.id;
  PeerRepository get _peer => ref.read(peerRepositoryProvider);
  ActivitiesRepository get _repo => ref.read(activitiesRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _loadResults();
    _poll.start();
  }

  @override
  void didUpdateWidget(PeerConsole old) {
    super.didUpdateWidget(old);
    if (old.activity.status != widget.activity.status || old.activity.runNo != widget.activity.runNo) _loadResults();
  }

  @override
  void dispose() {
    _poll.stop();
    super.dispose();
  }

  /// Coalesced: one request in flight, one more queued.
  Future<void> _loadResults() async {
    try {
      await _read();
    } on Object {
      // Shown by the page while it has no results; else the last ones stay.
    }
  }

  void _retry() {
    setState(() => _error = null);
    _poll.retry();
  }

  Future<void> _read() async {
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
      rethrow;
    } finally {
      _loading = false;
    }
  }

  Future<void> _run(Future<void> Function() action, {String name = 'peer'}) async {
    if (_busy.contains(name)) return;
    setState(() {
      _busy.add(name);
      _error = null;
    });
    try {
      await action();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy.remove(name));
    }
  }

  /// Non-blocking stop: register the pending settlement and flip to closing in the same frame;
  /// the console unlocks (results / refresh / projector stay usable) while settlement finishes
  /// behind it, or shows a settlement-failed state with a retry in the controls row.
  Future<void> _stop() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: l10n.liveStopConfirmTitle,
      message: l10n.liveStopConfirmMessage,
      confirmLabel: l10n.liveStop,
      destructive: true,
    );
    if (!ok || !mounted) return;
    unawaited(
      ref
          .read(liveProvider(widget.courseId).notifier)
          .stopEntity(kind: 'activity', id: _aid, title: widget.activity.title, closeCall: () => _repo.close(_aid)),
    );
  }

  /// Replaces the whole set of reviewable groups (switching groups requires canceling the previous one first: the server closes the dropped ones).
  Future<void> _setTargets(Set<String> ids) => _run(name: 'targets', () async {
    // Optimistic: the chips flip at once; a failure drops the overlay back to the server's set
    // and the error banner says why.
    setState(() => _pending = ids);
    try {
      await _peer.setTargets(_aid, ids.toList());
    } finally {
      if (mounted) setState(() => _pending = null);
    }
    unawaited(_loadResults());
  });

  Future<void> _patch(Future<Map<String, dynamic>> Function() call, {String name = 'patch'}) => _run(name: name, () async {
    final s = await call();
    if (mounted && s['allow_revise'] is bool) setState(() => _allowRevise = s['allow_revise'] as bool);
  });

  Future<void> _setAllowRevise(bool v) async {
    final before = _allowRevise;
    setState(() => _allowRevise = v);
    await _patch(() => _repo.patchLive(_aid, allowRevise: v), name: 'allow-revise');
    if (mounted && _error != null) setState(() => _allowRevise = before);
  }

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
    // In the order they were made (ids are time-ordered), not by rank: the results arrive ranked, and a chip must not move under the finger as scores come in.
    final groups = [...?results?.groups]..sort((x, y) => x.groupId.compareTo(y.groupId));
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

    final controlsRow = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (open) ...[
          KeyedSubtree(
            key: _stopButton,
            child: UButton.danger(
              key: const ValueKey('live-stop'),
              onPressed: _busy.contains('stop') ? null : _stop,
              icon: AppIcons.square,
              label: Text(l10n.liveStop),
            ),
          ),
          // On an untimed review it would start a countdown instead.
          if (endsAt != null)
            UButton.secondary(
              key: const ValueKey('live-extend-60'),
              onPressed: _busy.contains('extend') ? null : () => _patch(() => _repo.patchLive(_aid, extendSec: 60), name: 'extend'),
              label: Text(l10n.liveExtend(60)),
            ),
          UChip(
            key: const ValueKey('live-allow-revise'),
            label: l10n.actAllowRevise,
            selected: allowRevise,
            onSelected: _busy.contains('allow-revise') ? null : _setAllowRevise,
          ),
        ],
        if (phase == 'closed' || phase == 'ready')
          UButton(
            key: const ValueKey('live-reopen'),
            onPressed: _busy.contains('reopen') ? null : () => _run(name: 'reopen', () => _repo.open(_aid)),
            icon: phase == 'ready' ? AppIcons.play : AppIcons.rotateCcw,
            label: Text(phase == 'ready' ? l10n.actPlay : l10n.actReplay),
          ),
        if (phase == 'closed' && widget.onDone != null)
          UButton.quiet(key: const ValueKey('console-done'), onPressed: widget.onDone, icon: AppIcons.check, label: Text(l10n.liveDone)),
        if (settling && liveState.settlementFor('activity', _aid)?.failed != true)
          Text(l10n.actStatusSettling, key: const ValueKey('live-settling')),
        if (liveState.settlementFor('activity', _aid)?.failed == true) ...[
          Text(l10n.actStatusSettleFailed, key: const ValueKey('live-settle-failed')),
          UButton.secondary(
            key: const ValueKey('live-retry-settle'),
            onPressed: () => unawaited(ref.read(liveProvider(widget.courseId).notifier).retrySettlement(_aid, title: a.title)),
            icon: AppIcons.refreshCw,
            label: Text(l10n.retry),
          ),
        ],
        if (!a.anonymous)
          UChip(
            key: const ValueKey('peer-hide-reviewers'),
            label: l10n.peerHideReviewers,
            selected: _hideReviewers,
            onSelected: (v) {
              setState(() => _hideReviewers = v);
              _loadResults();
            },
          ),
        UButton.secondary(key: const ValueKey('peer-refresh'), onPressed: _loadResults, icon: AppIcons.refreshCw, label: Text(l10n.reload)),
        UButton.secondary(
          key: const ValueKey('live-projector'),
          onPressed: () => context.push('/courses/${widget.courseId}/live/$_aid/peer-projector'),
          icon: AppIcons.presentation,
          label: Text(l10n.liveProjector),
        ),
        if (ref.watch(projectorWindowAvailableProvider))
          ProjectorWindowButton(
            key: const ValueKey('live-projector-window'),
            location: '/courses/${widget.courseId}/live/$_aid/peer-projector',
          ),
        // This console has no draw of its own.
        OtherToolsButton(courseId: widget.courseId, draw: true),
      ],
    );

    // Clearing the records cannot be taken back: apart from the other buttons, in red.
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        controlsRow,
        if (phase == 'closed') ...[
          const SizedBox(height: 12),
          UButton(
            key: const ValueKey('live-reset'),
            variant: UButtonVariant.dangerQuiet,
            onPressed: _busy.contains('reset') ? null : _reset,
            icon: AppIcons.rotateCcw,
            label: Text(l10n.liveReset),
          ),
        ],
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
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final g in groups)
                    UChip(
                      key: ValueKey('peer-target-${g.groupId}'),
                      label: g.groupName,
                      selected: current.contains(g.groupId),
                      onSelected: _busy.contains('targets')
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
                    UChip(
                      key: const ValueKey('peer-multi'),
                      label: l10n.peerMultiTargets,
                      selected: _multi,
                      onSelected: (v) => setState(() => _multi = v),
                    ),
                  UButton.quiet(
                    key: const ValueKey('peer-open-all'),
                    onPressed: _busy.contains('targets') || groups.isEmpty ? null : () => _setTargets({for (final g in groups) g.groupId}),
                    label: Text(l10n.peerOpenAll),
                  ),
                  UButton.quiet(
                    key: const ValueKey('peer-close-all'),
                    onPressed: _busy.contains('targets') || current.isEmpty ? null : () => _setTargets(const {}),
                    label: Text(l10n.peerCloseAll),
                  ),
                ],
              ),
            ],
          )
        : const SizedBox.shrink();

    final resultsView = results == null
        ? const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: USpinner()),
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
          if (_poll.stopped) UpdatesStopped(onRetry: _retry),
        ],
      ),
    );
    final resultsTitle = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Text(l10n.peerResults, style: theme.textTheme.titleSmall),
    );
    // The panels keep their state when the window changes between one and two panes.
    final targetsPanel = KeyedSubtree(key: _targetsPanel, child: targets);
    final resultsPanel = KeyedSubtree(key: _resultsPanel, child: resultsView);
    final two = WindowSize.fitsPanesUnderHead(context);
    // Not a lazy list: a panel below the screen would lose its state when the window changes to one column.
    return StopWithinReach(
      stop: _stopButton,
      bar: open ? (context) => StopBar(count: l10n.peerReviewerCount(reviewers), onStop: _busy.contains('stop') ? null : _stop) : null,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 24).clearOfBottom(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...widget.scrollHeader,
            top,
            if (two) ...[
              const RuleDivider(height: 1),
              TwoPanes(
                secondFlex: 2,
                first: Padding(padding: const EdgeInsets.all(16), child: targetsPanel),
                second: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [resultsTitle, resultsPanel]),
              ),
            ] else ...[
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: targetsPanel),
              const SizedBox(height: 16),
              resultsTitle,
              resultsPanel,
            ],
            ...widget.scrollFooter,
          ],
        ),
      ),
    );
  }
}
