import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'friends_repository.dart';

/// Sends a friend request by `@username` or friend pass and says how it went in a toast
/// ("Friend request sent to …" / "You and … are now friends" / the mapped error). Returns whether it went through.
Future<bool> sendFriendRequest(BuildContext context, WidgetRef ref, {String? username, String? pass}) async {
  final l10n = AppLocalizations.of(context);
  final toast = UToaster.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  try {
    final r = await ref.read(friendsRepositoryProvider).request(username: username, pass: pass);
    container.invalidate(friendsProvider);
    toast.show(r.accepted ? l10n.friendsNowFriends(r.user.displayName) : l10n.friendsRequestSent(r.user.displayName));
    return true;
  } on Object catch (e) {
    if (context.mounted) toast.show(ErrorCodeMapper.describe(context, e));
    return false;
  }
}

/// Acts on a scanned code: a pass sends a request, a profile link opens the profile, anything else is refused.
Future<void> handleFriendScan(BuildContext context, WidgetRef ref, FriendScan? scan) async {
  switch (scan) {
    case ScannedPass(:final pass):
      await sendFriendRequest(context, ref, pass: pass);
    case ScannedProfile(:final username):
      await GoRouter.of(context).push<void>(Routes.profile(username));
    case null:
      showToast(context, AppLocalizations.of(context).friendsScanInvalid);
  }
}
