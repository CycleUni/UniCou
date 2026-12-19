import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../home/home_hints.dart';
import '../home/home_repository.dart';

/// What the course list says is new in one course, in words for a screen reader ("3 new announcements, 1 new message"), or null
/// when nothing is. Assignments are Home's to-do rows for the course ([assignments]).
String? courseNewLabel(AppLocalizations l10n, CourseNew c, {int assignments = 0}) {
  final parts = [
    if (c.announcements > 0) l10n.courseNewAnnouncements(c.announcements),
    if (c.messages > 0) l10n.courseNewMessages(c.messages),
    if (c.discussions > 0) l10n.courseNewDiscussions(c.discussions),
    if (assignments > 0) l10n.courseNewAssignments(assignments),
  ];
  return parts.isEmpty ? null : parts.join(l10n.courseNewSeparator);
}

/// A count pill on a course line: the total of what is new (never colour alone: it is a number, and the line's semantics list
/// the parts). Nothing when there is nothing new. Fed by Home's live hints and the server's counts (see [courseNewProvider]).
class CourseNewBadge extends ConsumerWidget {
  const CourseNewBadge({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(courseNewProvider.select((m) => m[courseId])) ?? const CourseNew();
    final todo = ref.watch(homeProvider.select((h) => h.value?.todo.where((t) => t.courseId == courseId && !t.isReview).length ?? 0));
    final label = courseNewLabel(AppLocalizations.of(context), c, assignments: todo);
    if (label == null) return const SizedBox.shrink();
    final total = c.total + todo;
    final colors = context.appColors;
    return Semantics(
      container: true,
      label: label,
      child: ExcludeSemantics(
        child: Container(
          key: ValueKey('course-new-$courseId'),
          constraints: const BoxConstraints(minWidth: 22),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(color: colors.accent, borderRadius: BorderRadius.circular(11)),
          child: Text(
            total > 99 ? '99+' : '$total',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelSmall!.copyWith(color: colors.onAccent, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}
