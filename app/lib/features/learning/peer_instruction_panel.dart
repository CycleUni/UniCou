import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/reload_gate.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/countdown.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_models.dart';
import 'calibration_dialog.dart';
import 'learning_repository.dart';
import 'rounds_chart.dart';

/// Peer instruction applies to one choice question answered by each student on their own (SDD §22.49).
bool supportsPeerInstruction(Activity a) =>
    !a.isMultiItem && !a.isExam && !a.isPeer && !a.isGroup && (a.item?.isChoice ?? false) && !(a.item?.isImage ?? false);

/// The console's peer-instruction tools: confidence, the discussion between two votes, the transfer question, and
/// what the class did with them. Totals only, never who answered what.
class PeerInstructionPanel extends ConsumerStatefulWidget {
  const PeerInstructionPanel({
    super.key,
    required this.courseId,
    required this.activity,
    required this.phase,
    required this.discussionEndsAt,
    required this.offsetMs,
    required this.revision,
    required this.answers,
    this.showCorrect = true,
  });

  final String courseId;
  final Activity activity;
  final String phase;
  final int? discussionEndsAt;
  final int offsetMs;

  /// Changes whenever the live state moved: the report is read again at once.
  final Object revision;

  /// Changes whenever the answers did: read again too, at most every few seconds.
  final Object answers;

  /// Off while the screen may not give the key away: the marked option and every count of right and wrong stay out.
  final bool showCorrect;

  @override
  ConsumerState<PeerInstructionPanel> createState() => _PeerInstructionPanelState();
}

class _PeerInstructionPanelState extends ConsumerState<PeerInstructionPanel> {
  LearningReport? _report;
  Object? _error;
  bool _busy = false;
  Object? _loadError;
  late final _reload = ReloadGate(_load, steadyGap: const Duration(seconds: 10));
  int _seconds = 120;

  String get _aid => widget.activity.id;
  LearningRepository get _repo => ref.read(learningRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _reload.now();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reload.paused = !TickerMode.valuesOf(context).enabled;
  }

