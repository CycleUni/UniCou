/// A new teacher's three steps (SDD §22.44): import the roster, run a class, export grades. It shows on the course
/// list until the teacher closes it or has a second course of their own; closing is kept on the account (every device,
/// every sign-in), and the 「?」 on the course list brings it back.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../courses/course_models.dart';
import 'sample_course.dart';

const onboardingHiddenKey = 'uc_onboarding_hidden';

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
      final hidden = (await SharedPreferences.getInstance()).getBool(onboardingHiddenKey) ?? false;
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
    try {
      await (await SharedPreferences.getInstance()).setBool(onboardingHiddenKey, true);
    } on Object {
      // Not persisted here.
    }
    await _remember();
  }

  /// The 「?」 button: shows the guide again until it is closed (not remembered as open).
  void reopen() => state = false;
}

/// The teacher's own real courses among [courses] (a sample course does not count).
List<CourseSummary> ownCourses(List<CourseSummary> courses) => [
  for (final c in courses)
    if (c.role == CourseRole.owner && !c.isSample) c,
];

class OnboardingCard extends ConsumerWidget {
  const OnboardingCard({super.key, required this.courses});

  final List<CourseSummary> courses;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final own = ownCourses(courses);
    if (own.length > 1 || ref.watch(onboardingHiddenProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // With one course of their own, each step opens its page there.
    final cid = own.isEmpty ? null : own.single.id;
    final steps = [
      ('roster', l10n.onboardingStepRoster, l10n.onboardingStepRosterHint, 'roster/import'),
      ('class', l10n.onboardingStepClass, l10n.onboardingStepClassHint, 'attendance'),
      ('export', l10n.onboardingStepExport, l10n.onboardingStepExportHint, 'stats/exports'),
    ];
    return UCard(
      key: const ValueKey('onboarding-card'),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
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
          for (final (i, (key, title, hint, path)) in steps.indexed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 24, child: Text('${i + 1}.', style: theme.textTheme.titleSmall)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleSmall),
                        Text(hint, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  if (cid != null)
                    UButton.quiet(
                      key: ValueKey('onboarding-$key'),
                      compact: true,
                      onPressed: () => context.go('${Routes.course(cid)}/$path'),
                      label: Text(l10n.onboardingGo),
                    ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Text(l10n.sampleCreateHint, style: theme.textTheme.bodySmall),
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
