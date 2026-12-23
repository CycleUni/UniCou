/// A new teacher's three steps (SDD §22.44): import the roster, run a class, export grades. It shows on the course
/// list until the teacher closes it or has a second course of their own; closing is kept on the account (every device,
/// every sign-in), and the 「?」 on the course list brings it back.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/routing/routes.dart';
import '../../core/storage/local_store.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import 'sample_course.dart';

const onboardingHiddenKey = StoreKey.global('onboarding_hidden', legacy: ['uc_onboarding_hidden']);

/// The key the account keeps once the guide is closed (PATCH /me `dismiss_hint`).
const onboardingHintKey = 'onboarding';

/// True once closed. Also true until the stored choice has been read, so a closed card never flashes.
final onboardingHiddenProvider = NotifierProvider<OnboardingHidden, bool>(OnboardingHidden.new);

class OnboardingHidden extends Notifier<bool> {
  @override
  bool build() {
    // Closed on the account (any device, any sign-in) stays closed; the local flag covers a signed-out run.
    final auth = ref.watch(authStateProvider);
    if (auth is SignedIn && auth.dismissedHints.contains(onboardingHintKey)) return true;
    _load();
    return true;
  }

  Future<void> _load() async {
    try {
      final hidden = await const LocalStore().getBool(onboardingHiddenKey) ?? false;
      // A device that closed it before the server kept the choice: tell the account once.
      if (hidden) unawaited(_remember());
      if (ref.mounted) state = hidden;
    } on Object {
      // No storage (private mode): show the guide; closing it lasts for this run.
      if (ref.mounted) state = false;
    }
  }

  Future<void> _remember() async {
    try {
      await ref.read(sessionProvider).updateMe(dismissHint: onboardingHintKey);
    } on Object {
      // Offline: the local flag still hides it; the next start tries again.
    }
  }

  /// Closes the guide for good (this account, every device).
  Future<void> hide() async {
    state = true;
    ref.read(onboardingReopenedProvider.notifier).close();
    try {
      await const LocalStore().setBool(onboardingHiddenKey, true);
    } on Object {
      // Not persisted here.
    }
    await _remember();
  }

  /// The 「?」 button: shows the guide again until it is closed (not remembered as open).
  void reopen() => state = false;
}

/// D34: the 「?」 entry is always present for a teacher, and reopening shows the guide even after a second
/// course exists (the automatic card still retires then). Closing the card clears this.
final onboardingReopenedProvider = NotifierProvider<OnboardingReopened, bool>(OnboardingReopened.new);

class OnboardingReopened extends Notifier<bool> {
  @override
  bool build() => false;

  void reopen() {
    state = true;
    ref.read(onboardingHiddenProvider.notifier).reopen();
  }

  void close() => state = false;
}

/// The teacher's own real courses among [courses] (a sample course does not count).
List<CourseSummary> ownCourses(List<CourseSummary> courses) => [
  for (final c in courses)
    if (c.role == CourseRole.owner && !c.isSample) c,
];

class OnboardingCard extends ConsumerWidget {
  const OnboardingCard({super.key, required this.courses, this.onCreateCourse});

  final List<CourseSummary> courses;

  /// D34: with no course yet, the first step opens course creation directly.
  final VoidCallback? onCreateCourse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final own = ownCourses(courses);
    final reopened = ref.watch(onboardingReopenedProvider);
    if ((own.length > 1 && !reopened) || ref.watch(onboardingHiddenProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // With a course of their own, each step opens its page there (the first one, when reopened later).
    final cid = own.isEmpty ? null : own.first.id;
    // D34: a step is checked from the state the card can see: a course exists, and students are in it.
    final studentCount = cid == null ? null : ref.watch(courseProvider(cid)).value?.studentCount;
    final rosterDone = (studentCount ?? 0) > 0;
    // No course yet: creating one is the first step, straight to the creation form. With a course, the
    // three steps are roster, first class and export, as before.
    final steps = cid == null
        ? <(String, String, String, String?, bool)>[
            ('create', l10n.courseCreate, l10n.onboardingStepCreateHint, null, false),
            ('roster', l10n.onboardingStepRoster, l10n.onboardingStepRosterHint, 'roster/import', false),
            ('class', l10n.onboardingStepClass, l10n.onboardingStepClassHint, 'attendance', false),
          ]
        : <(String, String, String, String?, bool)>[
            ('roster', l10n.onboardingStepRoster, l10n.onboardingStepRosterHint, 'roster/import', rosterDone),
            ('class', l10n.onboardingStepClass, l10n.onboardingStepClassHint, 'attendance', false),
            ('export', l10n.onboardingStepExport, l10n.onboardingStepExportHint, 'stats/exports', false),
          ];
    return UObjectCard(
      key: const ValueKey('onboarding-card'),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(header: true, child: Text(l10n.onboardingTitle, style: theme.textTheme.titleMedium)),
              ),
              UIconButton(
                key: const ValueKey('onboarding-hide'),
                icon: AppIcons.x,
                tooltip: l10n.onboardingHide,
                onPressed: () => ref.read(onboardingHiddenProvider.notifier).hide(),
              ),
            ],
          ),
          for (final (i, (key, title, hint, path, done)) in steps.indexed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 24,
                    child: done
                        ? Semantics(
                            label: l10n.onboardingStepDone,
                            child: Icon(
                              AppIcons.check,
                              key: ValueKey('onboarding-$key-done'),
                              size: 18,
                              color: context.appColors.accentInk,
                            ),
                          )
                        : Text('${i + 1}.', style: theme.textTheme.titleSmall),
                  ),
                  Expanded(
                    child: UTextAction(
                      text: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: theme.textTheme.titleSmall),
                          Text(hint, style: theme.textTheme.bodyMedium),
                        ],
                      ),
                      action: path == null && onCreateCourse != null
                          ? UButton.quiet(
                              key: ValueKey('onboarding-$key'),
                              compact: true,
                              onPressed: onCreateCourse,
                              label: Text(l10n.courseCreate),
                            )
                          : cid != null && path != null
                          ? UButton.quiet(
                              key: ValueKey('onboarding-$key'),
                              compact: true,
                              onPressed: () => context.go('${Routes.course(cid)}/$path'),
                              label: Text(l10n.onboardingGo),
                            )
                          : null,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Text(l10n.sampleCreateHint, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              const CreateSampleCourseButton(),
              UButton.quiet(
                key: const ValueKey('onboarding-faq'),
                onPressed: () => context.push(Routes.teacherFaq),
                label: Text(l10n.faqTitle),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
