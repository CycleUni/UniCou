import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/list_detail.dart';
import '../../core/routing/routes.dart';
import '../auth/account_page.dart';

/// The account page and its sections, above the top-level shell like the notification center: the account button of
/// every top-level page pushes it, and back returns there (Home when it was opened from a link).
final accountRoute = GoRoute(
  path: Routes.me,
  builder: (_, _) => const AccountPage(),
  routes: [
    GoRoute(
      path: ':section',
      redirect: (_, state) => AccountSection.byPath(state.pathParameters['section']) == null ? Routes.me : null,
      // Wide windows show the menu beside the section: switching sections swaps the page in place.
      pageBuilder: (context, state) {
        final page = AccountPage(section: AccountSection.byPath(state.pathParameters['section']));
        return _SectionPage(key: state.pageKey, animated: !ListDetail.isSideBySide(context), child: page);
      },
    ),
  ],
);

/// The usual page transition, or none ([animated] false). One page type for both: a change of type when the window is
/// folded or resized would replace the page, and with it what was typed there.
class _SectionPage extends Page<void> {
  const _SectionPage({required this.animated, required this.child, super.key});

  final bool animated;
  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) => _SectionRoute(this);
}

class _SectionRoute extends PageRoute<void> with MaterialRouteTransitionMixin<void> {
  _SectionRoute(_SectionPage page) : super(settings: page);

  _SectionPage get _page => settings as _SectionPage;

  @override
  Widget buildContent(BuildContext context) => _page.child;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => _page.animated ? super.transitionDuration : Duration.zero;

  @override
  Duration get reverseTransitionDuration => _page.animated ? super.reverseTransitionDuration : Duration.zero;
}
