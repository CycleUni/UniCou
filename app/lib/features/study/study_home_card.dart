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

/// Home's door to the review page: the nearest countdown and what is due. It folds to one quiet line. Nothing at all until
/// there is something to show (or while it cannot be read).
class StudyHomeCard extends ConsumerWidget {
  const StudyHomeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // Both come with `GET /me/home` (assignments are already in its to-do list: the countdown here is for exams).
    final study = ref.watch(homeProvider.select((h) => h.value?.study)) ?? const HomeStudy();
    final folded = ref.watch(studyCardFoldedProvider).value;
    final hasReviews = study.hasReviews;
    final examTitle = study.examTitle;
    // Read from the device within a frame or two: better nothing until then than a card that folds by itself.
    if (folded == null || (!hasReviews && examTitle == null)) return const SizedBox.shrink();
    void fold(bool value) => ref.read(studyCardFoldedProvider.notifier).set(value);
    if (folded) {
      final c = context.appColors;
      final text = study.due > 0 ? l10n.studyFolded(study.due) : l10n.studyTitle;
      // The arrow stays on the side where the card has its own, so that the same place opens it again.
      return MergeSemantics(
        child: Semantics(
          expanded: false,
          child: UTappable(
            key: const ValueKey('home-study-unfold'),
            onTap: () => fold(false),
            semanticLabel: text,
            excludeChildSemantics: true,
            builder: (context, _) => ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: [
                  Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
                  Icon(AppIcons.chevronDown, size: AppIconSize.md, color: c.muted),
                  const SizedBox(width: 20),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: UObjectCard(
        key: const ValueKey('home-study'),
        onTap: () => context.go(Routes.questionsReview),
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(
          children: [
            Icon(examTitle == null ? AppIcons.rotateCcw : AppIcons.calendarClock, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (examTitle != null)
                      Text('$examTitle · ${daysLeftText(l10n, study.examDaysLeft)}', key: const ValueKey('home-countdown')),
                    if (hasReviews) Text(l10n.studyDueCount(study.due)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(l10n.studyTitle, style: Theme.of(context).textTheme.bodySmall),
            UIconButton(
              key: const ValueKey('home-study-fold'),
              tooltip: l10n.studyFold,
              size: AppIconSize.md,
              onPressed: () => fold(true),
              icon: AppIcons.chevronUp,
            ),
          ],
        ),
      ),
    );
  }
}
