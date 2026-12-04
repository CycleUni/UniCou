import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../activities/activity_models.dart';
import 'exam_models.dart';
import 'explanation_field.dart';

/// Exam part of one item in the editor (T-EXAM-01): points (decimals allowed) and the explanation file
/// (S-EXAM-02). [serverError] is a backend field error for this item.
class ExamItemFields extends StatelessWidget {
  const ExamItemFields({
    super.key,
    required this.courseId,
    required this.keyPrefix,
    required this.points,
    required this.explanationFileId,
    required this.onExplanationChanged,
    required this.onPointsChanged,
    required this.enabled,
    this.pointsError,
    this.explanationError,
  });

  final String courseId;

  /// `''` for the first item, `item{i}-` after (same scheme as the rest of the editor).
  final String keyPrefix;
  final TextEditingController points;
  final String? explanationFileId;
  final ValueChanged<String?> onExplanationChanged;
  final VoidCallback onPointsChanged;
  final bool enabled;
  final String? pointsError;
  final String? explanationError;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final local = parseScore(points.text).error;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox(
              width: 200,
              child: UTextField(
                key: ValueKey('${keyPrefix}exam-points'),
                controller: points,
                enabled: enabled,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                label: l10n.examPoints,
                suffixText: l10n.examPointsUnit,
                dense: true,
                error: local != null ? ErrorCodeMapper.field(l10n, local) : pointsError,
                onChanged: (_) => onPointsChanged(),
              ),
            ),
          ),
          const SizedBox(height: 8),
          ExplanationField(
            key: ValueKey('${keyPrefix}explanation-$explanationFileId'),
            courseId: courseId,
            fileId: explanationFileId,
            enabled: enabled,
            keyPrefix: '${keyPrefix}explanation',
            onChanged: onExplanationChanged,
          ),
          if (explanationError != null) Text(explanationError!, style: TextStyle(color: theme.colorScheme.error)),
        ],
      ),
    );
  }
}

/// Exam settings (T-EXAM-02 / T-EXAM-04, D-06; T-EXAM-11 proctoring) and the running total of points.
class ExamSettingsFields extends StatelessWidget {
  const ExamSettingsFields({
    super.key,
    required this.settings,
    required this.onChanged,
    required this.enabled,
    required this.total,
    this.locked = false,
  });

  final ExamSettings settings;
  final ValueChanged<ExamSettings> onChanged;
  final bool enabled;

  /// Played (open, scheduled, closed): the settings are fixed until the exam is reset to a new run.
  final bool locked;
  final double total;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.examTotalPoints(formatScore(total)), key: const ValueKey('exam-total'), style: theme.textTheme.titleMedium),
        USwitchRow(
          key: const ValueKey('exam-shuffle-items'),
          padding: EdgeInsets.zero,
          title: Text(l10n.examShuffleItems),
          value: settings.shuffleItems,
          onChanged: enabled ? (v) => onChanged(settings.copyWith(shuffleItems: v)) : null,
        ),
        USwitchRow(
          key: const ValueKey('exam-shuffle-options'),
          padding: EdgeInsets.zero,
          title: Text(l10n.examShuffleOptions),
          value: settings.shuffleOptions,
          onChanged: enabled ? (v) => onChanged(settings.copyWith(shuffleOptions: v)) : null,
        ),
        const SizedBox(height: 8),
        Text(l10n.examMultiScoring, style: theme.textTheme.labelLarge),
        const SizedBox(height: 4),
        USegmented<String>(
          key: const ValueKey('exam-multi-scoring'),
          expand: true,
          segments: [
            for (final r in const ['all_or_nothing', 'per_option']) USegment(value: r, label: examMultiScoringLabel(l10n, r)),
          ],
          selected: settings.multiScoring,
          onChanged: enabled ? (v) => onChanged(settings.copyWith(multiScoring: v)) : null,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            settings.multiScoring == 'per_option' ? l10n.examMultiPerOptionHint : l10n.examMultiAllOrNothingHint,
            style: theme.textTheme.bodySmall,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(l10n.examNamedNotice, key: const ValueKey('exam-named'), style: theme.textTheme.bodySmall),
        ),
        const SizedBox(height: 8),
        // T-EXAM-11 防作弊設定 (SDD §22.30): off by default; fixed while the exam is played.
        USwitchRow(
          key: const ValueKey('exam-monitor-setting'),
          padding: EdgeInsets.zero,
          title: Text(l10n.examMonitorSetting),
          subtitle: Text(
            locked ? l10n.examMonitorSettingLocked : l10n.examMonitorSettingHint,
            key: const ValueKey('exam-monitor-setting-hint'),
          ),
          value: settings.monitor,
          onChanged: enabled ? (v) => onChanged(settings.copyWith(monitor: v)) : null,
        ),
      ],
    );
  }
}
