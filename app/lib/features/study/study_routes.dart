import 'package:go_router/go_router.dart';

import '../../core/routing/routes.dart';
import '../study/study_page.dart';

/// Spaced review of missed questions (SDD §22.52).
final studyRoute = GoRoute(path: Routes.study, builder: (_, _) => const StudyPage());
