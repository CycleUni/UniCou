import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'study_plan.dart';
import 'study_repository.dart';

/// Home's door to `/study`: the nearest countdown and what is due. Nothing at all until there is something to show
/// (or while it cannot be read).
class StudyHomeCard extends ConsumerWidget {
  const StudyHomeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final q = ref.watch(reviewQueueProvider).value;
    // Assignments are already in Home's to-do list: the countdown here is for exams.
    final exam = ref.watch(studyPlanProvider).value?.events.where((e) => e.kind != 'assignment').firstOrNull;
    final hasReviews = q != null && !q.isEmpty;
    if (!hasReviews && exam == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: UCard(
        key: const ValueKey('home-study'),
        onTap: () => context.push(Routes.study),
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(exam == null ? AppIcons.rotateCcw : AppIcons.calendarClock, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (exam != null) Text('${exam.title} · ${daysLeftText(l10n, exam.daysLeft)}', key: const ValueKey('home-countdown')),
                  if (hasReviews) Text(l10n.studyDueCount(q.due)),
                ],
              ),
            ),
            Text(l10n.studyTitle, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
