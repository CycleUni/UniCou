import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/clock.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper_tag.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../safety/safety_repository.dart';
import '../safety/safety_widgets.dart';
import '../timetable/friends.dart' show PersonAvatar;
import '../timetable/timetable_page.dart' show ReadOnlyWeek;
import 'friend_actions.dart';
import 'friends_repository.dart';

enum _ProfileAction { report, block }

/// `/@:username` (SDD §22.13): the page behind a share link, signed in or out. Name and `@username`, the action
/// that fits how the viewer stands with this person, and their week when it is visible to the viewer.
/// Opened from a friend pass QR ([pass] set), "Add friend" sends the pass, which works even when the owner
/// takes no requests by username.
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key, required this.username, this.pass});
  final String username;
  final String? pass;

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  bool _busy = false;

  String get _name => normaliseUsername(widget.username);

  Future<void> _act(Future<void> Function() action) async {
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() => _busy = true);
    try {
      await action();
    } on Object catch (e) {
      if (mounted) showToast(context, ErrorCodeMapper.describe(context, e));
    } finally {
      container.invalidate(publicProfileProvider(_name));
      container.invalidate(friendsProvider);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _block(PublicProfile p) async {
    final container = ProviderScope.containerOf(context, listen: false);
    if (!await blockWithConfirm(context, ref, userId: p.userId, name: p.displayName)) return;
    container.invalidate(publicProfileProvider(_name));
    container.invalidate(friendsProvider);
    container.invalidate(friendTimetableProvider(p.userId));
  }

  Future<void> _add(PublicProfile p) => _act(() async {
    final pass = widget.pass;
    await sendFriendRequest(context, ref, username: pass == null ? p.username : null, pass: pass);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final profile = ref.watch(publicProfileProvider(_name));
    final signedIn = ref.watch(authStateProvider) is SignedIn;
    final canPop = GoRouter.of(context).canPop();
    final other = profile.value;
    return UPage(
      title: Text('@$_name'),
      showTitle: false,
      actions: [
        // Report and block (SDD §22.63; App Store Guideline 1.2): anyone signed in, on someone else's page.
        if (other != null && other.relationship != null && other.relationship != Relationship.self)
          UMenuButton<_ProfileAction>(
            key: const ValueKey('profile-menu'),
            items: [
              UMenuItem(
                value: _ProfileAction.report,
                label: l10n.safetyReportUser,
                icon: AppIcons.flag,
                key: const ValueKey('profile-report'),
              ),
              if (!other.blocked)
                UMenuItem(
                  value: _ProfileAction.block,
                  label: l10n.safetyBlock,
                  icon: AppIcons.ban,
                  destructive: true,
                  key: const ValueKey('profile-block'),
                ),
            ],
            onSelected: (a) => switch (a) {
              _ProfileAction.report => showReportDialog(context, kind: ReportKind.user, targetId: other.userId),
              _ProfileAction.block => _block(other),
            },
          ),
      ],
      // Opened from a link: no page underneath, so offer the way into the app.
      leading: canPop
          ? null
          : UIconButton(
              key: const ValueKey('profile-home'),
              tooltip: signedIn ? l10n.navHome : l10n.loginTitle,
              icon: signedIn ? AppIcons.house : AppIcons.logIn,
              onPressed: () => context.go(signedIn ? Routes.home : Routes.login),
            ),
      body: profile.when(
        skipLoadingOnRefresh: true,
        loading: () => const ULoading(),
        error: (e, _) => e is AppError && e.code == 'common.errNotFound'
            ? EmptyView(
                key: const ValueKey('profile-not-found'),
                icon: AppIcons.userRoundX,
                kind: EmptyKind.notFound,
                message: l10n.profileNotFound,
                // The name that was looked for: a mistyped one shows.
                hint: '@$_name\n${l10n.emptyNotFoundHint}',
              )
            : ErrorView(
                error: e,
                subject: '@$_name',
                describe: ErrorCodeMapper.describe,
                onRetry: () => ref.invalidate(publicProfileProvider(_name)),
              ),
        data: (p) => _body(context, p),
      ),
    );
  }

  Widget _body(BuildContext context, PublicProfile p) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final compact = !WindowSize.of(context).showsTwoPanes;
    final now = deviceTime(ref.watch(clockProvider)().millisecondsSinceEpoch);
    final tt = p.timetable;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        UObjectCard(
          margin: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  PersonAvatar(id: p.userId, name: p.displayName, photo: p.avatarUrl, radius: 26),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.displayName, key: const ValueKey('profile-name'), style: theme.textTheme.titleLarge),
                        Text('@${p.username}', style: theme.textTheme.bodyMedium?.copyWith(color: c.muted)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Align(alignment: AlignmentDirectional.centerStart, child: _actions(context, p)),
            ],
          ),
        ),
        Expanded(
          child: tt == null
              ? EmptyView(
                  key: const ValueKey('profile-timetable-hidden'),
                  icon: AppIcons.eyeOff,
                  kind: EmptyKind.noPermission,
                  message: l10n.profileTimetableHidden,
                  hint: l10n.emptyHiddenHint,
                )
              : tt.isEmpty
              ? EmptyView(key: const ValueKey('profile-timetable-empty'), icon: AppIcons.calendarDays, message: l10n.profileTimetableEmpty)
              : ReadOnlyWeek(key: const ValueKey('profile-timetable'), timetable: tt, now: now, compact: compact),
        ),
      ],
    );
  }

  Widget _actions(BuildContext context, PublicProfile p) {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(friendsRepositoryProvider);
    if (p.blocked) {
      return Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          PaperTag(l10n.safetyYouBlocked, icon: AppIcons.ban),
          UButton.quiet(
            key: const ValueKey('profile-unblock'),
            onPressed: _busy ? null : () => _act(() => ref.read(safetyRepositoryProvider).unblock(p.userId)),
            label: Text(l10n.safetyUnblock),
          ),
        ],
      );
    }
    switch (p.relationship) {
      case null:
        return UButton(
          key: const ValueKey('profile-login'),
          icon: AppIcons.userPlus,
          onPressed: () => context.go('${Routes.login}?from=${Uri.encodeComponent(Routes.profile(p.username, pass: widget.pass))}'),
          label: Text(l10n.profileLoginToAdd),
        );
      case Relationship.self:
        return Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(l10n.profileThisIsYou),
            UButton.secondary(
              key: const ValueKey('profile-settings'),
              icon: AppIcons.settings,
              onPressed: () => unawaited(context.push('${Routes.me}/privacy')),
              label: Text(l10n.profileEditSettings),
            ),
          ],
        );
      case Relationship.none:
        if (!p.friendRequestsOpen && widget.pass == null) {
          return Text(
            l10n.profileOnlyInPerson,
            key: const ValueKey('profile-in-person-only'),
            style: TextStyle(color: context.appColors.muted),
          );
        }
        return UButton(
          key: const ValueKey('profile-add'),
          icon: AppIcons.userPlus,
          busy: _busy,
          onPressed: _busy ? null : () => _add(p),
          label: Text(l10n.friendsAdd),
        );
      case Relationship.outgoing:
        return Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            PaperTag(l10n.profileRequestSent, icon: AppIcons.send),
            UButton.quiet(
              key: const ValueKey('profile-cancel'),
              onPressed: _busy ? null : () => _act(() => repo.remove(p.userId)),
              label: Text(l10n.cancel),
            ),
          ],
        );
      case Relationship.incoming:
        return Wrap(
          spacing: 8,
          children: [
            UButton(
              key: const ValueKey('profile-accept'),
              onPressed: _busy ? null : () => _act(() => repo.accept(p.userId)),
              label: Text(l10n.friendsAccept),
            ),
            UButton.quiet(
              key: const ValueKey('profile-decline'),
              onPressed: _busy ? null : () => _act(() => repo.remove(p.userId)),
              label: Text(l10n.friendsDecline),
            ),
          ],
        );
      case Relationship.friends:
        return Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            PaperTag(l10n.profileFriends, icon: AppIcons.userCheck),
            UButton(
              key: const ValueKey('profile-remove'),
              variant: UButtonVariant.dangerQuiet,
              onPressed: _busy
                  ? null
                  : () async {
                      final container = ProviderScope.containerOf(context, listen: false);
                      if (!await confirm(
                        context,
                        title: l10n.friendsRemove,
                        message: l10n.friendsRemoveConfirm(p.displayName),
                        destructive: true,
                      )) {
                        return;
                      }
                      await _act(() => repo.remove(p.userId));
                      container.invalidate(friendTimetableProvider(p.userId));
                    },
              label: Text(l10n.friendsRemove),
            ),
          ],
        );
    }
  }
}
