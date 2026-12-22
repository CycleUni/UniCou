import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'notifications_repository.dart';

/// The home header's bell: opens the notification center. Unread notifications light one accent
/// dot (never a count, never brick); the button keeps its size either way, so the header does
/// not move when the dot comes or goes.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    // Local state seeded by `GET /me/home` (`has_unread`): watching it asks for nothing.
    final hasUnread = ref.watch(hasUnreadNotificationsProvider(userId));
    return Stack(
      key: const ValueKey('home-notifications'),
      clipBehavior: Clip.none,
      children: [
        UIconButton(
          key: const ValueKey('home-notifications-button'),
          icon: AppIcons.bell,
          compact: true,
          tooltip: hasUnread ? l10n.notificationsUnreadLabel : l10n.notificationsTitle,
          onPressed: () => context.push(Routes.notifications),
        ),
        if (hasUnread)
          PositionedDirectional(
            top: 9,
            end: 9,
            child: IgnorePointer(
              child: Container(
                key: const ValueKey('home-notifications-dot'),
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: c.accent,
                  shape: BoxShape.circle,
                  border: Border.all(color: c.paper, width: 1.5),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