  @override
  void dispose() {
    _reload.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(PeerInstructionPanel old) {
    super.didUpdateWidget(old);
    if (old.revision != widget.revision) {
      _reload.now();
    } else if (old.answers != widget.answers) {
      _reload.poke();
    }
  }

  Future<void> _load() async {
    try {
      final r = await _repo.report(_aid);
      if (!mounted) return;
      setState(() {
        _report = r;
        _loadError = null;
      });
    } on Object catch (e) {
      // Keep the last report; the next change retries. Without one, a button does.
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _act(Future<void> Function() call) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await call();
      await _reload.now();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickTransfer() async {
    final l10n = AppLocalizations.of(context);
    final load = ref.read(activitiesRepositoryProvider).list(widget.courseId, status: 'ready');
    // SDD §22.57.2: likely verification questions first; without the decision card there are none.
    final suggested = ref.read(appConfigProvider).decisionCardEnabled
        ? _repo.transferSuggestions(_aid).catchError((Object _) => <TransferSuggestion>[])
        : Future.value(<TransferSuggestion>[]);
    final both = load.then((list) async => (list, await suggested));
    final picked = await showUDialog<String>(
      context: context,
      builder: (context) => UDialog(
        title: Text(l10n.learnTransferPick),
        scrollable: true,
        content: FutureBuilder(
          future: both,
          builder: (context, s) {
            if (s.hasError) {
              return ErrorBanner(
                error: s.error,
                onRetry: () {
                  Navigator.of(context).pop();
                  _pickTransfer();
                },
              );
            }
            if (!s.hasData) return const ULoading();
            final (list, picks) = s.data!;
            final others = [
              for (final a in list.items)
                if (a.id != _aid && (a.kind == 'question' || a.kind == 'quick') && !picks.any((p) => p.activityId == a.id)) a,
            ];
            if (others.isEmpty && picks.isEmpty) return Text(l10n.learnTransferNone);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (picks.isNotEmpty) Text(l10n.decisionSuggested, style: Theme.of(context).textTheme.titleSmall),
                for (final p in picks)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: UObjectRow(
                      key: ValueKey('suggested-${p.activityId}'),
                      title: Text(p.title),
                      subtitle: Text(
                        p.sharedMisconceptions > 0
                            ? l10n.decisionSharedIdea
                            : p.sharedTags > 0
                            ? l10n.decisionSharedTag
                            : l10n.decisionSameFolder,
                      ),
                      onTap: () => Navigator.of(context).pop(p.activityId),
                    ),
                  ),
                if (picks.isNotEmpty) const SizedBox(height: 12),
                for (final a in others)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: UObjectRow(
                      key: ValueKey('transfer-${a.id}'),
                      title: Text(a.title),
                      onTap: () => Navigator.of(context).pop(a.id),
                    ),
                  ),
              ],
            );
          },
        ),
        actions: [UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel))],
      ),
    );
    if (picked != null && mounted) await _act(() => _repo.setTransfer(_aid, picked));
  }

  String _verdict(AppLocalizations l10n, String v) => switch (v) {
    'understood' => l10n.learnVerdictUnderstood,
    'needs_discussion' => l10n.learnVerdictDiscuss,
    'understood_after_discussion' => l10n.learnVerdictAfter,
    'not_understood' => l10n.learnVerdictNot,
    _ => l10n.learnVerdictFew,
  };

  @override
  Widget build(BuildContext context) {
    final r = _report;
    if (r == null) return ErrorBanner(error: _loadError, onRetry: _reload.now);
    if (!r.supported) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final open = widget.phase == 'open';
    final end = widget.discussionEndsAt;
    final discussing = open && end != null && DateTime.now().millisecondsSinceEpoch + widget.offsetMs < end;
    final canPush = r.transferId != null && r.transferStatus == 'ready' && (open || widget.phase == 'closed');
    final transferError = ErrorCodeMapper.fieldError(l10n, _error, 'transfer_activity_id');
    return UObjectCard(
      key: const ValueKey('peer-instruction'),
      margin: const EdgeInsets.only(top: 24),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.learnPanelTitle, style: text.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              UChip(
                key: const ValueKey('collect-confidence'),
                label: l10n.learnCollect,
                selected: r.confidence,
                onSelected: _busy ? null : (v) => _act(() => _repo.setConfidence(_aid, v)),
              ),
              UButton.quiet(
                key: const ValueKey('transfer-choose'),
                onPressed: _busy ? null : _pickTransfer,
                icon: AppIcons.pencil,
                label: Text(r.transferId == null ? l10n.learnTransferLink : l10n.learnTransferLinked(r.transferTitle ?? '')),
              ),
              if (r.transferId != null)
                UButton.quiet(
                  key: const ValueKey('transfer-remove'),
                  onPressed: _busy ? null : () => _act(() => _repo.setTransfer(_aid, null)),
                  label: Text(l10n.learnTransferRemove),
                ),
            ],
          ),
          if (open && !r.twoRounds && !widget.activity.revealed && end == null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                UButton(
                  key: const ValueKey('start-discussion'),
                  onPressed: _busy ? null : () => _act(() => _repo.startDiscussion(_aid, seconds: _seconds)),
                  icon: AppIcons.users,
                  label: Text(l10n.learnStartDiscussion),
                ),
                for (final minutes in const [1, 2, 3])
                  UChip(
                    key: ValueKey('discuss-$minutes'),
                    label: l10n.learnMinutes(minutes),
                    selected: _seconds == minutes * 60,
                    showCheck: false,
                    onSelected: (_) => setState(() => _seconds = minutes * 60),
                  ),
              ],
            ),
          ],
          if (discussing) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(l10n.learnDiscussing),
                Countdown(
                  key: ValueKey('console-discuss-$end'),
                  endsAt: end,
                  offsetMs: widget.offsetMs,
                  style: text.titleLarge,
                  onDone: () {
                    setState(() {});
                    _reload.now();
                  },
                ),
                UButton.secondary(
                  key: const ValueKey('end-discussion'),
                  onPressed: _busy ? null : () => _act(() => _repo.endDiscussion(_aid)),
                  label: Text(l10n.learnEndDiscussion),
                ),
              ],
            ),
          ] else if (open && end != null) ...[
            const SizedBox(height: 12),
            Text(r.revoted == null ? l10n.learnRevoteOpen : l10n.learnRevoted(r.revoted!), key: const ValueKey('revoting')),
          ],
          if (canPush) ...[
            const SizedBox(height: 12),
            UButton.secondary(
              key: const ValueKey('push-transfer'),
              onPressed: _busy ? null : () => _act(() async => _repo.pushTransfer(_aid)),
              icon: AppIcons.play,
              label: Text(open ? l10n.learnPushAndEnd : l10n.learnPush),
            ),
          ],
          if (transferError != null)
            Text(transferError, style: TextStyle(color: Theme.of(context).colorScheme.error))
          else
            ErrorBanner(error: _error),
          if (r.suppressed) ...[const SizedBox(height: 12), Text(l10n.learnSuppressed, key: const ValueKey('suppressed'))],
          if (r.verdict case final v?) ...[
            const SizedBox(height: 12),
            Text(_verdict(l10n, v), key: ValueKey('verdict-$v'), style: text.titleSmall),
          ],
          if (r.first != null && r.second != null) ...[
            const SizedBox(height: 8),
            RoundsChart(options: widget.activity.item!.options, first: r.first!, second: r.second!, showCorrect: widget.showCorrect),
            if (r.transitions case final t? when widget.showCorrect)
              Text(
                l10n.learnTransitions(t['wrong_right'] ?? 0, t['right_wrong'] ?? 0, t['right_right'] ?? 0, t['wrong_wrong'] ?? 0),
                key: const ValueKey('transitions'),
              ),
          ],
          if (r.quadrants case final q? when widget.showCorrect) ...[
            const SizedBox(height: 12),
            Text(l10n.learnQuadrants(q.sureWrong, q.sureCorrect, q.unsureCorrect, q.unsureWrong), key: const ValueKey('quadrants')),
          ],
          if (r.transferId != null && !r.transferComparable) ...[const SizedBox(height: 8), Text(l10n.learnTransferMixed)],
          if (r.transfer case final t? when widget.showCorrect && t.matched > 0) ...[
            const SizedBox(height: 12),
            Text(
              [
                l10n.learnTransferMatched(t.matched),
                if (t.firstCorrect case final f?) l10n.learnStageFirst(_percent(f, t.matched)),
                l10n.learnStageSecond(_percent(t.secondCorrect, t.matched)),
                l10n.learnStageTransfer(_percent(t.transferCorrect, t.matched)),
              ].join(' → '),
              key: const ValueKey('transfer-result'),
            ),
            if (t.conformityBase > 0) Text(l10n.learnConformity(t.conformityWrong, t.conformityBase), key: const ValueKey('conformity')),
          ],
          const SizedBox(height: 8),
          UButton.quiet(
            key: const ValueKey('class-calibration'),
            onPressed: () => showCourseCalibration(context, ref, widget.courseId),
            icon: AppIcons.trendingUp,
            label: Text(l10n.learnClassTitle),
          ),
        ],
      ),
    );
  }

  static int _percent(int n, int of) => of == 0 ? 0 : (n * 100 / of).round();
}
