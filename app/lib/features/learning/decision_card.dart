import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import 'learning_repository.dart';

/// The reasons offered after not following the suggestion, as the API spells them.
const _reasons = ['threshold', 'no_time', 'understood', 'explain_first', 'bad_question', 'other'];

String _reasonLabel(AppLocalizations l10n, String r) => switch (r) {
  'threshold' => l10n.decisionReasonThreshold,
  'no_time' => l10n.decisionReasonNoTime,
  'understood' => l10n.decisionReasonUnderstood,
  'explain_first' => l10n.decisionReasonExplain,
  'bad_question' => l10n.decisionReasonBadQuestion,
  _ => l10n.decisionReasonOther,
};

String _actionLabel(AppLocalizations l10n, String a) => switch (a) {
  'discuss' => l10n.decisionDiscuss,
  'verify' => l10n.decisionVerify,
  _ => l10n.decisionAdvance,
};

int _percent(double? v) => ((v ?? 0) * 100).round();

/// SDD §22.57.2: stop the question, read one suggestion and its reason, press one of three buttons. For a
/// verification question it also says whether the wrong idea is gone. Class totals only.
class DecisionCardPanel extends ConsumerStatefulWidget {
  const DecisionCardPanel({
    super.key,
    required this.activity,
    required this.phase,
    required this.held,
    required this.revealed,
    required this.discussionEndsAt,
    required this.offsetMs,
  });

  final Activity activity;
  final String phase;
  final bool held;
  final bool revealed;
  final int? discussionEndsAt;

  /// server − local (ms): the discussion ends at a server time.
  final int offsetMs;

  @override
  ConsumerState<DecisionCardPanel> createState() => _DecisionCardPanelState();
}

class _DecisionCardPanelState extends ConsumerState<DecisionCardPanel> {
  DecisionCard? _card;
  RepairResult? _repair;
  Object? _error;
  bool _busy = false;
  Timer? _discussionOver;

  LearningRepository get _repo => ref.read(learningRepositoryProvider);
  String get _aid => widget.activity.id;

  @override
  void initState() {
    super.initState();
    _load();
    _awaitDiscussionEnd();
  }

  @override
  void dispose() {
    _discussionOver?.cancel();
    super.dispose();
  }

  /// Rebuild when the discussion ends, so the button for the second vote's card appears.
  void _awaitDiscussionEnd() {
    _discussionOver?.cancel();
    final end = widget.discussionEndsAt;
    if (end == null) return;
    final ms = end - (DateTime.now().millisecondsSinceEpoch + widget.offsetMs);
    if (ms > 0) _discussionOver = Timer(Duration(milliseconds: ms + 50), () => mounted ? setState(() {}) : null);
  }

  @override
  void didUpdateWidget(DecisionCardPanel old) {
    super.didUpdateWidget(old);
    if (old.discussionEndsAt != widget.discussionEndsAt) _awaitDiscussionEnd();
    if (old.phase == 'open' && widget.phase != 'open') {
      _ended();
    } else if (old.phase != widget.phase || old.held != widget.held || old.discussionEndsAt != widget.discussionEndsAt) {
      _load();
    }
  }

  /// The question just ended (its countdown, or the stop button): the card comes up without another tap.
  Future<void> _ended() async {
    await _load();
    if (!mounted || widget.revealed) return;
    final card = _card;
    // None yet, or the only one is the first vote's, which led to the discussion that just finished.
    if (card == null || (card.chosenAction == 'discuss' && widget.discussionEndsAt != null)) await _take();
  }

  void _show(DecisionView v) => setState(() {
    _card = v.card;
    _repair = v.repair;
  });

  Future<void> _load() async {
    try {
      final v = await _repo.decision(_aid);
      if (mounted) _show(v);
    } on Object {
      // Keep what is shown; the next change reads again.
    }
  }

  Future<void> _run(Future<void> Function() call) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await call();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _take() => _run(() async {
    final v = await _repo.takeDecision(_aid);
    if (mounted) _show(v);
  });

  Future<void> _act(String action) => _run(() async {
    await _repo.actOnDecision(_aid, action);
    await _load();
  });

  /// "B（label）", with the misconception it stands for when the teacher tagged one.
  String _option(AppLocalizations l10n, String id) {
    final options = widget.activity.item?.options ?? const <ActivityOption>[];
    final i = options.indexWhere((o) => o.id == id);
    if (i < 0) return '?';
    final idea = options[i].misconception;
    return idea == null || idea.isEmpty ? optionLetter(i) : l10n.labelWithNote(optionLetter(i), idea);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final open = widget.phase == 'open';
    final end = widget.discussionEndsAt;
    final card = _card;
    final pending = card != null && card.teacherAction == null && (widget.held || !open);
    // Open and taking answers (first vote, or the second after the discussion), or ended with no card yet.
    final askOpen =
        open && !widget.held && !widget.revealed && (end == null || DateTime.now().millisecondsSinceEpoch + widget.offsetMs >= end);
    final askClosed = widget.phase == 'closed' && card == null && !widget.revealed;
    final repair = _repair;
    return Column(
      key: const ValueKey('decision'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (repair != null) ...[_repairView(context, repair), const SizedBox(height: 12)],
        if (pending)
          _cardView(context, card)
        else if (askOpen || askClosed || (widget.held && card == null))
          Align(
            alignment: Alignment.centerLeft,
            child: UButton(
              key: const ValueKey('decision-ask'),
              onPressed: _busy ? null : _take,
              label: Text(askClosed ? l10n.decisionAskClosed : l10n.decisionAsk),
            ),
          ),
        if (card?.teacherAction != null) _doneView(context, card!),
        ErrorBanner(error: _error),
        if (pending || askOpen || askClosed || repair != null || card?.teacherAction != null) const SizedBox(height: 16),
      ],
    );
  }

