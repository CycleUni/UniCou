import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/countdown.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider;

/// The 30-second pulse (SDD §22.57), next to the class feedback: `…/live-feedback/pulse[/end|/mine]`.
class PulseRepository {
  PulseRepository(this._api);
  final ApiClient _api;

  Future<LivePulse> start(String cid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/live-feedback/pulse', data: const <String, Object?>{});
    return LivePulse.fromJson(res.data!);
  });

  Future<LivePulse> end(String cid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/live-feedback/pulse/end', data: const <String, Object?>{});
    return LivePulse.fromJson(res.data!);
  });

  Future<LivePulse> answer(String cid, Map<String, String> choices) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/courses/$cid/live-feedback/pulse/mine', data: choices);
    return LivePulse.fromJson(res.data!);
  });
}

final pulseRepositoryProvider = Provider<PulseRepository>((ref) => PulseRepository(ref.watch(apiClientProvider)));

String pulseAxisLabel(AppLocalizations l10n, String axis) => switch (axis) {
  'understanding' => l10n.pulseAxisUnderstanding,
  'pace' => l10n.pulseAxisPace,
  _ => l10n.pulseAxisVolume,
};

String pulseChoiceLabel(AppLocalizations l10n, String axis, String choice) => switch ((axis, choice)) {
  ('understanding', 'clear') => l10n.pulseClear,
  ('understanding', 'partly') => l10n.pulsePartly,
  ('understanding', _) => l10n.pulseLost,
  ('pace', 'slow') => l10n.pulseSlow,
  ('pace', 'fast') => l10n.pulseFast,
  ('volume', 'quiet') => l10n.pulseQuiet,
  ('volume', 'loud') => l10n.pulseLoud,
  _ => l10n.pulseOk,
};

String pulseAlertText(AppLocalizations l10n, String alert, PulseResult r) => switch (alert) {
  'reteach' => l10n.pulseAlertReteach(r.share('understanding', 'lost') ?? 0),
  'slow_down' => l10n.pulseAlertSlowDown(r.share('pace', 'fast') ?? 0),
  'speed_up' => l10n.pulseAlertSpeedUp(r.share('pace', 'slow') ?? 0),
  'louder' => l10n.pulseAlertLouder(r.share('volume', 'quiet') ?? 0),
  _ => l10n.pulseAlertQuieter(r.share('volume', 'loud') ?? 0),
};

// ── student ──────────────────────────────────────────

