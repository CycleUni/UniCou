import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';

import '../../core/routing/routes.dart';
import 'guest_page.dart';

final guestRoute = GoRoute(
  path: Routes.guest,
  builder: (_, state) {
    final code = state.uri.queryParameters['code'];
    return GuestPage(key: ValueKey('guest-${code ?? ''}'), code: code);
  },
);
