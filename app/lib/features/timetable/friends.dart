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
import '../../shared/widgets/person_photo.dart';
import '../friends/friend_actions.dart';
import '../friends/friend_pass.dart';
import '../friends/friend_scanner.dart';
import '../friends/friends_repository.dart';
import '../friends/site_base.dart';
import '../safety/safety_repository.dart';
import '../safety/safety_widgets.dart';
import 'course_colors.dart';

export '../friends/friends_repository.dart';

/// Round picture of a person, or their initial without one; the colour is stable per user (the course palette).
class PersonAvatar extends StatelessWidget {
  const PersonAvatar({super.key, required this.id, required this.name, this.photo, this.radius = 24, this.selected = false});
  final String id;
  final String name;
  final String? photo;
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
        child: PersonPhoto(
          url: photo,
          size: radius * 2,
          initial: CircleAvatar(
            radius: radius,
            backgroundColor: hue.spineOf(Theme.of(context).brightness),
            // Avatar initial is chrome, not content: never selectable, never I-beam.
            child: SelectionContainer.disabled(
              child: Text(
                initial,
                style: TextStyle(
                  color: Theme.of(context).brightness == Brightness.dark ? context.appColors.paper : Colors.white,
                  fontSize: radius * 0.8,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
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
    // One slot geometry for every item in the bar (me, each friend, and the Friends action): a 56-wide touch slot, a
    // 44x44 face, the same 4px gap, and a label line of the same height, so every face shares a top and
    // bottom edge and every label shares a baseline. (Before, the avatar box was 36 tall while the compact
    // icon button laid out at the 48 touch target around its 36 face: the Friends face sat 6px lower than the
    // avatars, its label 12px lower, and its column overflowed the bar.)
    const slotWidth = 56.0;
    const face = 44.0;
    const gap = 4.0;
    final labelStyle = Theme.of(context).textTheme.labelSmall;
    final labelHeight = MediaQuery.textScalerOf(context).scale(labelStyle?.fontSize ?? 11) * (labelStyle?.height ?? 1.3);
    Widget slot({required Widget faceChild, required String label}) => SizedBox(
      width: slotWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: face,
            child: Center(child: faceChild),
          ),
          const SizedBox(height: gap),
          SizedBox(
            height: labelHeight,
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: labelStyle),
          ),
        ],
      ),
    );
    // While a friend's week is shown, everyone else steps back so the one being viewed stands out (still tappable).
    Widget person(String? id, String name, String? photo, String label) => UTappable(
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
            borderRadius: BorderRadius.circular(AppRadius.dialog),
          ),
          // Radius 20 plus the ring's 2px padding is the shared 44 face; the selected ring is drawn inside
          // that box, so selecting a person never shifts the row.
          child: slot(
            label: label,
            faceChild: PersonAvatar(
              id: id ?? (me is SignedIn ? me.userId : 'me'),
              name: name,
              photo: photo,
              radius: 20,
              selected: selected == id,
            ),
          ),
        ),
      ),
    );
    // Friends is an action, not a person, so its face is the rounded-object square (AppRadius.object) at the
    // same 44 size as the avatar circles, on the accent-soft ground the filled icon button had. It is built
    // on UTappable like the people beside it, so the whole slot (face and label) is the touch target and
    // hover, press, focus ring and semantics behave the same across the row.
    Widget friendsButton() => UTappable(
      key: const ValueKey('friends-open'),
      onTap: () => showFriendsSheet(context),
      tooltip: l10n.friendsTitle,
      builder: (context, s) {
        final c = context.appColors;
        final pressed = s.contains(WidgetState.pressed);
        final active = pressed || s.contains(WidgetState.hovered);
        return DecoratedBox(
          decoration: BoxDecoration(
            color: active ? c.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.dialog),
          ),
          child: slot(
            label: l10n.friendsTitle,
            faceChild: UBadge(
              count: incoming,
              child: SizedBox.square(
                dimension: face,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: pressed ? uPressedGround(c.accentSoft, c.ink) : c.accentSoft,
                    borderRadius: BorderRadius.circular(AppRadius.object),
                    border: Border.all(color: c.lineStrong, width: context.ui.lineWidth),
                  ),
                  child: Icon(AppIcons.userPlus, size: AppIconSize.md, color: c.ink),
                ),
              ),
            ),
          ),
        );
      },
    );
    // Compact: the week below is what the page is for. Room above the faces so the selected ring (and a request
    // count on the Friends button, which sits above it) clears the header's rule. The bar is exactly the slot
    // (face + gap + label line, which grows with the text size) plus that room, so nothing overflows at 2x.
    return SizedBox(
      height: 10 + face + gap + labelHeight + 6,
      child: ListView(
        key: const ValueKey('friends-bar'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        children: [
          person(null, me is SignedIn ? me.displayName : '', me is SignedIn ? me.avatarUrl : null, l10n.friendsMe),
          for (final f in friends) person(f.userId, f.displayName, f.avatarUrl, f.displayName),
          friendsButton(),
        ],
      ),
    );
  }
}

enum _FriendAction { profile, add, report, remove, block }

