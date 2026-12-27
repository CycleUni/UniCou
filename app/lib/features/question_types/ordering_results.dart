import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_models.dart';
import 'ordering.dart';

/// An ordering item's results on the console and the projector. While answering is open: only how many answered. Once
/// it has stopped: the diagnosis (the projector waits for the reveal, as it names the correct order).
class OrderingResults extends ConsumerStatefulWidget {
  const OrderingResults({
    super.key,
    required this.activityId,
    required this.item,
    required this.stats,
    required this.closed,
    required this.countKey,
    this.projector = false,
    this.revealed = false,
  });

  final String activityId;
  final ActivityItem item;
  final ItemStats? stats;
  final bool closed;
  final Key countKey;
  final bool projector;
  final bool revealed;

  @override
  ConsumerState<OrderingResults> createState() => _OrderingResultsState();
}

class _OrderingResultsState extends ConsumerState<OrderingResults> {
  /// The live channel's last counts carry no diagnosis: it is read once answering has stopped.
  OrderingDiagnosis? _read;

  /// Bumped when the activity, item or phase changes. A read goes out once per value, so a failed one, or one without a
  /// diagnosis, is not repeated on every rebuild of the console; only the latest read's answer is kept.
  int _phase = 0;
  int? _readPhase;

  bool get _wanted => widget.closed && (!widget.projector || widget.revealed);

  @override
  void initState() {
    super.initState();
    _maybeRead();
  }

  @override
  void didUpdateWidget(OrderingResults old) {
    super.didUpdateWidget(old);
    final other = old.activityId != widget.activityId || old.item.id != widget.item.id;
    // Open again (a new run, or the same one reopened): the old diagnosis is not this one.
    if (!widget.closed || other) _read = null;
    if (other || old.closed != widget.closed || old.revealed != widget.revealed) _phase++;
    _maybeRead();
  }

  Future<void> _maybeRead() async {
    if (!_wanted || _readPhase == _phase || _read != null || widget.stats?.ordering != null) return;
    final phase = _readPhase = _phase;
    try {
      final s = await ref.read(activitiesRepositoryProvider).stats(widget.activityId);
      if (mounted && phase == _phase) setState(() => _read = s?.item(widget.item.id)?.ordering);
    } on Object {
      // The count stays on screen; the next change of phase, activity or item tries again.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final large = widget.projector;
    final spec = widget.item.ordering;
    final d = _wanted ? widget.stats?.ordering ?? _read : null;
    final count = Text(
      l10n.liveTextAnswers(widget.stats?.answeredCount ?? 0),
      key: widget.countKey,
      style: large ? theme.textTheme.headlineSmall?.numerals : null,
    );
    if (d != null && spec != null) {
      final view = OrderingDiagnosisView(spec: spec, diagnosis: d, wide: large);
      if (!large) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [count, const SizedBox(height: 12), view]);
      // Everything on one screen, whatever its size.
      return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.topCenter,
        child: SizedBox(width: 1200, child: view),
      );
    }
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        count,
        const SizedBox(height: 4),
        if (!widget.closed)
          Text(l10n.orderingAfterClose, key: const ValueKey('order-after-close'))
        else if (!_wanted)
          Text(l10n.orderingAfterReveal, key: const ValueKey('order-after-reveal')),
        // The class sees the same cards, in the same shuffled order, as on their phones.
        if (large)
          for (final c in widget.item.cards)
            UObjectCard(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(16),
              child: Text('• ${c.text}', style: theme.textTheme.titleLarge),
            ),
      ],
    );
    return large ? SingleChildScrollView(child: body) : body;
  }
}

/// The three charts: neighbours most often swapped, each step in its place, and how far the orders were from the key.
class OrderingDiagnosisView extends StatelessWidget {
  const OrderingDiagnosisView({super.key, required this.spec, required this.diagnosis, this.wide = false});
  final OrderingSpec spec;
  final OrderingDiagnosis diagnosis;

  /// Side by side (the projector) instead of one under another.
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final d = diagnosis;
    int percent(int n) => d.count == 0 ? 0 : (n * 100 / d.count).round();
    String number(String id) {
      final i = spec.steps.indexWhere((s) => s.id == id);
      return i < 0 ? spec.textOf(id) : '${i + 1}. ${spec.steps[i].text}';
    }

    Widget chart(String key, String title, List<Widget> rows) => UObjectCard(
      key: ValueKey(key),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: wide ? theme.textTheme.titleLarge : theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          ...rows,
        ],
      ),
    );

    final charts = [
      chart('order-chart-reversed', l10n.orderingReversedTitle, [
        if (d.reversedPairs.isEmpty)
          Text(l10n.orderingNoReversed)
        else
          for (final p in d.reversedPairs)
            _Bar(
              label: l10n.orderingReversedPair(number(p.first), number(p.second)),
              value: l10n.orderingPeople(p.count, percent(p.count)),
              fraction: percent(p.count) / 100,
              color: context.appColors.danger,
            ),
      ]),
      chart('order-chart-steps', l10n.orderingStepRateTitle, [
        for (final s in d.steps)
          _Bar(
            label: number(s.id),
            value: [l10n.orderingPeople(s.correct, percent(s.correct)), if (s.unsure > 0) l10n.orderingUnsureCount(s.unsure)].join(' · '),
            fraction: percent(s.correct) / 100,
            color: context.appColors.success,
          ),
      ]),
      chart('order-chart-distance', l10n.orderingDistanceTitle, [
        for (final (label, n) in [
          (l10n.orderingDistanceZero, d.exact),
          (l10n.orderingDistanceNear, d.near),
          (l10n.orderingDistanceFar, d.far),
        ])
          _Bar(label: label, value: l10n.orderingPeople(n, percent(n)), fraction: percent(n) / 100, color: context.appColors.accent),
        if (d.partialCreditAvg case final avg?)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(l10n.orderingPartialPreview((avg * 100).round()), style: theme.textTheme.bodyMedium),
          ),
      ]),
    ];
    return wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < charts.length; i++) ...[if (i > 0) const SizedBox(width: 32), Expanded(child: charts[i])],
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < charts.length; i++) ...[if (i > 0) const SizedBox(height: 12), charts[i]],
            ],
          );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.label, required this.value, required this.fraction, required this.color});
  final String label;
  final String value;
  final double fraction;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label),
        const SizedBox(height: 4),
        // The text above and below says it all: the bar is for the eyes only.
        ExcludeSemantics(
          child: UProgressBar(value: fraction, color: color, height: 8),
        ),
        const SizedBox(height: 2),
        Text(value, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );
}
