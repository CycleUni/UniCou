import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/skeleton.dart';
import 'course_form_dialog.dart';
import 'course_models.dart';
import 'courses_repository.dart';

String courseRoleLabel(AppLocalizations l10n, CourseRole r) => switch (r) {
  CourseRole.owner => l10n.courseRoleOwner,
  CourseRole.ta => l10n.courseRoleTa,
  CourseRole.student => l10n.courseRoleStudent,
};

/// S-CRS-02 / T-CRS-01: my courses. Cards up to medium, a table from expanded (SDD §16.10).
class CourseListPage extends ConsumerWidget {
  const CourseListPage({super.key});

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final created = await showCourseFormDialog(context);
    if (created == null || !context.mounted) return;
    ref.invalidate(coursesProvider);
    context.go(Routes.course(created.id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(authStateProvider);
    final user = me is SignedIn ? me : null;
    final canCreate = user?.canCreateCourses ?? false;
    final canJoin = user?.canJoinCourses ?? false;
    final courses = ref.watch(coursesProvider);
    final Widget? fab = canCreate
        ? FloatingActionButton.extended(
            key: const ValueKey('create-course'),
            onPressed: () => _create(context, ref),
            icon: const Icon(Icons.add),
            label: Text(l10n.courseCreate),
          )
        : canJoin
        ? FloatingActionButton.extended(
            key: const ValueKey('join-course'),
            onPressed: () => context.go(Routes.joinCourse),
            icon: const Icon(Icons.vpn_key_outlined),
            label: Text(l10n.courseJoin),
          )
        : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.coursesTitle),
        actions: [
          IconButton(
            key: const ValueKey('go-archived'),
            tooltip: l10n.archivedCoursesTitle,
            icon: const Icon(Icons.archive_outlined),
            onPressed: () => context.go(Routes.archivedCourses),
          ),
          if (user?.role == GlobalRole.admin)
            IconButton(
              key: const ValueKey('go-admin'),
              tooltip: l10n.adminTitle,
              icon: const Icon(Icons.admin_panel_settings_outlined),
              onPressed: () => context.go(Routes.adminUsers),
            ),
        ],
      ),
      floatingActionButton: fab,
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(coursesProvider.future),
        child: AsyncView(
          value: courses,
          loading: const SkeletonList(),
          onRetry: () => ref.invalidate(coursesProvider),
          describeError: ErrorCodeMapper.describe,
          isEmpty: (list) => list.isEmpty,
          empty: EmptyView(
            key: const ValueKey('courses-empty'),
            icon: Icons.school_outlined,
            message: canCreate ? l10n.coursesEmptyTeacher : (canJoin ? l10n.coursesEmptyStudent : l10n.coursesEmptyOther),
            action: canCreate
                ? FilledButton(onPressed: () => _create(context, ref), child: Text(l10n.courseCreateFirst))
                : canJoin
                ? FilledButton(onPressed: () => context.go(Routes.joinCourse), child: Text(l10n.courseJoin))
                : null,
          ),
          data: (list) => WindowSize.of(context).showsTwoPanes ? _CourseTable(list) : _CourseCards(list),
        ),
      ),
    );
  }
}

class _CourseCards extends StatelessWidget {
  const _CourseCards(this.courses);
  final List<CourseSummary> courses;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final wide = WindowSize.of(context) == WindowSize.medium;
    return GridView.builder(
      key: const ValueKey('course-cards'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: wide ? 2 : 1,
        mainAxisExtent: 96,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
      ),
      itemCount: courses.length,
      itemBuilder: (context, i) {
        final c = courses[i];
        return Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => context.go(Routes.course(c.id)),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (c.semester != null && c.semester!.isNotEmpty) c.semester!,
                      courseRoleLabel(l10n, c.role),
                      if (!c.visibleToStudents) l10n.courseHiddenFromStudents,
                    ].join(' · '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CourseTable extends StatelessWidget {
  const _CourseTable(this.courses);
  final List<CourseSummary> courses;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SingleChildScrollView(
      key: const ValueKey('course-table'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
      child: SizedBox(
        width: double.infinity,
        child: DataTable(
          showCheckboxColumn: false,
          columns: [
            DataColumn(label: Text(l10n.courseFieldTitle)),
            DataColumn(label: Text(l10n.courseFieldSemester)),
            DataColumn(label: Text(l10n.courseFieldRole)),
          ],
          rows: [
            for (final c in courses)
              DataRow(
                onSelectChanged: (_) => context.go(Routes.course(c.id)),
                cells: [
                  DataCell(Text(c.title)),
                  DataCell(Text(c.semester ?? '')),
                  DataCell(Text([courseRoleLabel(l10n, c.role), if (!c.visibleToStudents) l10n.courseHiddenFromStudents].join(' · '))),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
