import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../../core/routing/keyed_route.dart';
import '../../core/routing/routes.dart';
import '../activities/question_import_page.dart';
import 'practice_page.dart';
import 'question_editor_page.dart';
import 'question_set_page.dart';
import 'questions_page.dart';
import 'shared_set_page.dart';

/// A share link (SDD §22.82). Another link is another page, though the path is the same.
final sharedQuestionsRoute = GoRoute(
  path: Routes.sharedQuestions,
  builder: (_, state) {
    final token = state.uri.queryParameters['key'] ?? '';
    return SharedSetPage(key: ValueKey('shared-set-$token'), token: token);
  },
);

/// The questions branch of the top-level shell (SDD §22.74). A set, its practice, the editor and the import open full
/// screen above the shell, with the page they came from below them.
StatefulShellBranch questionsBranch(GlobalKey<NavigatorState> rootNavigatorKey) => StatefulShellBranch(
  routes: [
    GoRoute(
      path: Routes.questions,
      builder: (_, state) => QuestionsPage(
        // A link straight to a set comes back to the sets.
        section: state.uri.path == Routes.questions ? QuestionsSection.byName(state.uri.queryParameters['tab']) : QuestionsSection.sets,
      ),
      routes: [
        // Before :id, so `import` is never read as a set.
        GoRoute(parentNavigatorKey: rootNavigatorKey, path: 'import', builder: (_, _) => const QuestionImportPage()),
        KeyedRoute(
          parentNavigatorKey: rootNavigatorKey,
          path: ':id',
          builder: (_, state) =>
              QuestionSetPage(setId: state.pathParameters['id']!, selectAll: state.uri.queryParameters['select'] == 'all'),
          routes: [
            KeyedRoute(
              parentNavigatorKey: rootNavigatorKey,
              path: 'practice',
              builder: (_, state) => PracticePage(
                setId: state.pathParameters['id']!,
                onlyWrong: state.uri.queryParameters['only'] == 'wrong',
                shuffle: state.uri.queryParameters['shuffle'] == '1',
                parts: {for (final p in (state.uri.queryParameters['parts'] ?? '').split(',')) ?int.tryParse(p)},
              ),
            ),
            KeyedRoute(
              parentNavigatorKey: rootNavigatorKey,
              path: 'edit',
              builder: (_, state) => QuestionEditorPage(setId: state.pathParameters['id']!, itemId: state.uri.queryParameters['item']),
            ),
          ],
        ),
      ],
    ),
  ],
);
