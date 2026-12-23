import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// A page of something the path names (a course, an activity…). go_router keeps one Page per path pattern, so going
/// from one course's page to the same page of another would keep the first one's State: what it loaded, what was
/// typed. Keyed by the path itself, the page starts over; a change of the query alone does not.
class KeyedRoute extends GoRoute {
  KeyedRoute({required super.path, required GoRouterWidgetBuilder builder, super.parentNavigatorKey, super.redirect, super.routes})
    : super(
        builder: (context, state) => KeyedSubtree(key: ValueKey(state.matchedLocation), child: builder(context, state)),
      );
}
