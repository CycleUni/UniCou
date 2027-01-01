/// Sample course (SDD §22.44): the button that makes it and the banner inside it that removes it.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';

/// Makes the teacher's sample course (or finds the one they have) and opens its questions.
class CreateSampleCourseButton extends ConsumerStatefulWidget {
  const CreateSampleCourseButton({super.key});

  @override
  ConsumerState<CreateSampleCourseButton> createState() => _CreateSampleCourseButtonState();
}

class _CreateSampleCourseButtonState extends ConsumerState<CreateSampleCourseButton> {
  bool _busy = false;

  Future<void> _create() async {
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _busy = true);
    try {
      final course = await ref.read(coursesRepositoryProvider).createSample();
      container.invalidate(coursesProvider);
      if (mounted) context.go(Routes.courseTab(course.id, 'activities'));
    } on Object catch (e) {
      if (mounted) showToast(context, ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => UButton.secondary(
    key: const ValueKey('create-sample-course'),
    busy: _busy,
    onPressed: _busy ? null : _create,
    icon: AppIcons.graduationCap,
    label: Text(AppLocalizations.of(context).sampleCreate),
  );
}

/// At the top of a sample course, for its primary teacher: what it is, and one tap to remove it.
class SampleCourseBanner extends ConsumerStatefulWidget {
  const SampleCourseBanner({super.key, required this.course, this.enabled = true});
  final CourseDetail course;

  /// False: [course] is the saved copy, so the button waits.
  final bool enabled;

  @override
  ConsumerState<SampleCourseBanner> createState() => _SampleCourseBannerState();
}

class _SampleCourseBannerState extends ConsumerState<SampleCourseBanner> {
  bool _busy = false;

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: l10n.sampleDeleteConfirmTitle,
      message: l10n.sampleDeleteConfirm,
      confirmLabel: l10n.sampleDelete,
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      await container.read(coursesRepositoryProvider).deleteSample(widget.course.id);
      forgetSavedCourse(container.read, widget.course.id);
      if (!mounted) return;
      final toast = UToaster.of(context);
      context.go(Routes.courses);
      container.invalidate(coursesProvider);
      toast.show(l10n.sampleDeleted);
    } on Object catch (e) {
      if (mounted) showToast(context, ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UNotice(
      key: const ValueKey('sample-banner'),
      atPageTop: true,
      icon: AppIcons.info,
      message: Text(l10n.sampleBanner),
      actions: [
        UButton.quiet(
          key: const ValueKey('delete-sample'),
          onPressed: _busy || !widget.enabled ? null : _delete,
          label: Text(l10n.sampleDelete),
        ),
      ],
    );
  }
}
