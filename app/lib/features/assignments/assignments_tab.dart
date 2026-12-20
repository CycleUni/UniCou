import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/list_detail.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/new_content_chip.dart';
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
    final container = ProviderScope.containerOf(context, listen: false);
    await context.push(path);
    container.invalidate(assignmentsProvider(_cid));
  }

  void _open(Assignment a) {
    if (ListDetail.isSideBySide(context)) {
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
    final twoPanes = ListDetail.isSideBySide(context);
    final now = DateTime.now();
    final news = ref.watch(assignmentsIncomingProvider(_cid).select((i) => i.count));

    final listPane = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (staff && !archived)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: UButton(
                key: const ValueKey('hw-new'),
                onPressed: () => _push('/courses/$_cid/assignments/new'),
                icon: AppIcons.plus,
                label: Text(l10n.hwNew),
              ),
            ),
          ),
        if (news > 0)
          NewContentChip(label: l10n.liveNewAssignments(news), onTap: () => ref.read(assignmentsProvider(_cid).notifier).showIncoming()),
        Expanded(
          child: URefresh(
            onRefresh: () => ref.refresh(assignmentsProvider(_cid).future),
            child: AsyncView<List<Assignment>>(
              value: list,
              loading: const SkeletonList(count: 4, itemHeight: 64),
              onRetry: () => ref.invalidate(assignmentsProvider(_cid)),
              describeError: ErrorCodeMapper.describe,
              isEmpty: (v) => v.isEmpty,
              empty: EmptyView(
                key: const ValueKey('hw-empty'),
                icon: AppIcons.clipboardList,
                message: staff ? l10n.hwEmpty : l10n.hwStudentEmpty,
              ),
              data: (items) => ListView.builder(
                padding: const EdgeInsets.only(bottom: 88),
                itemCount: items.length,
                itemBuilder: (context, i) {
                  final a = items[i];
                  return URow(
                    key: ValueKey('hw-${a.id}'),
                    selected: twoPanes && a.id == _selectedId,
                    leading: Icon(
                      a.mySubmission != null ? AppIcons.clipboardCheck : AppIcons.clipboardList,
                      color: a.mySubmission != null ? context.appColors.accent : null,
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

    // Tab pages sit in the shell's nested navigator: give the rows a paper ground of their own.
    return ColoredBox(
      color: context.appColors.paper,
      child: role == null
          ? const ULoading()
          : ListDetail(
              list: listPane,
              detail: detail,
              placeholder: EmptyView(icon: AppIcons.clipboardList, message: l10n.hwPickOne),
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
    if (role == null) return const UPage(body: ULoading());
    return list.when(
      skipLoadingOnRefresh: true,
      loading: () => const UPage(body: ULoading()),
      error: (e, _) => UPage(
        topBar: const UTopBar(),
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
          return UPage(
            topBar: const UTopBar(),
            body: EmptyView(key: const ValueKey('hw-missing'), icon: AppIcons.clipboardX, message: l10n.hwMissing),
          );
        }
        return role.isStaff
            ? AssignmentStaffPage(courseId: courseId, assignment: a)
            : AssignmentStudentPage(courseId: courseId, assignment: a);
      },
    );
  }
}
