import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../activities/activity_models.dart';
import 'numeric.dart';

/// The student's number field; once the key shows, the right answer for their own values.
class NumericAnswer extends StatelessWidget {
  const NumericAnswer({
    super.key,
    required this.fieldKey,
    required this.controller,
    required this.enabled,
    required this.onChanged,
    this.expected,
    this.error,
  });

  final Key fieldKey;
  final TextEditingController controller;
  final bool enabled;
  final VoidCallback onChanged;
  final double? expected;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = controller.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        UTextField(
          key: fieldKey,
          controller: controller,
          enabled: enabled,
          boxed: true,
          label: l10n.numericYourAnswer,
          keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true),
          error: text.isNotEmpty && parseNumber(text) == null ? l10n.numericNotNumber : error,
          onChanged: (_) => onChanged(),
        ),
        if (expected case final e?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(l10n.numericExpected(formatNumber(e)), key: const ValueKey('numeric-expected')),
          ),
      ],
    );
  }
}

/// Class results: everyone had other numbers, so only how many answered and how many were right.
class NumericResult extends StatelessWidget {
  const NumericResult({super.key, required this.countKey, required this.stats, required this.showCorrect, this.large = false});

  final Key countKey;
  final ItemStats? stats;
  final bool showCorrect;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final style = large ? theme.textTheme.headlineSmall?.numerals : null;
    final answered = stats?.answeredCount ?? 0;
    final correct = stats?.correctCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.liveTextAnswers(answered), key: countKey, style: style),
        if (showCorrect && correct != null && answered > 0)
          Text(l10n.liveCorrectRate(correct, (correct * 100 / answered).round()), style: style),
      ],
    );
  }
}
