import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/skeleton.dart';
import 'course_periods_card.dart';
import 'courses_repository.dart';
import 'join_code_card.dart';
import 'meetings_editor.dart';

/// Right after a course is created: the two things a new course needs before class, as numbered steps —
/// when it meets (a range of class periods; the period table itself is optional) and how students join (the
/// join code). Everything here also lives in the settings tab; "skip" is always allowed.
class CourseSetupPage extends ConsumerStatefulWidget {
  const CourseSetupPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<CourseSetupPage> createState() => _CourseSetupPageState();
}

class _CourseSetupPageState extends ConsumerState<CourseSetupPage> {
  final _times = GlobalKey<MeetingTimesCardState>();

  @override
  Widget build(BuildContext context) {
    final courseId = widget.courseId;
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final course = ref.watch(courseProvider(courseId));
    void done() {
      // Students may have joined while this page was open: the course page must not say that there are none.
      ref.invalidate(courseProvider(courseId));
      context.go(Routes.course(courseId));
    }

    // Class times added here but not saved yet go in now; a problem with them keeps the page open.
    Future<void> finish() async {
      if ((await _times.currentState?.saveEdits() ?? true) && context.mounted) done();
    }

    return UPage(
      // The course's own name heads the page and stays in the running head on the way down the steps.
      title: Text(course.value?.title ?? l10n.courseSetupTitle),
      showTitle: course.hasValue,
      documentTitle: l10n.courseSetupTitle,
      automaticallyImplyLeading: false,
      actions: [UButton.quiet(key: const ValueKey('setup-skip'), onPressed: done, label: Text(l10n.courseSetupSkip))],
      body: AsyncView(
        value: course,
        loading: const SkeletonList(count: 2),
        onRetry: () => ref.invalidate(courseProvider(courseId)),
        describeError: ErrorCodeMapper.describe,
        errorSubject: l10n.courseSetupTitle,
        data: (c) => ListView(
          key: const ValueKey('course-setup'),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32).clearOfBottom(context),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(l10n.courseSetupIntro, style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 20),
                    _Step(number: 1, title: l10n.courseSetupStepTimes),
                    MeetingTimesCard(key: _times, course: c),
                    const SizedBox(height: 8),
                    UExpander(
                      key: const ValueKey('setup-periods'),
                      title: Text(l10n.courseSetupPeriodsOptional, style: theme.textTheme.bodyMedium),
                      children: [CoursePeriodsCard(course: c)],
                    ),
                    const SizedBox(height: 20),
                    _Step(number: 2, title: l10n.courseSetupStepJoin, hint: l10n.courseSetupStepJoinHint),
                    JoinCodeCard(course: c),
                    const SizedBox(height: 28),
                    UWidePrimary(
                      child: UButton(
                        key: const ValueKey('setup-done'),
                        onPressed: finish,
                        icon: AppIcons.check,
                        label: Text(l10n.courseSetupDone),
                        expand: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.title, this.hint});
  final int number;
  final String title;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: hint == null ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: scheme.primary,
            child: Text(
              '$number',
              style: TextStyle(color: scheme.onPrimary, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                if (hint != null) Text(hint!, style: theme.textTheme.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
