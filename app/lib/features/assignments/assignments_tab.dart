import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/skeleton.dart';
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import 'assignment_detail_page.dart';
import 'assignment_labels.dart';
import 'assignment_models.dart';
import 'assignments_repository.dart';

/// Course "assignments" tab (T-HW-01, S-HW-01): every assignment by deadline; staff also see drafts and
/// can create one, students see whether they have submitted.
class AssignmentsTab extends ConsumerWidget {
  const AssignmentsTab({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final role = ref.watch(courseProvider(courseId)).value?.role;
    final list = ref.watch(assignmentsProvider(courseId));
    final staff = role?.isStaff ?? false;
    final archived = ref.watch(courseArchivedProvider(courseId));
    Future<void> open(String path) async {
      await context.push(path);
      ref.invalidate(assignmentsProvider(courseId));
    }

    final now = DateTime.now();
    return Material(
      child: role == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (staff && !archived)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: FilledButton.icon(
                        key: const ValueKey('hw-new'),
                        onPressed: () => open('/courses/$courseId/assignments/new'),
                        icon: const Icon(Icons.add),
                        label: Text(l10n.hwNew),
                      ),
                    ),
                  ),
                Expanded(
                  child: AsyncView<List<Assignment>>(
                    value: list,
                    loading: const SkeletonList(count: 4, itemHeight: 64),
                    onRetry: () => ref.invalidate(assignmentsProvider(courseId)),
                    describeError: ErrorCodeMapper.describe,
                    isEmpty: (v) => v.isEmpty,
                    empty: EmptyView(
                      key: const ValueKey('hw-empty'),
                      icon: Icons.assignment_outlined,
                      message: staff ? l10n.hwEmpty : l10n.hwStudentEmpty,
                    ),
                    data: (items) => RefreshIndicator(
                      onRefresh: () => ref.refresh(assignmentsProvider(courseId).future),
                      child: ListView.builder(
                        padding: const EdgeInsets.only(bottom: 88),
                        itemCount: items.length,
                        itemBuilder: (context, i) {
                          final a = items[i];
                          return ListTile(
                            key: ValueKey('hw-${a.id}'),
                            leading: Icon(
                              a.mySubmission != null ? Icons.assignment_turned_in_outlined : Icons.assignment_outlined,
                              color: a.mySubmission != null ? Theme.of(context).colorScheme.primary : null,
                            ),
                            title: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                            subtitle: Text([hwDueLabel(l10n, a.dueAt), if (!staff) hwStudentState(l10n, a, now)].join(' · ')),
                            trailing: HwStatusChip(status: a.status),
                            onTap: () => open('/courses/$courseId/assignments/${a.id}'),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

/// `/courses/{cid}/assignments/{hid}`: submissions for staff, the upload page for students.
class AssignmentRoutePage extends ConsumerWidget {
  const AssignmentRoutePage({super.key, required this.courseId, required this.assignmentId});
  final String courseId;
  final String assignmentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final role = ref.watch(courseProvider(courseId)).value?.role;
    final list = ref.watch(assignmentsProvider(courseId));
    if (role == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return list.when(
      skipLoadingOnRefresh: true,
      loading: () => const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (e, _) => Scaffold(
        appBar: AppBar(),
        body: AsyncView<void>(
          value: AsyncError(e, StackTrace.empty),
          data: (_) => const SizedBox.shrink(),
          onRetry: () => ref.invalidate(assignmentsProvider(courseId)),
          describeError: ErrorCodeMapper.describe,
        ),
      ),
      data: (items) {
        final a = items.where((x) => x.id == assignmentId).firstOrNull;
        if (a == null) {
          return Scaffold(
            appBar: AppBar(),
            body: EmptyView(key: const ValueKey('hw-missing'), icon: Icons.assignment_late_outlined, message: l10n.hwMissing),
          );
        }
        return role.isStaff
            ? AssignmentStaffPage(courseId: courseId, assignment: a)
            : AssignmentStudentPage(courseId: courseId, assignment: a);
      },
    );
  }
}
