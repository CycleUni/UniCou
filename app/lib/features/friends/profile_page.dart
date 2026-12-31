import 'dart:async';

import 'package:flutter/services.dart';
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
import '../../shared/brand/unicou_mark.dart';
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
import 'site_base.dart';

enum _ProfileAction { report, remove, block }

/// What the viewer may do here: how they stand with this person ([tag]), a line about it ([note]) and the [buttons].
typedef _Standing = ({Widget? tag, Widget? note, List<Widget> buttons});

/// `/@:username` (SDD §22.13): the page behind a share link, signed in or out. With a week the viewer may see, the week leads:
/// the person in one line above it, the action below (at the end of that line in wider windows). Without one the person has
/// the page to themselves.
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

  Future<void> _remove(PublicProfile p) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.friendsRemove, message: l10n.friendsRemoveConfirm(p.displayName), destructive: true)) return;
    await _act(() => ref.read(friendsRepositoryProvider).remove(p.userId));
    container.invalidate(friendTimetableProvider(p.userId));
  }

  void _copyLink(PublicProfile p) {
    unawaited(Clipboard.setData(ClipboardData(text: profileLink(ref.read(siteBaseProvider), p.username).toString())));
    showToast(context, AppLocalizations.of(context).copied);
  }

  /// The week to show: null when it is hidden from the viewer or has no classes.
  static FriendTimetable? _weekOf(PublicProfile p) => switch (p.timetable) {
    final t? when !t.isEmpty => t,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final profile = ref.watch(publicProfileProvider(_name));
    final signedIn = ref.watch(authStateProvider) is SignedIn;
    final canPop = GoRouter.of(context).canPop();
    final other = profile.value;
    // A failed reload shows the error alone, without the action of the page before it.
    final bar = other == null || profile.hasError || _weekOf(other) == null || !WindowSize.of(context).isCompact
        ? null
        : _bottomBar(context, _standing(context, other));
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
              if (other.relationship == Relationship.friends && !other.blocked)
                UMenuItem(
                  value: _ProfileAction.remove,
                  label: l10n.friendsRemove,
                  icon: AppIcons.userMinus,
                  destructive: true,
                  key: const ValueKey('profile-remove'),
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
              _ProfileAction.remove => _remove(other),
              _ProfileAction.block => _block(other),
            },
          ),
      ],
      // Opened from a link there is no page underneath: signed in, the way into the app. Signed out, nothing: the page's own
      // button is the one place to sign in.
      leading: canPop || !signedIn
          ? null
          : UIconButton(
              key: const ValueKey('profile-home'),
              tooltip: l10n.navHome,
              icon: AppIcons.house,
              onPressed: () => context.go(Routes.home),
            ),
      bottomBar: bar,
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
    final standing = _standing(context, p);
    final week = _weekOf(p);
    return week == null ? _alone(context, p, standing) : _withWeek(context, p, week, standing);
  }

  Widget _withWeek(BuildContext context, PublicProfile p, FriendTimetable week, _Standing standing) {
    final theme = Theme.of(context);
    final window = WindowSize.of(context);
    final now = deviceTime(ref.watch(clockProvider)().millisecondsSinceEpoch);
    return LayoutBuilder(
      builder: (context, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Without a head the page starts at the status bar. A long name in large text leaves the week half of the page.
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight / 2),
            child: SingleChildScrollView(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                  child: Row(
                    children: [
                      PersonAvatar(id: p.userId, name: p.displayName, photo: p.avatarUrl, radius: 28),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(p.displayName, key: const ValueKey('profile-name'), style: theme.textTheme.headlineSmall),
                            _handle(context, p, theme.textTheme.bodyMedium),
                            if (standing.tag case final tag?) Padding(padding: const EdgeInsets.only(top: 4), child: tag),
                            if (!window.isCompact) ?standing.note,
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      if (window.isCompact || standing.buttons.isEmpty)
                        const UniCouMark(size: 40)
                      else
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: box.maxWidth / 2),
                          child: Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: standing.buttons),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: ReadOnlyWeek(key: const ValueKey('profile-timetable'), timetable: week, now: now, compact: !window.showsTwoPanes),
          ),
          if (WindowSize.fitsPanesUnderHead(context))
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Center(child: UniCouLogo(markSize: 32)),
            ),
        ],
      ),
    );
  }

  /// No week to show: the person in the middle of the page. That the week is hidden is said to friends only, who expect one.
  Widget _alone(BuildContext context, PublicProfile p, _Standing standing) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final (String, String)? about = p.blocked || p.relationship == Relationship.self
        ? null
        : p.timetable != null
        ? ('profile-timetable-empty', l10n.profileTimetableEmpty)
        : p.relationship == Relationship.friends
        ? ('profile-timetable-hidden', l10n.profileTimetableHidden)
        : null;
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const SizedBox(height: 24),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Column(
                    children: [
                      PersonAvatar(id: p.userId, name: p.displayName, photo: p.avatarUrl, radius: 56),
                      const SizedBox(height: 16),
                      Text(
                        p.displayName,
                        key: const ValueKey('profile-name'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.displaySmall,
                      ),
                      _handle(context, p, theme.textTheme.bodyLarge),
                      if (standing.tag case final tag?) Padding(padding: const EdgeInsets.only(top: 12), child: tag),
                      if (standing.note case final note?) Padding(padding: const EdgeInsets.only(top: 12), child: note),
                      if (about case (final key, final text)?)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: _note(context, p, text, key: ValueKey(key)),
                        ),
                      if (standing.buttons.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 24),
                          child: UFitRow.stack(children: standing.buttons),
                        ),
                    ],
                  ),
                ),
                const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: UniCouLogo(markSize: 32)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _handle(BuildContext context, PublicProfile p, TextStyle? style) =>
      Text('@${p.username}', style: style?.copyWith(color: context.appColors.muted));

  Widget _note(BuildContext context, PublicProfile p, String text, {Key? key}) => Text(
    text,
    key: key,
    textAlign: _weekOf(p) == null || WindowSize.of(context).isCompact ? TextAlign.center : null,
    style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: context.appColors.muted),
  );

  /// The action under the week of a phone, always in reach; null when there is none.
  Widget? _bottomBar(BuildContext context, _Standing standing) {
    if (standing.note == null && standing.buttons.isEmpty) return null;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: context.appColors.line, width: context.ruleWidth),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            key: const ValueKey('profile-bar'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              ?standing.note,
              if (standing.buttons.isNotEmpty) UFitRow.stack(children: standing.buttons),
            ],
          ),
        ),
      ),
    );
  }

  _Standing _standing(BuildContext context, PublicProfile p) {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(friendsRepositoryProvider);
    if (p.blocked) {
      return (
        tag: PaperTag(l10n.safetyYouBlocked, icon: AppIcons.ban),
        note: null,
        buttons: [
          UButton.secondary(
            key: const ValueKey('profile-unblock'),
            onPressed: _busy ? null : () => _act(() => ref.read(safetyRepositoryProvider).unblock(p.userId)),
            label: Text(l10n.safetyUnblock),
          ),
        ],
      );
    }
    // A pass works even when requests by username are closed.
    final mayAsk = p.friendRequestsOpen || widget.pass != null;
    final _Standing inPerson = (
      tag: null,
      note: _note(context, p, l10n.profileOnlyInPerson, key: const ValueKey('profile-in-person-only')),
      buttons: const [],
    );
    switch (p.relationship) {
      case null:
        if (!mayAsk) return inPerson;
        return (
          tag: null,
          note: null,
          buttons: [
            UButton(
              key: const ValueKey('profile-login'),
              icon: AppIcons.userPlus,
              onPressed: () => context.go('${Routes.login}?from=${Uri.encodeComponent(Routes.profile(p.username, pass: widget.pass))}'),
              label: Text(l10n.profileLoginToAdd),
            ),
          ],
        );
      case Relationship.self:
        // Their own week always shows to them, so the page says who else sees it.
        final seenBy = switch (ref.watch(authStateProvider)) {
          SignedIn(:final timetableVisibility) => timetableVisibility,
          _ => TimetableVisibility.private,
        };
        return (
          tag: null,
          note: _note(context, p, switch (seenBy) {
            TimetableVisibility.private => l10n.profileSelfPrivate,
            TimetableVisibility.friends => l10n.profileSelfFriends,
            TimetableVisibility.public => l10n.profileSelfPublic,
          }, key: const ValueKey('profile-self')),
          buttons: [
            UButton(
              key: const ValueKey('profile-copy-link'),
              icon: AppIcons.copy,
              onPressed: () => _copyLink(p),
              label: Text(l10n.friendsCopyLink),
            ),
            UButton.secondary(
              key: const ValueKey('profile-settings'),
              icon: AppIcons.settings,
              onPressed: () => unawaited(context.push('${Routes.me}/privacy')),
              label: Text(l10n.profileEditSettings),
            ),
          ],
        );
      case Relationship.none:
        if (!mayAsk) return inPerson;
        return (
          tag: null,
          note: null,
          buttons: [
            UButton(
              key: const ValueKey('profile-add'),
              icon: AppIcons.userPlus,
              busy: _busy,
              onPressed: _busy ? null : () => _add(p),
              label: Text(l10n.friendsAdd),
            ),
          ],
        );
      case Relationship.outgoing:
        return (
          tag: PaperTag(l10n.profileRequestSent, icon: AppIcons.send),
          note: null,
          buttons: [
            UButton.secondary(
              key: const ValueKey('profile-cancel'),
              onPressed: _busy ? null : () => _act(() => repo.remove(p.userId)),
              label: Text(l10n.cancel),
            ),
          ],
        );
      case Relationship.incoming:
        return (
          tag: null,
          note: null,
          buttons: [
            UButton(
              key: const ValueKey('profile-accept'),
              onPressed: _busy ? null : () => _act(() => repo.accept(p.userId)),
              label: Text(l10n.friendsAccept),
            ),
            UButton.secondary(
              key: const ValueKey('profile-decline'),
              onPressed: _busy ? null : () => _act(() => repo.remove(p.userId)),
              label: Text(l10n.friendsDecline),
            ),
          ],
        );
      case Relationship.friends:
        return (tag: PaperTag(l10n.profileFriends, icon: AppIcons.userCheck), note: null, buttons: const []);
    }
  }
}
