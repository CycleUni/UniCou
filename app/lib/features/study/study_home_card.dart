import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/routing/routes.dart';
import '../../core/storage/local_store.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../home/home_models.dart' show HomeStudy;
import '../home/home_repository.dart' show homeProvider;
import 'study_plan.dart';

/// Whether the signed-in user folded the review card on Home away. Kept on this device; open until they do.
final studyCardFoldedProvider = AsyncNotifierProvider<StudyCardFolded, bool>(StudyCardFolded.new);

class StudyCardFolded extends AsyncNotifier<bool> {
  StoreKey? _key;

  static StoreKey keyOf(String userId) => StoreKey.user(userId, 'home_review_folded');

  @override
  Future<bool> build() async {
    final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    _key = userId == null ? null : keyOf(userId);
    if (userId == null) return false;
    return await ref.read(localStoreProvider).getBool(keyOf(userId)) ?? false;
  }

  Future<void> set(bool folded) async {
    state = AsyncData(folded);
    if (_key case final key?) await ref.read(localStoreProvider).setBool(key, folded);
  }
}

/// What the card shows; null when there is nothing to show, while it cannot be read, and until the device has told whether
/// the card is folded (a frame or two: better nothing until then than a card that folds by itself).
({HomeStudy study, bool folded})? _watchCard(WidgetRef ref) {
  // Both come with `GET /me/home` (assignments are already in its to-do list: the countdown here is for exams).
  final study = ref.watch(homeProvider.select((h) => h.value?.study)) ?? const HomeStudy();
  final folded = ref.watch(studyCardFoldedProvider).value;
  if (folded == null || (!study.hasReviews && study.examTitle == null)) return null;
  return (study: study, folded: folded);
}

/// Folds [StudyHomeCard] away and opens it again: an arrow at the end of Home's title line, in the same place either way. Not there while
/// there is no card.
class StudyFoldButton extends ConsumerWidget {
  const StudyFoldButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final card = _watchCard(ref);
    if (card == null) return const SizedBox.shrink();
    final due = card.study.due;
    return MergeSemantics(
      child: Semantics(
        expanded: !card.folded,
        child: UIconButton(
          key: const ValueKey('home-study-fold'),
          tooltip: due > 0 ? l10n.studyFolded(due) : l10n.studyTitle,
          size: AppIconSize.md,
          onPressed: () => ref.read(studyCardFoldedProvider.notifier).set(!card.folded),
          icon: card.folded ? AppIcons.chevronDown : AppIcons.chevronUp,
        ),
      ),
    );
  }
}

/// Home's door to the review page: the nearest countdown and what is due. [StudyFoldButton] folds it away.
class StudyHomeCard extends ConsumerWidget {
  const StudyHomeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final card = _watchCard(ref);
    if (card == null || card.folded) return const SizedBox.shrink();
    final study = card.study;
    final hasReviews = study.hasReviews;
    final examTitle = study.examTitle;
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
            const SizedBox(width: 8),
            Text(l10n.studyTitle, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
