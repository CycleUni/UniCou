import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../friends/friend_actions.dart';
import '../friends/friend_pass.dart';
import '../friends/friend_scanner.dart';
import '../friends/friends_repository.dart';
import '../friends/site_base.dart';
import 'course_colors.dart';

export '../friends/friends_repository.dart';

/// Round initial for a person; the colour is stable per user (the course palette).
class PersonAvatar extends StatelessWidget {
  const PersonAvatar({super.key, required this.id, required this.name, this.radius = 24, this.selected = false});
  final String id;
  final String name;
  final double radius;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final hue = courseHue(id);
    final scheme = Theme.of(context).colorScheme;
    final initial = name.trim().isEmpty ? '?' : name.trim().characters.first;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: selected ? scheme.primary : Colors.transparent, width: 2.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: CircleAvatar(
          radius: radius,
          backgroundColor: hue.spineOf(Theme.of(context).brightness),
          child: Text(
            initial,
            style: TextStyle(color: Colors.white, fontSize: radius * 0.8, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}

/// The row above the timetable: me, each friend, and "+" (friends sheet, with a badge for new requests).
/// Picking a friend shows their week; picking me returns to mine.
class FriendsBar extends ConsumerWidget {
  const FriendsBar({super.key, required this.selected, required this.onSelect});
  final String? selected;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final me = ref.watch(authStateProvider);
    final state = ref.watch(friendsProvider).value;
    final friends = state?.friends ?? const <Friend>[];
    final incoming = state?.incomingCount ?? 0;
    // A friend who was removed elsewhere: fall back to my own week.
    if (selected != null && state != null && !friends.any((f) => f.userId == selected)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onSelect(null));
    }
    // While a friend's week is shown, everyone else steps back so the one being viewed stands out (still tappable).
    Widget person(String? id, String name, String label) => UTappable(
      key: ValueKey('friend-chip-${id ?? 'me'}'),
      onTap: () => onSelect(id),
      selected: selected == id,
      builder: (context, s) => AnimatedOpacity(
        key: ValueKey('friend-chip-opacity-${id ?? 'me'}'),
        opacity: selected != null && selected != id ? 0.4 : 1,
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: s.contains(WidgetState.pressed) || s.contains(WidgetState.hovered) ? context.appColors.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: SizedBox(
            width: 56,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PersonAvatar(id: id ?? (me is SignedIn ? me.userId : 'me'), name: name, radius: 16, selected: selected == id),
                const SizedBox(height: 2),
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelSmall),
              ],
            ),
          ),
        ),
      ),
    );
    // Compact: the week below is what the page is for. Room above the avatars so the selected ring (and a request
    // count on the 好友 button, which sits above it) clears the header's rule.
    return SizedBox(
      height: 72,
      child: ListView(
        key: const ValueKey('friends-bar'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        children: [
          person(null, me is SignedIn ? me.displayName : '', l10n.friendsMe),
          for (final f in friends) person(f.userId, f.displayName, f.displayName),
          SizedBox(
            width: 56,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                UBadge(
                  count: incoming,
                  child: UIconButton(
                    key: const ValueKey('friends-open'),
                    tooltip: l10n.friendsTitle,
                    size: 18,
                    compact: true,
                    filled: true,
                    icon: AppIcons.userPlus,
                    onPressed: () => showFriendsSheet(context),
                  ),
                ),
                const SizedBox(height: 2),
                Text(l10n.friendsTitle, style: Theme.of(context).textTheme.labelSmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Under the bar while a friend's week is shown: whose it is, and the way back to mine.
class FriendViewingBanner extends ConsumerWidget {
  const FriendViewingBanner({super.key, required this.userId, required this.onBack});
  final String userId;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final name = ref.watch(friendsProvider).value?.friends.where((f) => f.userId == userId).firstOrNull?.displayName ?? '';
    return ColoredBox(
      key: const ValueKey('friend-viewing-banner'),
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(
          children: [
            Icon(AppIcons.eye, size: 18, color: scheme.onSecondaryContainer),
            const SizedBox(width: 8),
            Expanded(
              child: Text(l10n.friendsViewing(name), style: TextStyle(color: scheme.onSecondaryContainer)),
            ),
            UButton.quiet(onPressed: onBack, label: Text(l10n.friendsBackToMine)),
          ],
        ),
      ),
    );
  }
}

Future<void> showFriendsSheet(BuildContext context) => showUSheet<void>(context: context, builder: (_) => const _FriendsSheet());

/// The friends sheet (SDD §22.13): my link and friend pass, scan or add by `@username`, requests both ways, and
/// the friends list.
class _FriendsSheet extends ConsumerStatefulWidget {
  const _FriendsSheet();

  @override
  ConsumerState<_FriendsSheet> createState() => _FriendsSheetState();
}

class _FriendsSheetState extends ConsumerState<_FriendsSheet> {
  final _username = TextEditingController();
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _username.dispose();
    super.dispose();
  }

  FriendsRepository get _repo => ref.read(friendsRepositoryProvider);

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      ref.invalidate(friendsProvider);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _usernameReady => isValidUsername(normaliseUsername(_username.text));

  Future<void> _send() => _run(() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final r = await _repo.request(username: _username.text);
    _username.clear();
    if (!mounted) return;
    toast.show(r.accepted ? l10n.friendsNowFriends(r.user.displayName) : l10n.friendsRequestSent(r.user.displayName));
  });

  Future<void> _scan() async {
    final raw = await ref.read(friendScannerProvider)(context);
    if (raw == null || !mounted) return;
    final router = GoRouter.of(context);
    final navigator = Navigator.of(context);
    final scan = parseFriendScan(raw);
    if (scan is ScannedProfile) {
      navigator.pop();
      unawaited(router.push<void>(Routes.profile(scan.username)));
      return;
    }
    await handleFriendScan(context, ref, scan);
  }

  void _openSettings(String path) {
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    router.go('${Routes.me}/$path');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final me = ref.watch(authStateProvider);
    final username = me is SignedIn ? me.username : null;
    final state = ref.watch(friendsProvider);
    final s = state.value;
    final link = username == null ? null : profileLink(ref.watch(siteBaseProvider), username).toString();
    final usernameError = ErrorCodeMapper.fieldError(l10n, _error, 'username');
    Widget subtitleOf(Friend f) => Text(f.username == null ? '' : '@${f.username}');
    return SingleChildScrollView(
      key: const ValueKey('friends-sheet'),
      padding: EdgeInsets.fromLTRB(20, 0, 20, 24 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.friendsTitle, style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(l10n.friendsIntro, style: theme.textTheme.bodySmall),
          const SizedBox(height: 16),
          // My link and pass; both need a username.
          Text(l10n.friendsMyLink, style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          if (link == null)
            URow(
              key: const ValueKey('friends-need-username'),
              padding: EdgeInsets.zero,
              leading: Icon(AppIcons.atSign, color: c.muted),
              title: Text(l10n.friendsNeedUsername),
              trailing: UButton.secondary(
                key: const ValueKey('friends-set-username'),
                onPressed: () => _openSettings('profile'),
                label: Text(l10n.friendsSetUsername),
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: SelectableText(
                    link,
                    key: const ValueKey('friends-my-link'),
                    maxLines: 1,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.primary),
                  ),
                ),
                UIconButton(
                  key: const ValueKey('friends-copy-link'),
                  tooltip: l10n.friendsCopyLink,
                  icon: AppIcons.copy,
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: link));
                    showToast(context, l10n.copied);
                  },
                ),
              ],
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (link != null)
                UButton.secondary(
                  key: const ValueKey('friends-show-pass'),
                  onPressed: () => showFriendPass(context),
                  icon: AppIcons.qrCode,
                  label: Text(l10n.friendsShowPass),
                ),
              if (ref.watch(scanAvailableProvider))
                UButton.secondary(
                  key: const ValueKey('friends-scan'),
                  onPressed: _busy ? null : _scan,
                  icon: AppIcons.scanQrCode,
                  label: Text(l10n.friendsScan),
                ),
            ],
          ),
          const SizedBox(height: 12),
          // Add by @username.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: UTextField(
                  key: const ValueKey('friends-username-input'),
                  controller: _username,
                  enabled: !_busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  maxLength: usernameMax + 1,
                  prefixText: '@',
                  label: l10n.friendsAddByUsername,
                  error: usernameError,
                  showCounter: false,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _usernameReady ? _send() : null,
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: UButton(
                  key: const ValueKey('friends-send'),
                  onPressed: _busy || !_usernameReady ? null : _send,
                  label: Text(l10n.friendsAdd),
                ),
              ),
            ],
          ),
          if (usernameError == null) ErrorBanner(error: _error),
          // Requests both ways.
          const SizedBox(height: 16),
          Row(
            key: const ValueKey('friends-requests'),
            children: [
              Text(l10n.friendsRequests, style: theme.textTheme.titleSmall),
              const SizedBox(width: 8),
              if ((s?.incomingCount ?? 0) > 0) UBadge(count: s!.incomingCount, child: const SizedBox(width: 8, height: 16)),
            ],
          ),
          if (s != null && s.incoming.isEmpty && s.outgoing.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(l10n.friendsNoRequests, style: theme.textTheme.bodySmall),
            ),
          if (s != null && s.incoming.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(l10n.friendsIncoming, style: theme.textTheme.labelMedium?.copyWith(color: c.muted)),
            for (final f in s.incoming)
              URow(
                key: ValueKey('friend-incoming-${f.userId}'),
                padding: EdgeInsets.zero,
                leading: PersonAvatar(id: f.userId, name: f.displayName, radius: 18),
                title: Text(f.displayName),
                subtitle: f.username == null ? null : subtitleOf(f),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    UButton.quiet(
                      key: ValueKey('friend-decline-${f.userId}'),
                      onPressed: _busy ? null : () => _run(() => _repo.remove(f.userId)),
                      label: Text(l10n.friendsDecline),
                    ),
                    UButton(
                      key: ValueKey('friend-accept-${f.userId}'),
                      onPressed: _busy ? null : () => _run(() => _repo.accept(f.userId)),
                      label: Text(l10n.friendsAccept),
                    ),
                  ],
                ),
              ),
          ],
          if (s != null && s.outgoing.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(l10n.friendsOutgoing, style: theme.textTheme.labelMedium?.copyWith(color: c.muted)),
            for (final f in s.outgoing)
              URow(
                key: ValueKey('friend-outgoing-${f.userId}'),
                padding: EdgeInsets.zero,
                leading: PersonAvatar(id: f.userId, name: f.displayName, radius: 18),
                title: Text(f.displayName),
                subtitle: Text([if (f.username != null) '@${f.username}', l10n.friendsWaiting].join(' · ')),
                trailing: UButton.quiet(
                  key: ValueKey('friend-cancel-${f.userId}'),
                  onPressed: _busy ? null : () => _run(() => _repo.remove(f.userId)),
                  label: Text(l10n.cancel),
                ),
              ),
          ],
          const SizedBox(height: 16),
          Text(l10n.friendsList, style: theme.textTheme.titleSmall),
          if (s == null && state.isLoading) const ULoading(padding: EdgeInsets.all(16)),
          if (s != null && s.friends.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(l10n.friendsNone, style: theme.textTheme.bodySmall),
            ),
          for (final f in s?.friends ?? const <Friend>[])
            URow(
              key: ValueKey('friend-row-${f.userId}'),
              padding: EdgeInsets.zero,
              leading: PersonAvatar(id: f.userId, name: f.displayName, radius: 18),
              title: Text(f.displayName),
              subtitle: f.username == null ? null : subtitleOf(f),
              trailing: UIconButton(
                key: ValueKey('friend-remove-${f.userId}'),
                tooltip: l10n.friendsRemove,
                icon: AppIcons.userMinus,
                onPressed: _busy
                    ? null
                    : () async {
                        if (!await confirm(context, title: l10n.friendsRemove, message: l10n.friendsRemoveConfirm(f.displayName))) return;
                        await _run(() => _repo.remove(f.userId));
                        ref.invalidate(friendTimetableProvider(f.userId));
                      },
              ),
            ),
        ],
      ),
    );
  }
}
