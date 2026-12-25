import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/projector_window.dart';

export '../../core/platform/projector_window.dart';

/// Whether leaving the page of [context] means closing its window: it is the page the projector window was opened on, not
/// one opened over it (a question's results over the slides go back to the slides). The console that the page's address has
/// under it must never show there: the class would see it.
bool inProjectorWindow(BuildContext context, WidgetRef ref) {
  if (!ref.read(projectorWindowProvider).isOwn) return false;
  if (ModalRoute.of(context)?.settings is! Page) return false;
  return GoRouter.maybeOf(context)?.routerDelegate.currentConfiguration.matches.lastOrNull is! ImperativeRouteMatch;
}
