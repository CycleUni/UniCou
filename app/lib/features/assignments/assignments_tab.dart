import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/layout/list_detail.dart';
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
/// can create one, students see whether they have submitted. Wide windows show the selected assignment next
/// to the list; compact ones push `/courses/{cid}/assignments/{hid}`.
class AssignmentsTab extends ConsumerStatefulWidget {
  const AssignmentsTab({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<AssignmentsTab> createState() => _AssignmentsTabState();
}

class _AssignmentsTabState extends ConsumerState<AssignmentsTab> {
  String? _selectedId;

  String get _cid => widget.courseId;

  Future<void> _push(String path) async {
    await context.push(path);
    ref.invalidate(assignmentsProvider(_cid));
  }

  void _open(Assignment a) {
    if (WindowSize.of(context).showsTwoPanes) {
      setState(() => _selectedId = a.id);
    } else {
      _push('/courses/$_cid/assignments/${a.id}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final role = ref.watch(courseProvider(_cid)).value?.role;
    final list = ref.watch(assignmentsProvider(_cid));
    final staff = role?.isStaff ?? false;
    final archived = ref.watch(courseArchivedProvider(_cid));
    final twoPanes = WindowSize.of(context).showsTwoPanes;
    final now = DateTime.now();

    final listPane = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (staff && !archived)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton.icon(
                key: const ValueKey('hw-new'),
                onPressed: () => _push('/courses/$_cid/assignments/new'),
                icon: const Icon(Icons.add),
                label: Text(l10n.hwNew),
              ),
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => ref.refresh(assignmentsProvider(_cid).future),
            child: AsyncView<List<Assignment>>(
              value: list,
              loading: const SkeletonList(count: 4, itemHeight: 64),
              onRetry: () => ref.invalidate(assignmentsProvider(_cid)),
              describeError: ErrorCodeMapper.describe,
              isEmpty: (v) => v.isEmpty,
              empty: EmptyView(
                key: const ValueKey('hw-empty'),
                icon: Icons.assignment_outlined,
                message: staff ? l10n.hwEmpty : l10n.hwStudentEmpty,
              ),
              data: (items) => ListView.builder(
                padding: const EdgeInsets.only(bottom: 88),
                itemCount: items.length,
                itemBuilder: (context, i) {
                  final a = items[i];
                  return ListTile(
                    key: ValueKey('hw-${a.id}'),
                    selected: twoPanes && a.id == _selectedId,
                    leading: Icon(
                      a.mySubmission != null ? Icons.assignment_turned_in_outlined : Icons.assignment_outlined,
                      color: a.mySubmission != null ? Theme.of(context).colorScheme.primary : null,
                    ),
                    title: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text([hwDueLabel(l10n, a.dueAt), if (!staff) hwStudentState(l10n, a, now)].join(' · ')),
                    trailing: HwStatusChip(status: a.status),
                    onTap: () => _open(a),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );

    Widget? detail;
    if (twoPanes && _selectedId != null) {
      final a = list.value?.where((x) => x.id == _selectedId).firstOrNull;
      if (a != null) {
        detail = staff
            ? AssignmentStaffPage(
                key: ValueKey('hw-pane-${a.id}'),
                courseId: _cid,
                assignment: a,
                embedded: true,
                onDeleted: () => setState(() => _selectedId = null),
              )
            : AssignmentStudentPage(key: ValueKey('hw-pane-${a.id}'), courseId: _cid, assignment: a);
      }
    }

    return Material(
      child: role == null
          ? const Center(child: CircularProgressIndicator())
          : ListDetail(
              list: listPane,
              detail: detail,
              placeholder: EmptyView(icon: Icons.assignment_outlined, message: l10n.hwPickOne),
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
