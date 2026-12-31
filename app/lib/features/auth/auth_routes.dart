import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../../core/routing/routes.dart';
import '../auth/consent_page.dart';
import '../auth/login_page.dart';
import '../auth/splash_page.dart';
import 'teacher_invite_page.dart';

/// Splash, sign-in and the terms-changed page.
List<RouteBase> authRoutes() => [
  GoRoute(path: Routes.splash, builder: (_, _) => const SplashPage()),
  GoRoute(path: Routes.login, builder: (_, _) => const LoginPage()),
  GoRoute(path: Routes.consent, builder: (_, _) => const ConsentPage()),
];

/// A teacher invitation link (SDD §22.114). Another link is another page.
final teacherInviteRoute = GoRoute(
  path: Routes.teacherInvite,
  builder: (_, state) {
    final token = state.uri.queryParameters['key'] ?? '';
    return TeacherInvitePage(key: ValueKey('teacher-invite-$token'), token: token);
  },
);
