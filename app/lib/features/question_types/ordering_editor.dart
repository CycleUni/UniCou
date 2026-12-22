import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'ordering.dart';

class _StepDraft {
  _StepDraft([String text = '', this.swappable = false]) : text = TextEditingController(text: text);
  final TextEditingController text;
  bool swappable;
  final Key key = UniqueKey();
}

/// The steps being edited, in their correct order.
class OrderingDraft {
  OrderingDraft([OrderingSpec? spec])
    : _steps = [
        if (spec != null)
          for (var i = 0; i < spec.steps.length; i++) _StepDraft(spec.steps[i].text, spec.interchangeable.contains(i))
        else
          for (var i = 0; i < orderingMinSteps; i++) _StepDraft(),
      ];

  final List<_StepDraft> _steps;

  /// The server checks it (4–6 different steps; the interchangeable ones next to each other).
  OrderingSpec toSpec() => OrderingSpec(
    steps: [for (final s in _steps) OrderingStep(text: s.text.text.trim())],
    interchangeable: [
      for (var i = 0; i < _steps.length; i++)
        if (_steps[i].swappable) i,
    ],
  );

  void dispose() {
    for (final s in _steps) {
      s.text.dispose();
    }
  }
}

class OrderingEditor extends StatelessWidget {
  const OrderingEditor({super.key, required this.draft, required this.enabled, required this.onChanged, this.error});
  final OrderingDraft draft;
  final bool enabled;
  final VoidCallback onChanged;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final steps = draft._steps;
    void move(int from, int to) {
      steps.insert(to, steps.removeAt(from));
      onChanged();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.orderingEditorHint, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 8),
        for (var i = 0; i < steps.length; i++)
          UObjectCard(
            key: steps[i].key,
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                UTextField(
                  key: ValueKey('order-step-$i'),
                  controller: steps[i].text,
                  enabled: enabled,
                  boxed: true,
                  maxLength: orderingStepMaxChars,
                  label: l10n.orderingStep(i + 1),
                ),
                Row(
                  children: [
                    UChip(
                      key: ValueKey('order-swap-$i'),
                      label: l10n.orderingInterchangeable,
                      selected: steps[i].swappable,
                      onSelected: enabled
                          ? (v) {
                              steps[i].swappable = v;
                              onChanged();
                            }
                          : null,
                    ),
                    const Spacer(),
                    UIconButton(
                      key: ValueKey('order-step-up-$i'),
                      icon: AppIcons.arrowUp,
                      tooltip: l10n.orderingStepUp(i + 1),
                      onPressed: enabled && i > 0 ? () => move(i, i - 1) : null,
                    ),
                    UIconButton(
                      key: ValueKey('order-step-down-$i'),
                      icon: AppIcons.arrowDown,
                      tooltip: l10n.orderingStepDown(i + 1),
                      onPressed: enabled && i < steps.length - 1 ? () => move(i, i + 1) : null,
                    ),
                    UIconButton(
                      key: ValueKey('order-step-remove-$i'),
                      icon: AppIcons.trash2,
                      tooltip: l10n.orderingRemoveStep(i + 1),
                      onPressed: enabled && steps.length > orderingMinSteps
                          ? () {
                              steps.removeAt(i).text.dispose();
                              onChanged();
                            }
                          : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
        if (steps.length < orderingMaxSteps)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: UButton.quiet(
              key: const ValueKey('order-step-add'),
              icon: AppIcons.plus,
              onPressed: enabled
                  ? () {
                      steps.add(_StepDraft());
                      onChanged();
                    }
                  : null,
              label: Text(l10n.orderingAddStep),
            ),
          ),
        Text(l10n.orderingInterchangeableHint, style: theme.textTheme.bodyMedium),
        if (error != null) Text(error!, style: TextStyle(color: context.appColors.danger)),
      ],
    );
  }
}

/// The server's complaint about item [index]'s steps, whichever of its fields it names.
String? orderingError(AppLocalizations l, Object? error, int index) {
  for (final field in ['ordering', 'ordering.steps', 'ordering.interchangeable', 'type']) {
    if (ErrorCodeMapper.fieldError(l, error, 'items.$index.$field') case final e?) return e;
  }
  for (var i = 0; i < orderingMaxSteps; i++) {
    for (final field in ['ordering.steps.$i', 'ordering.steps.$i.text']) {
      if (ErrorCodeMapper.fieldError(l, error, 'items.$index.$field') case final e?) return e;
    }
  }
  return null;
}