/// The "more" menu in the header while a friend's week is shown, in the place of "+" (adding a class is for one's own
/// week): their page, adding another friend, reporting, unfriending and blocking. Once they are no friend any more,
/// [FriendsBar] goes back to my own week.
class FriendMenu extends ConsumerWidget {
  const FriendMenu({super.key, required this.friend});
  final Friend friend;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final username = friend.username;
    return UMenuButton<_FriendAction>(
      key: const ValueKey('friend-menu'),
      items: [
        // A page needs a username; someone added by pass may have none.
        if (username != null)
          UMenuItem(
            value: _FriendAction.profile,
            label: l10n.friendsViewProfile,
            icon: AppIcons.circleUser,
            key: const ValueKey('friend-menu-profile'),
          ),
        UMenuItem(value: _FriendAction.add, label: l10n.friendsAdd, icon: AppIcons.userPlus, key: const ValueKey('friend-menu-add')),
        UMenuItem(
          value: _FriendAction.report,
          label: l10n.safetyReportUser,
          icon: AppIcons.flag,
          key: const ValueKey('friend-menu-report'),
        ),
        UMenuItem(
          value: _FriendAction.remove,
          label: l10n.friendsRemove,
          icon: AppIcons.userMinus,
          destructive: true,
          key: const ValueKey('friend-menu-remove'),
        ),
        UMenuItem(
          value: _FriendAction.block,
          label: l10n.safetyBlock,
          icon: AppIcons.ban,
          destructive: true,
          key: const ValueKey('friend-menu-block'),
        ),
      ],
      onSelected: (a) => unawaited(switch (a) {
        _FriendAction.profile => context.push<void>(Routes.profile(username!)),
        _FriendAction.add => showFriendsSheet(context),
        _FriendAction.report => showReportDialog(context, kind: ReportKind.user, targetId: friend.userId),
        _FriendAction.remove => _remove(context, ref),
        _FriendAction.block => _block(context, ref),
      }),
    );
  }

  Future<void> _remove(BuildContext context, WidgetRef ref) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.friendsRemove, message: l10n.friendsRemoveConfirm(friend.displayName))) return;
    try {
      await container.read(friendsRepositoryProvider).remove(friend.userId);
    } on Object catch (e) {
      if (context.mounted) showToast(context, ErrorCodeMapper.describe(context, e));
      return;
    }
    _forget(container);
  }

  Future<void> _block(BuildContext context, WidgetRef ref) async {
    final container = ProviderScope.containerOf(context, listen: false);
    if (await blockWithConfirm(context, ref, userId: friend.userId, name: friend.displayName)) _forget(container);
  }

  /// Their week leaves the page with them; asking for it again would only be refused.
  void _forget(ProviderContainer container) => container.invalidate(friendsProvider);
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
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      container.invalidate(friendsProvider);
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
    unawaited(router.push<void>('${Routes.me}/$path'));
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
          Text(l10n.friendsIntro, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 16),
          // My link and pass; both need a username.
          Text(l10n.friendsMyLink, style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          if (link == null)
            UObjectRow(
              key: const ValueKey('friends-need-username'),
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
              child: Text(l10n.friendsNoRequests, style: theme.textTheme.bodyMedium),
            ),
          if (s != null && s.incoming.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(l10n.friendsIncoming, style: theme.textTheme.labelMedium?.copyWith(color: c.muted)),
            const SizedBox(height: 8),
            for (final (i, f) in s.incoming.indexed)
              UListRow(
                key: ValueKey('friend-incoming-${f.userId}'),
                first: i == 0,
                leading: PersonAvatar(
                  id: f.userId,
                  name: f.displayName,
                  photo: f.avatarUrl,
                  radius: 18,
                ),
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
            const SizedBox(height: 12),
          ],
          if (s != null && s.outgoing.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(l10n.friendsOutgoing, style: theme.textTheme.labelMedium?.copyWith(color: c.muted)),
            const SizedBox(height: 8),
            for (final (i, f) in s.outgoing.indexed)
              UListRow(
                key: ValueKey('friend-outgoing-${f.userId}'),
                first: i == 0,
                leading: PersonAvatar(
                  id: f.userId,
                  name: f.displayName,
                  photo: f.avatarUrl,
                  radius: 18,
                ),
                title: Text(f.displayName),
                subtitle: Text([if (f.username != null) '@${f.username}', l10n.friendsWaiting].join(' · ')),
                trailing: UButton.quiet(
                  key: ValueKey('friend-cancel-${f.userId}'),
                  onPressed: _busy ? null : () => _run(() => _repo.remove(f.userId)),
                  label: Text(l10n.cancel),
                ),
              ),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 4),
          Text(l10n.friendsList, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          if (s == null && state.isLoading) const ULoading(padding: EdgeInsets.all(16)),
          if (s != null && s.friends.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(l10n.friendsNone, style: theme.textTheme.bodyMedium),
            ),
          for (final (i, f) in (s?.friends ?? const <Friend>[]).indexed)
            UListRow(
              key: ValueKey('friend-row-${f.userId}'),
              first: i == 0,
              leading: PersonAvatar(
                id: f.userId,
                name: f.displayName,
                photo: f.avatarUrl,
                radius: 18,
              ),
              title: Text(f.displayName),
              subtitle: f.username == null ? null : subtitleOf(f),
              trailing: UIconButton(
                key: ValueKey('friend-remove-${f.userId}'),
                tooltip: l10n.friendsRemove,
                icon: AppIcons.userMinus,
                onPressed: _busy
                    ? null
                    : () async {
                        final container = ProviderScope.containerOf(context, listen: false);
                        if (!await confirm(
                          context,
                          title: l10n.friendsRemove,
                          message: l10n.friendsRemoveConfirm(f.displayName),
                        )) {
                          return;
                        }
                        await _run(() => _repo.remove(f.userId));
                        container.invalidate(friendTimetableProvider(f.userId));
                      },
              ),
            ),
        ],
      ),
    );
  }
}
