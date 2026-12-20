import 'package:go_router/go_router.dart';

import '../../core/routing/routes.dart';
import '../onboarding/teacher_faq_page.dart';

/// Teacher FAQ and support contact (SDD §22.44).
final teacherFaqRoute = GoRoute(path: Routes.teacherFaq, builder: (_, _) => const TeacherFaqPage());
