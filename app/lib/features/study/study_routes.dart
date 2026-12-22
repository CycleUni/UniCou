import 'package:go_router/go_router.dart';

import '../../core/routing/routes.dart';

/// The address of the review in notifications already sent (SDD §22.52): the review section of the questions page.
final studyRoute = GoRoute(path: Routes.study, redirect: (_, _) => Routes.questionsReview);