  Widget _cardView(BuildContext context, DecisionCard card) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final rate = _percent(card.correctRate);
    final headline = switch (card.recommendation) {
      'advance' => l10n.decisionRecAdvance,
      'discuss' => l10n.decisionRecDiscuss,
      'reteach' => l10n.decisionRecReteach,
      _ => l10n.decisionRecNone,
    };
    final why = switch (card.recommendation) {
      'advance' => l10n.decisionWhyAdvance(rate),
      'discuss' => l10n.decisionWhyDiscuss(rate),
      'reteach' => l10n.decisionWhyReteach(rate),
      _ => l10n.decisionWhyFew(card.answered, card.joined),
    };
    final recommended = switch (card.recommendation) {
      'advance' => 'advance',
      'discuss' => 'discuss',
      'reteach' => 'verify',
      _ => null,
    };
    Widget button(String action, {required bool enabled}) {
      final onPressed = _busy || !enabled ? null : () => _act(action);
      final key = ValueKey('decision-$action');
      final label = Text(_actionLabel(l10n, action));
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: action == recommended
            ? UButton(key: key, onPressed: onPressed, label: label)
            : UButton.secondary(key: key, onPressed: onPressed, label: label),
      );
    }

    return UObjectCard(
      key: const ValueKey('decision-card'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(headline, key: ValueKey('decision-rec-${card.recommendation}'), style: text.headlineSmall),
          const SizedBox(height: 4),
          Text(why, style: text.bodyLarge),
          if (card.distractorId != null) ...[
            const SizedBox(height: 8),
            // Always shown; in red once it drew enough of the class to be a shared wrong idea.
            Text(
              l10n.decisionDistractor(_option(l10n, card.distractorId!), _percent(card.distractorRate)),
              key: const ValueKey('decision-distractor'),
              style: card.clustered ? text.titleMedium?.copyWith(color: c.danger) : text.bodyMedium,
            ),
            if (card.clustered && card.recommendation == 'advance') Text(l10n.decisionClarify(_option(l10n, card.distractorId!))),
          ],
          if (card.lowParticipation && card.recommendation != 'insufficient')
            Text(
              l10n.decisionLowParticipation,
              key: const ValueKey('decision-low'),
              style: TextStyle(color: c.warning),
            ),
          const SizedBox(height: 8),
          Text(
            [
              l10n.decisionNumbers(card.answered, card.joined, _percent(card.nonresponseRate)),
              if (card.confidence == 'high') l10n.decisionConfidenceHigh,
              if (card.confidence == 'medium') l10n.decisionConfidenceMedium,
              if (card.confidence == 'low') l10n.decisionConfidenceLow,
              if ((card.sureWrong ?? 0) > 0) l10n.decisionSureWrong(card.sureWrong!),
              l10n.decisionThresholds(card.thresholds),
            ].join(' · '),
            style: text.bodySmall?.copyWith(color: c.muted),
          ),
          const SizedBox(height: 4),
          button('discuss', enabled: card.canDiscuss),
          if (!card.canDiscuss) Text(l10n.decisionNoDiscuss, style: text.bodyMedium?.copyWith(color: c.muted)),
          button('verify', enabled: card.verifyTitle != null),
          if (card.verifyTitle == null)
            Text(
              l10n.decisionNoVerify,
              key: const ValueKey('decision-no-verify'),
              style: text.bodyMedium?.copyWith(color: c.muted),
            ),
          button('advance', enabled: true),
          const SizedBox(height: 4),
          UButton.quiet(
            key: const ValueKey('decision-ignore'),
            onPressed: _busy ? null : () => _act('ignore'),
            label: Text(l10n.decisionIgnore),
          ),
        ],
      ),
    );
  }

  Widget _doneView(BuildContext context, DecisionCard card) {
    final l10n = AppLocalizations.of(context);
    final chosen = card.chosenAction;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            chosen == null
                ? l10n.decisionDoneIgnored
                : card.teacherAction == 'accepted'
                ? l10n.decisionDoneAccepted(_actionLabel(l10n, chosen))
                : l10n.decisionDoneChanged(_actionLabel(l10n, chosen)),
            key: const ValueKey('decision-done'),
          ),
        ),
        // Optional and never in the way: the action already ran.
        if (card.teacherAction == 'changed' && card.overrideReason == null) ...[
          const SizedBox(height: 4),
          Text(l10n.decisionWhyNot, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final r in _reasons)
                UChip(
                  key: ValueKey('decision-reason-$r'),
                  label: _reasonLabel(l10n, r),
                  selected: false,
                  showCheck: false,
                  onSelected: _busy
                      ? null
                      : (_) => _run(() async {
                          await _repo.overrideReason(_aid, r);
                          await _load();
                        }),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _repairView(BuildContext context, RepairResult r) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final (title, color) = switch (r.verdict) {
      'repaired' => (l10n.decisionRepaired, c.success),
      'not_repaired' => (l10n.decisionNotRepaired, c.danger),
      'insufficient_data' => (l10n.decisionRepairFew, c.muted),
      _ => (l10n.decisionRepairPending, c.muted),
    };
    return UObjectCard(
      key: ValueKey('repair-${r.verdict ?? 'pending'}'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: (r.verdict == null ? text.bodyMedium : text.headlineSmall)?.copyWith(color: color)),
          if (r.verdict != null && r.correctRate != null)
            Text(
              [
                l10n.decisionRepairRate(_percent(r.correctRate)),
                if (r.clusterRate != null) l10n.decisionRepairCluster(_percent(r.clusterRate)) else l10n.decisionRepairNoCluster,
              ].join(' · '),
            ),
        ],
      ),
    );
  }
}