/// Three rows of three choices, shown only while a pulse runs. The third tap sends it.
class StudentPulseCard extends ConsumerStatefulWidget {
  const StudentPulseCard({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<StudentPulseCard> createState() => _StudentPulseCardState();
}

class _StudentPulseCardState extends ConsumerState<StudentPulseCard> {
  final Map<String, String> _choices = {};
  int _round = 0;
  bool _busy = false;
  Timer? _over;

  @override
  void dispose() {
    _over?.cancel();
    super.dispose();
  }

  Future<void> _pick(String axis, String choice) async {
    setState(() => _choices[axis] = choice);
    if (_choices.length < pulseAxes.length || _busy) return;
    setState(() => _busy = true);
    try {
      final p = await ref.read(pulseRepositoryProvider).answer(widget.courseId, Map.of(_choices));
      ref.read(liveProvider(widget.courseId).notifier).recordPulse(p);
    } on Object catch (e) {
      // The choices stay: tapping one again retries.
      if (mounted) showToast(context, ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final live = ref.watch(liveProvider(widget.courseId));
    final p = live.pulse;
    final now = live.serverNow();
    _over?.cancel();
    if (!p.runningAt(now)) return const SizedBox.shrink();
    // Gone when the time is up, even if the closing push is late.
    _over = Timer(Duration(milliseconds: p.endsAt! - now + 50), () => mounted ? setState(() {}) : null);
    if (_round != p.round) {
      _round = p.round;
      _choices.clear();
    }
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      key: const ValueKey('pulse-card'),
      decoration: BoxDecoration(
        color: c.card,
        border: Border(top: BorderSide(color: c.brick, width: 2)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: p.answered
            ? Semantics(
                liveRegion: true,
                container: true,
                child: Text(l10n.pulseSent, key: const ValueKey('pulse-sent'), style: text.titleSmall),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(l10n.pulseStudentTitle, style: text.titleSmall)),
                      Countdown(key: ValueKey('pulse-countdown-${p.round}'), endsAt: p.endsAt!, offsetMs: live.offsetMs),
                    ],
                  ),
                  for (final axis in pulseAxes.entries) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        SizedBox(width: 56, child: Text(pulseAxisLabel(l10n, axis.key), style: text.bodySmall)),
                        for (final choice in axis.value)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: UChip(
                                key: ValueKey('pulse-${axis.key}-$choice'),
                                label: pulseChoiceLabel(l10n, axis.key, choice),
                                selected: _choices[axis.key] == choice,
                                showCheck: false,
                                expand: true,
                                onSelected: _busy ? null : (_) => _pick(axis.key, choice),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}

// ── staff console ────────────────────────────────────

/// The round whose result the teacher put away, by course.
final pulseHiddenProvider = NotifierProvider.family<PulseHidden, int, String>(PulseHidden.new);

class PulseHidden extends Notifier<int> {
  PulseHidden(String _);

  @override
  int build() => 0;

  void hide(int round) => state = round;
}

/// Starts a pulse from the class page. The 30 seconds count at once; the response confirms the round, a failure takes it back
/// and says why.
Future<void> startPulse(BuildContext context, WidgetRef ref, String courseId) async {
  final live = ref.read(liveProvider(courseId).notifier);
  final repo = ref.read(pulseRepositoryProvider);
  final state = ref.read(liveProvider(courseId));
  final prev = state.pulse;
  final toast = UToaster.of(context);
  final l10n = AppLocalizations.of(context);
  live.recordPulse(prev.copyWith(round: prev.round + 1, endsAt: state.serverNow() + 30000, responders: 0));
  try {
    live.recordPulse(await repo.start(courseId));
  } on Object catch (e) {
    live.recordPulse(prev);
    toast.show(ErrorCodeMapper.text(l10n, e));
  }
}

/// The survey while it runs, then its result until it is put away: a line of its own, for it does not wait.
class PulseStrip extends ConsumerWidget {
  const PulseStrip({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(liveProvider(courseId).select((s) => s.pulse));
    final result = p.results.lastOrNull;
    final shown = p.endsAt != null || (result != null && result.round != ref.watch(pulseHiddenProvider(courseId)));
    if (!shown || ref.watch(courseArchivedProvider(courseId))) return const SizedBox.shrink();
    final c = context.appColors;
    return DecoratedBox(
      key: const ValueKey('pulse-strip'),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: c.line, width: context.ui.lineWidth),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(AppIcons.timer, size: AppIconSize.sm, color: c.inkSoft),
                const SizedBox(width: 8),
                Expanded(child: Text(AppLocalizations.of(context).pulseButton, style: Theme.of(context).textTheme.titleSmall)),
              ],
            ),
            PulsePanel(courseId: courseId),
          ],
        ),
      ),
    );
  }
}

/// Under the feedback row: the count while a pulse runs, then what the last one said. Totals only.
class PulsePanel extends ConsumerStatefulWidget {
  const PulsePanel({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<PulsePanel> createState() => _PulsePanelState();
}

class _PulsePanelState extends ConsumerState<PulsePanel> {
  bool _busy = false;

  Future<void> _end() async {
    if (_busy) return;
    final live = ref.read(liveProvider(widget.courseId).notifier);
    final prev = ref.read(liveProvider(widget.courseId)).pulse;
    setState(() => _busy = true);
    // Optimistic: the countdown stops at once; the response brings the result, a failure
    // restores the running pulse with a toast.
    live.recordPulse(prev.copyWith(clearEndsAt: true));
    try {
      final p = await ref.read(pulseRepositoryProvider).end(widget.courseId);
      live.recordPulse(p);
    } on Object catch (e) {
      live.recordPulse(prev);
      if (mounted) showToast(context, ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final live = ref.watch(liveProvider(widget.courseId));
    final p = live.pulse;
    if (p.endsAt != null) {
      return Padding(
        key: const ValueKey('pulse-running'),
        padding: const EdgeInsets.fromLTRB(0, 4, 12, 8),
        child: Row(
          children: [
            Countdown(key: ValueKey('pulse-console-${p.round}'), endsAt: p.endsAt!, offsetMs: live.offsetMs, style: text.titleLarge),
            const SizedBox(width: 12),
            Expanded(
              child: Semantics(liveRegion: true, child: Text(l10n.pulseCollecting(p.responders), style: text.titleMedium)),
            ),
            UButton.secondary(key: const ValueKey('pulse-end'), onPressed: _busy ? null : _end, label: Text(l10n.pulseEndNow)),
          ],
        ),
      );
    }
    final r = p.results.lastOrNull;
    if (r == null || r.round == ref.watch(pulseHiddenProvider(widget.courseId))) return const SizedBox.shrink();
    final lost = [
      for (final x in p.results)
        if (x.share('understanding', 'lost') case final s?) '$s%',
    ];
    return Padding(
      key: const ValueKey('pulse-result'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(l10n.pulseResultCount(r.responders), style: text.bodySmall?.copyWith(color: c.muted)),
              ),
              UIconButton(
                key: const ValueKey('pulse-hide'),
                tooltip: l10n.pulseHide,
                icon: AppIcons.x,
                onPressed: () => ref.read(pulseHiddenProvider(widget.courseId).notifier).hide(r.round),
              ),
            ],
          ),
          if (r.counts == null)
            Semantics(liveRegion: true, container: true, child: Text(l10n.pulseTooFew(r.responders), key: const ValueKey('pulse-too-few')))
          else ...[
            // The verdict is announced when a round's result arrives.
            Semantics(
              liveRegion: true,
              container: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (r.alerts.isEmpty)
                    Text(
                      l10n.pulseAllFine,
                      key: const ValueKey('pulse-fine'),
                      style: text.titleMedium?.copyWith(color: c.success),
                    )
                  else
                    for (final a in r.alerts)
                      Text(
                        pulseAlertText(l10n, a, r),
                        key: ValueKey('pulse-alert-$a'),
                        style: text.titleMedium?.copyWith(color: c.danger, fontWeight: FontWeight.w700),
                      ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            for (final axis in pulseAxes.entries)
              Text(
                '${pulseAxisLabel(l10n, axis.key)} · ${[for (final k in axis.value) '${pulseChoiceLabel(l10n, axis.key, k)} ${r.share(axis.key, k)}%'].join(' · ')}',
                style: text.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            if (lost.length > 1) Text(l10n.pulseTrend(lost.join(' → ')), key: const ValueKey('pulse-trend')),
          ],
        ],
      ),
    );
  }
}
