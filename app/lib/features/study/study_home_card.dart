import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../home/home_models.dart' show HomeStudy;
import '../home/home_repository.dart' show homeProvider;
import 'study_plan.dart';

/// Home's door to the review page: the nearest countdown and what is due. Nothing at all until there is something to show
/// (or while it cannot be read).
class StudyHomeCard extends ConsumerWidget {
  const StudyHomeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // Both come with `GET /me/home` (assignments are already in its to-do list: the countdown here is for exams).
    final study = ref.watch(homeProvider.select((h) => h.value?.study)) ?? const HomeStudy();
    final hasReviews = study.hasReviews;
    final examTitle = study.examTitle;
    if (!hasReviews && examTitle == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: UObjectCard(
        key: const ValueKey('home-study'),
        onTap: () => context.go(Routes.questionsReview),
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(examTitle == null ? AppIcons.rotateCcw : AppIcons.calendarClock, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (examTitle != null)
                    Text('$examTitle · ${daysLeftText(l10n, study.examDaysLeft)}', key: const ValueKey('home-countdown')),
                  if (hasReviews) Text(l10n.studyDueCount(study.due)),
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
