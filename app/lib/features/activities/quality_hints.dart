import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'activity_labels.dart';
import 'question_quality.dart';

/// The warnings of [checkOptions] in words.
String qualityText(AppLocalizations l10n, QualityWarning w) => switch (w) {
  LongestKey(:final option) => l10n.qualityLongestKey(optionLetter(option)),
  SimilarOptions(:final first, :final second) => l10n.qualitySimilar(optionLetter(first), optionLetter(second)),
};

/// Heads-ups under a question's options (SDD §22.41.2). Nothing when there is nothing to say.
class QualityHints extends StatelessWidget {
  const QualityHints({super.key, required this.warnings});
  final List<QualityWarning> warnings;

  @override
  Widget build(BuildContext context) {
    if (warnings.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final w in warnings)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(AppIcons.circleAlert, size: 18, color: context.appColors.caution),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(qualityText(l10n, w))),
                ],
              ),
            ),
          Text(l10n.qualityIgnorable, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }
}
