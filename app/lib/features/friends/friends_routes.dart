import 'package:material_ui/material_ui.dart';

import '../../core/routing/keyed_route.dart';
import '../friends/profile_page.dart';

/// Share links `<site>/@username` (SDD §22.13), open signed in or out; `?pass=` comes from a friend pass QR.
final profileRoute = KeyedRoute(
  path: '/@:username',
  builder: (_, state) => ProfilePage(
    key: ValueKey('profile-${state.pathParameters['username']}'),
    username: state.pathParameters['username']!,
    pass: state.uri.queryParameters['pass'],
  ),
);
