import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/skeleton.dart';
import 'course_list_page.dart' show CourseRuledList;
import 'courses_repository.dart';

/// `/courses/archived`: the user's archived courses, newest archived first. They open read-only.
class ArchivedCoursesPage extends ConsumerWidget {
  const ArchivedCoursesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final courses = ref.watch(archivedCoursesProvider);
    return UPage(
      leading: UBackButton(key: const ValueKey('archived-back'), onPressed: () => context.go(Routes.courses)),
      title: Text(l10n.archivedCoursesTitle),
      body: URefresh(
        onRefresh: () => ref.refresh(archivedCoursesProvider.future),
        child: AsyncView(
          value: courses,
          loading: const SkeletonList(),
          onRetry: () => ref.invalidate(archivedCoursesProvider),
          describeError: ErrorCodeMapper.describe,
          isEmpty: (list) => list.isEmpty,
          empty: EmptyView(
            key: const ValueKey('archived-empty'),
            icon: AppIcons.archive,
            message: l10n.archivedCoursesEmpty,
            hint: l10n.emptyArchivedHint,
          ),
          data: (list) => CourseRuledList(key: const ValueKey('archived-list'), courses: list, archived: true),
        ),
      ),
    );
  }
}
