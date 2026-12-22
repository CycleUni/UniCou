import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'exam_models.dart';
import 'exam_repository.dart';
import 'score_correction_models.dart';

final _myCorrectionsProvider = FutureProvider.autoDispose.family<List<MyCorrection>, String>(
  (ref, aid) => ref.watch(examRepositoryProvider).myCorrections(aid),
);

/// SDD §22.58, the student's side: each correction that touched my paper, with the teacher's reason and my score
/// before and after. Nothing is shown when there is none (or while it cannot be read).
class MyCorrectionsCard extends ConsumerWidget {
  const MyCorrectionsCard({super.key, required this.activityId, required this.itemIds});
  final String activityId;

  /// The paper's items in the order this student sees them (a shuffled paper numbers them its own way).
  final List<String> itemIds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(_myCorrectionsProvider(activityId)).value ?? const [];
    if (list.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return UObjectCard(
      key: const ValueKey('my-corrections'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.corrMineTitle, style: theme.textTheme.titleMedium),
          for (final c in list)
            Padding(
              key: ValueKey('my-correction-${c.id}'),
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.corrMineLine(
                      itemIds.contains(c.itemId) ? itemIds.indexOf(c.itemId) + 1 : c.itemNo,
                      formatScore(c.itemBefore ?? 0),
                      formatScore(c.itemAfter ?? 0),
                      formatScore(c.totalBefore ?? 0),
                      formatScore(c.totalAfter ?? 0),
                    ),
                  ),
                  Text(l10n.corrReasonShown(c.reason), style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
