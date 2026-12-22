import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/countdown.dart';
import 'learning_repository.dart';

String confidenceLabel(AppLocalizations l10n, String level) => switch (level) {
  'sure' => l10n.learnSure,
  'unsure' => l10n.learnUnsure,
  _ => l10n.learnGuess,
};

/// S-LIVE-11: "how sure are you?", asked together with the answer.
class ConfidencePicker extends StatelessWidget {
  const ConfidencePicker({super.key, required this.value, required this.onChanged});

  final String? value;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      key: const ValueKey('confidence-picker'),
      children: [
        Text(l10n.learnConfidenceAsk, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final level in confidenceLevels)
              UChip(
                key: ValueKey('confidence-$level'),
                label: confidenceLabel(l10n, level),
                selected: value == level,
                onSelected: onChanged == null ? null : (_) => onChanged!(level),
              ),
          ],
        ),
      ],
    );
  }
}

/// Between the two votes: nobody answers, talk to the person next to you.
class DiscussionNotice extends StatelessWidget {
  const DiscussionNotice({super.key, required this.endsAt, required this.offsetMs, required this.onDone});

  final int endsAt;
  final int offsetMs;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return UObjectCard(
      key: const ValueKey('discussion-notice'),
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Text(l10n.learnDiscussTitle, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Countdown(
            key: ValueKey('discuss-$endsAt'),
            endsAt: endsAt,
            offsetMs: offsetMs,
            style: theme.textTheme.headlineMedium,
            onDone: onDone,
          ),
          const SizedBox(height: 8),
          Text(l10n.learnDiscussHint, style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

/// After the key is shown: what the student's confidence and the result say together.
class CalibrationNote extends StatelessWidget {
  const CalibrationNote({super.key, required this.confidence, required this.correct, required this.onHistory});

  final String confidence;
  final bool correct;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final sure = confidence == 'sure';
    final text = sure
        ? (correct ? l10n.learnNoteSureRight : l10n.learnNoteSureWrong)
        : (correct ? l10n.learnNoteUnsureRight : l10n.learnNoteUnsureWrong);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        children: [
          Text(
            l10n.learnYouSaid(confidenceLabel(l10n, confidence)),
            style: Theme.of(context).textTheme.labelLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(text, key: const ValueKey('calibration-note'), textAlign: TextAlign.center),
          UButton.quiet(
            key: const ValueKey('my-calibration'),
            onPressed: onHistory,
            icon: AppIcons.trendingUp,
            label: Text(l10n.learnMine),
          ),
        ],
      ),
    );
  }
}
