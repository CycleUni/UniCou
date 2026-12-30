import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../onboarding/onboarding_card.dart' show onboardingHintKey, ownCourses;
import 'courses_repository.dart';

/// The key the account keeps once the line is closed (PATCH /me `dismiss_hint`).
const courseMenuHintKey = 'course_menu_groups';

/// Closed in this run, whether or not the account could be told.
final _closedProvider = NotifierProvider<_Closed, bool>(_Closed.new);

class _Closed extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    return false;
  }

  Future<void> close() async {
    state = true;
    try {
      await ref.read(sessionProvider).updateMe(dismissHint: courseMenuHintKey);
    } on Object {
      // Offline: gone for this run, back at the next start.
    }
  }
}

/// On the class page, scrolling with it: never beside an open question. One line for teachers who knew the course menu before it became five groups; nothing for the others. The account does not
/// say how old it is, so knowing the menu means: the getting-started guide was closed, or there is a second course of their
/// own (what retires the guide).
class CourseMenuNotice extends ConsumerWidget {
  const CourseMenuNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authStateProvider);
    if (auth is! SignedIn || auth.role == GlobalRole.student || auth.dismissedHints.contains(courseMenuHintKey)) {
      return const SizedBox.shrink();
    }
    if (ref.watch(_closedProvider)) return const SizedBox.shrink();
    // Only a list already read: the line is not worth a request.
    // ignore: deprecated_member_use
    final courses = ref.exists(coursesProvider) ? ref.watch(coursesProvider).value : null;
    if (!auth.dismissedHints.contains(onboardingHintKey) && ownCourses(courses ?? const []).length < 2) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return UNotice(
      key: const ValueKey('course-menu-notice'),
      atPageTop: true,
      icon: AppIcons.info,
      message: Text(l10n.courseMenuMoved),
      closeKey: const ValueKey('course-menu-notice-close'),
      closeTooltip: l10n.close,
      onClose: () => unawaited(ref.read(_closedProvider.notifier).close()),
    );
  }
}
