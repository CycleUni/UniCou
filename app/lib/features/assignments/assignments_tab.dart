import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/list_detail.dart';
import '../../core/realtime/away_from_list.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/action_bar.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/new_content_chip.dart';
import '../../shared/widgets/skeleton.dart';
import '../ai_changes/ai_mark.dart';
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
    final away = AwayFromList(ref, _cid, ledger: ref.read(hintLedgerProvider((_cid, 'assignments'))), scopes: const ['assignments']);
    await context.push(path);
    if (!mounted || away.mayHaveChanged || ref.read(assignmentsProvider(_cid).notifier).missedOwn) {
      container.invalidate(assignmentsProvider(_cid));
    }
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
    final course = ref.watch(courseProvider(_cid));
    final role = course.value?.role;
    final list = ref.watch(assignmentsProvider(_cid));
    final staff = role?.isStaff ?? false;
    final archived = ref.watch(courseArchivedProvider(_cid));
    final zone = ref.watch(courseZoneProvider(_cid));
    final twoPanes = ListDetail.isSideBySide(context);
    final now = DateTime.now();
    final news = ref.watch(assignmentsIncomingProvider(_cid).select((i) => i.count));

    final none = list.value?.isEmpty ?? false;
    final listPane = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (news > 0)
          NewContentChip(label: l10n.liveNewAssignments(news), onTap: () => ref.read(assignmentsProvider(_cid).notifier).showIncoming()),
        Expanded(
          child: URefresh(
            onRefresh: () => ref.refresh(assignmentsProvider(_cid).future),
            child: UHeadBody(
              // The empty view has the button then.
              head: staff && !archived && !none
                  ? ActionBar(
                      primary: UButton(
                        key: const ValueKey('hw-new'),
                        onPressed: () => _push('/courses/$_cid/assignments/new'),
                        icon: AppIcons.plus,
                        label: Text(l10n.hwNew),
                      ),
                    )
                  : null,
              slivers: [
                AsyncView<List<Assignment>>.sliver(
                  value: list,
                  loading: const SkeletonList(count: 4, itemHeight: 80, ruled: true),
                  onRetry: () => ref.invalidate(assignmentsProvider(_cid)),
                  describeError: ErrorCodeMapper.describe,
                  isEmpty: (v) => v.isEmpty,
                  // D22: staff create the first assignment from the empty state; students get the next step.
                  empty: EmptyView(
                    key: const ValueKey('hw-empty'),
                    icon: AppIcons.clipboardList,
                    message: staff ? l10n.hwEmpty : l10n.hwStudentEmpty,
                    action: staff && !archived
                        ? UButton(
                            key: const ValueKey('hw-empty-new'),
                            onPressed: () => _push('/courses/$_cid/assignments/new'),
                            icon: AppIcons.plus,
                            label: Text(l10n.hwNew),
                          )
                        : null,
                  ),
                  data: (all) {
                    // A student sees what can still be handed in first.
                    final items = staff
                        ? all
                        : [...all.where((a) => a.acceptsSubmissions(now)), ...all.where((a) => !a.acceptsSubmissions(now))];
                    return SliverPadding(
                      // Ruled rows inside the 16 px page margin.
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
                      sliver: SliverList.builder(
                        itemCount: items.length,
                        itemBuilder: (context, i) {
                          final a = items[i];
                          return UListRow(
                            key: ValueKey('hw-${a.id}'),
                            first: i == 0,
                            selected: twoPanes && a.id == _selectedId,
                            leading: Icon(
                              a.mySubmission != null ? AppIcons.clipboardCheck : AppIcons.clipboardList,
                              color: a.mySubmission != null ? context.appColors.accent : null,
                            ),
                            title: AiMarked(
                              courseId: _cid,
                              target: 'assignment',
                              id: a.id,
                              child: Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                            ),
                            subtitle: Text([hwDueLabel(l10n, a.dueAt, zone), if (!staff) hwStudentState(l10n, a, now)].join(' · ')),
                            trailing: HwStatusChip(status: a.status),
                            onTap: () => _open(a),
                          );
                        },
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );

    Widget? detail;
    if (_selectedId != null) {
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
      // D7: a failed role load shows the error and a retry (as in CourseRoleGate), not an endless spinner.
      // Back is the course shell's own button, which stays above this tab.
      child: role == null
          ? (course.hasError
                ? ErrorView(error: course.error!, describe: ErrorCodeMapper.describe, onRetry: () => ref.invalidate(courseProvider(_cid)))
                : const ULoading())
          : ListDetail(
              list: listPane,
              detail: detail,
              onCloseDetail: () => setState(() => _selectedId = null),
              nothingToPick: none,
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
    final course = ref.watch(courseProvider(courseId));
    final role = course.value?.role;
    final list = ref.watch(assignmentsProvider(courseId));
    // Until the assignment is here to name the page: the same head as the student's page, named but without a title.
    final name = Text(l10n.tabAssignments);
    if (role == null) {
      // D7: a failed role load is an error with a retry; the top bar keeps the way back.
      return UPage(
        title: name,
        showTitle: false,
        body: course.hasError
            ? ErrorView(
                error: course.error!,
                subject: l10n.tabAssignments,
                describe: ErrorCodeMapper.describe,
                onRetry: () => ref.invalidate(courseProvider(courseId)),
              )
            : const ULoading(),
      );
    }
    return list.when(
      skipLoadingOnRefresh: true,
      loading: () => UPage(title: name, showTitle: false, body: const ULoading()),
      error: (e, _) => UPage(
        title: name,
        showTitle: false,
        body: AsyncView<void>(
          value: AsyncError(e, StackTrace.empty),
          data: (_) => const SizedBox.shrink(),
          onRetry: () => ref.invalidate(assignmentsProvider(courseId)),
          describeError: ErrorCodeMapper.describe,
          errorSubject: l10n.tabAssignments,
        ),
      ),
      data: (items) {
        final a = items.where((x) => x.id == assignmentId).firstOrNull;
        if (a == null) {
          return UPage(
            title: name,
            showTitle: false,
            body: EmptyView(
              key: const ValueKey('hw-missing'),
              icon: AppIcons.clipboardX,
              kind: EmptyKind.notFound,
              message: l10n.hwMissing,
              hint: l10n.emptyNotFoundHint,
            ),
          );
        }
        return role.isStaff
            ? AssignmentStaffPage(courseId: courseId, assignment: a)
            : AssignmentStudentPage(courseId: courseId, assignment: a);
      },
    );
  }
}
