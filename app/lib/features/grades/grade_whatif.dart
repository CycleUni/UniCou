import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../stats/stats_models.dart' show formatRate;
import 'grade_models.dart';
import 'grade_scheme_dialog.dart' show gradeComponentLabel;

/// The server's `combine()` (api/src/services/grades/grades.ts, SDD §22.19), kept identical — both run the cases in
/// test/fixtures/grade_combine.json: weighted fractions over the components that have data, a missing value as 0,
/// rescaled to 100 with two decimals; null when no component has data.
double? weightedTotal(List<GradeComponentInfo> components, Map<String, double?> scores) {
  var sum = 0.0;
  var weights = 0;
  for (final c in components) {
    if (c.weight <= 0 || !c.available) continue;
    weights += c.weight;
    sum += c.weight * (scores[c.key] ?? 0).clamp(0.0, 1.0);
  }
  return weights == 0 ? null : (sum / weights * 100 * 100).roundToDouble() / 100;
}

/// The total with the student's guesses (0..1 per component) in place of the real values. A component that has no
/// grade yet counts once it is guessed.
double? whatIfTotal(MyGrade grade, Map<String, double> guesses) => weightedTotal(
  [for (final c in grade.components) GradeComponentInfo(c.key, c.weight, available: c.available || guesses.containsKey(c.key))],
  {...grade.scores, ...guesses},
);

/// Grade what-if (SDD §22.50.3). Computed on the device; nothing is sent.
Future<void> showGradeWhatIf(BuildContext context, MyGrade grade) =>
    showUDialog<void>(context: context, builder: (_) => _WhatIfDialog(grade));

class _WhatIfDialog extends StatefulWidget {
  const _WhatIfDialog(this.grade);
  final MyGrade grade;

  @override
  State<_WhatIfDialog> createState() => _WhatIfDialogState();
}

class _WhatIfDialogState extends State<_WhatIfDialog> {
  late final _inputs = {for (final c in widget.grade.components) c.key: TextEditingController()};

  @override
  void dispose() {
    for (final c in _inputs.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// A typed percentage, or null when the field is empty or not 0–100.
  double? _percent(String key) {
    final v = double.tryParse(_inputs[key]!.text);
    return v == null || v < 0 || v > 100 ? null : v;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final grade = widget.grade;
    final guesses = {
      for (final c in grade.components)
        if (_percent(c.key) case final v?) c.key: v / 100,
    };
    return UDialog(
      key: const ValueKey('grade-whatif'),
      title: Text(l10n.gradeWhatIf),
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.gradeWhatIfNote, key: const ValueKey('grade-whatif-note')),
            for (final c in grade.components) ...[
              const SizedBox(height: 16),
              UTextField(
                key: ValueKey('whatif-${c.key}'),
                controller: _inputs[c.key],
                label: '${gradeComponentLabel(l10n, c.key)} ${c.weight}%',
                suffixText: '%',
                helper: !c.available
                    ? l10n.gradeWhatIfPending
                    : grade.scores[c.key] == null
                    ? l10n.gradeWhatIfMissing
                    : l10n.gradeWhatIfCurrent(formatRate(grade.scores[c.key])),
                helperMaxLines: 2,
                error: _inputs[c.key]!.text.isNotEmpty && _percent(c.key) == null ? l10n.gradeWhatIfInvalid : null,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')), LengthLimitingTextInputFormatter(6)],
                onChanged: (_) => setState(() {}),
              ),
            ],
            const SizedBox(height: 16),
            Text(l10n.gradeWhatIfTotal, style: theme.textTheme.labelLarge),
            Text(
              formatScore(whatIfTotal(grade, guesses)),
              key: const ValueKey('whatif-total'),
              style: theme.textTheme.headlineMedium?.numerals,
            ),
            Text(l10n.gradeWhatIfActual(formatScore(grade.total)), style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
      actions: [UButton.quiet(key: const ValueKey('whatif-close'), onPressed: () => Navigator.of(context).pop(), label: Text(l10n.close))],
    );
  }
}
