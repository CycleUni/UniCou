import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/skeleton.dart';
import 'course_list_page.dart' show courseRoleLabel;
import 'courses_repository.dart';

/// `/courses/archived`: the user's archived courses, newest archived first. They open read-only.
class ArchivedCoursesPage extends ConsumerWidget {
  const ArchivedCoursesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final courses = ref.watch(archivedCoursesProvider);
    final fmt = DateFormat('yyyy-MM-dd');
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(key: const ValueKey('archived-back'), onPressed: () => context.go(Routes.courses)),
        title: Text(l10n.archivedCoursesTitle),
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(archivedCoursesProvider.future),
        child: AsyncView(
          value: courses,
          loading: const SkeletonList(),
          onRetry: () => ref.invalidate(archivedCoursesProvider),
          describeError: ErrorCodeMapper.describe,
          isEmpty: (list) => list.isEmpty,
          empty: EmptyView(key: const ValueKey('archived-empty'), icon: Icons.archive_outlined, message: l10n.archivedCoursesEmpty),
          data: (list) => ListView.separated(
            key: const ValueKey('archived-list'),
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: list.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final c = list[i];
              return ListTile(
                key: ValueKey('archived-${c.id}'),
                leading: const Icon(Icons.archive_outlined),
                title: Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  [
                    if (c.semester != null && c.semester!.isNotEmpty) c.semester!,
                    courseRoleLabel(l10n, c.role),
                    if (c.archivedAt != null) l10n.courseArchivedOn(fmt.format(DateTime.fromMillisecondsSinceEpoch(c.archivedAt!))),
                  ].join(' · '),
                ),
                onTap: () => context.go(Routes.course(c.id)),
              );
            },
          ),
        ),
      ),
    );
  }
}
