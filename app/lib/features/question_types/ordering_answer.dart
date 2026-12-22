import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/math/math_text.dart';
import '../../shared/ui/ui.dart';
import 'ordering.dart';

/// The student's cards: drag one by its handle, or use its up / down buttons, and optionally mark the one step they
/// are least sure about. With [onChanged] null the order is only shown. [correct] is the key, once revealed.
class OrderingAnswer extends StatelessWidget {
  const OrderingAnswer({super.key, required this.cards, this.order, this.unsure, this.correct, this.onChanged, this.error});

  /// The cards in the shuffled order the server shows them.
  final List<OrderingStep> cards;

  /// The student's order; null while they have not moved anything.
  final List<String>? order;
  final String? unsure;
  final OrderingSpec? correct;

  /// Called with [order] unchanged (null until a card is moved) when only the doubt changes.
  final void Function(List<String>? order, String? unsure)? onChanged;
  final String? error;

  /// [order] when it names exactly these cards, else the order they came in.
  List<String> get _current {
    final ids = [for (final c in cards) c.id];
    final o = order;
    return o != null && o.length == ids.length && o.toSet().containsAll(ids) ? o : ids;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final ids = _current;
    final text = {for (final card in cards) card.id: card.text};
    final edit = onChanged;
    void move(int from, int to) => edit?.call(moveCard(ids, from, to), unsure);

    Widget card(int i) {
      final id = ids[i];
      final step = text[id] ?? '';
      return Padding(
        key: ValueKey('order-card-$id'),
        padding: const EdgeInsets.only(bottom: 12),
        child: UObjectCard(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
          child: Row(
            children: [
              if (edit != null)
                ReorderableDragStartListener(
                  index: i,
                  child: Semantics(
                    label: l10n.orderingDrag(step),
                    child: const Padding(padding: EdgeInsets.all(10), child: Icon(AppIcons.gripHorizontal)),
                  ),
                )
              else
                const SizedBox(width: 10),
              SizedBox(width: 22, child: Text('${i + 1}', style: theme.textTheme.titleMedium)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MathText(step, textKey: ValueKey('order-text-$i')),
                    if (edit != null || unsure == id)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: UChip(
                          key: ValueKey('order-unsure-$i'),
                          label: l10n.orderingUnsure,
                          icon: AppIcons.circleQuestionMark,
                          selected: unsure == id,
                          onSelected: edit == null ? null : (on) => edit(order, on ? id : null),
                        ),
                      ),
                  ],
                ),
              ),
              if (edit != null) ...[
                UIconButton(
                  key: ValueKey('order-up-$i'),
                  icon: AppIcons.arrowUp,
                  tooltip: l10n.orderingMoveUp(step),
                  onPressed: i == 0 ? null : () => move(i, i - 1),
                ),
                UIconButton(
                  key: ValueKey('order-down-$i'),
                  icon: AppIcons.arrowDown,
                  tooltip: l10n.orderingMoveDown(step),
                  onPressed: i == ids.length - 1 ? null : () => move(i, i + 1),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (edit != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(l10n.orderingAnswerHint)),
        if (edit == null)
          for (var i = 0; i < ids.length; i++) card(i)
        else
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: ids.length,
            itemBuilder: (context, i) => card(i),
            onReorderItem: move,
          ),
        if (error != null) Text(error!, style: TextStyle(color: c.danger)),
        if (correct case final key?) OrderingKey(spec: key),
      ],
    );
  }
}

/// The correct order, with the interchangeable steps marked.
class OrderingKey extends StatelessWidget {
  const OrderingKey({super.key, required this.spec});
  final OrderingSpec spec;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UObjectCard(
      key: const ValueKey('order-key'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.orderingCorrectOrder, style: Theme.of(context).textTheme.titleSmall),
          for (var i = 0; i < spec.steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: MathText(
                '${i + 1}. ${spec.steps[i].text}${spec.interchangeable.contains(i) ? ' (${l10n.orderingInterchangeable})' : ''}',
              ),
            ),
        ],
      ),
    );
  }
}
