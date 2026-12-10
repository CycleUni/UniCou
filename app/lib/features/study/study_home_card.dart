import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'study_repository.dart';

/// Home's door to `/study`. Nothing at all until there is something to review (or while it cannot be read).
class StudyHomeCard extends ConsumerWidget {
  const StudyHomeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final q = ref.watch(reviewQueueProvider).value;
    if (q == null || q.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: UCard(
        key: const ValueKey('home-study'),
        onTap: () => context.push('/study'),
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            const Icon(AppIcons.rotateCcw, size: 20),
            const SizedBox(width: 12),
            Expanded(child: Text(l10n.studyDueCount(q.due))),
            Text(l10n.studyTitle, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
