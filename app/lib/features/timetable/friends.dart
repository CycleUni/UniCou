import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../courses/course_models.dart';
import '../periods/period_models.dart';
import 'course_colors.dart';
import 'personal_timetable.dart';

/// Someone on the friends list (or a request either way).
class Friend {
  const Friend({required this.userId, required this.displayName});

  factory Friend.fromJson(Map<String, dynamic> j) =>
      Friend(userId: j['user_id'] as String, displayName: j['display_name'] as String? ?? '');

  final String userId;
  final String displayName;
}

/// `GET /me/friends` (SDD §22.13): my code, friends, and pending requests both ways.
class FriendsState {
  const FriendsState({required this.code, this.friends = const [], this.incoming = const [], this.outgoing = const []});

  factory FriendsState.fromJson(Map<String, dynamic> j) {
    List<Friend> list(String k) => [
      for (final f in (j[k] as List<dynamic>? ?? const [])) Friend.fromJson(Map<String, dynamic>.from(f as Map)),
    ];
    return FriendsState(code: j['code'] as String? ?? '', friends: list('friends'), incoming: list('incoming'), outgoing: list('outgoing'));
  }

  final String code;
  final List<Friend> friends;
  final List<Friend> incoming;
  final List<Friend> outgoing;
}

/// `GET /me/friends/{uid}/timetable`: a friend's visible courses (with their meetings) and own classes.
class FriendTimetable {
  const FriendTimetable({required this.displayName, required this.periods, this.courses = const [], this.entries = const []});

  factory FriendTimetable.fromJson(Map<String, dynamic> j) => FriendTimetable(
    displayName: j['display_name'] as String? ?? '',
    periods: PeriodTable.fromJson(j['periods']),
    courses: [
      for (final c in (j['courses'] as List<dynamic>? ?? const []))
        CourseSummary.fromJson({...Map<String, dynamic>.from(c as Map), 'role': 'student'}),
    ],
    entries: [for (final e in (j['entries'] as List<dynamic>? ?? const [])) PersonalEntry.fromJson(Map<String, dynamic>.from(e as Map))],
  );

  final String displayName;
  final PeriodTable periods;
  final List<CourseSummary> courses;
  final List<PersonalEntry> entries;
}

class FriendsRepository {
  FriendsRepository(this._api);
  final ApiClient _api;

  Future<FriendsState> list() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/friends');
    return FriendsState.fromJson(res.data ?? const {});
  });

  /// Sends a request; `accepted` when they had already asked me.
  Future<({bool accepted, Friend user})> request(String code) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/me/friends/requests', data: {'code': code.trim()});
    final d = res.data ?? const {};
    return (accepted: d['status'] == 'accepted', user: Friend.fromJson(Map<String, dynamic>.from(d['user'] as Map)));
  });

  Future<void> accept(String userId) => apiCall(() => _api.dio.post<void>('/me/friends/$userId/accept', data: const <String, Object?>{}));

  /// Unfriend, decline or cancel.
  Future<void> remove(String userId) => apiCall(() => _api.dio.delete<void>('/me/friends/$userId'));

  Future<String> resetCode() => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/me/friends/code/reset', data: const <String, Object?>{});
    return res.data!['code'] as String;
  });

  Future<FriendTimetable> timetable(String userId) => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/friends/$userId/timetable');
    return FriendTimetable.fromJson(res.data ?? const {});
  });
}

final friendsRepositoryProvider = Provider((ref) => FriendsRepository(ref.watch(apiClientProvider)));

final friendsProvider = FutureProvider<FriendsState>((ref) {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  return ref.watch(friendsRepositoryProvider).list();
}, retry: noRetry);

/// How long a friend's week stays cached after leaving it, so switching between friends doesn't refetch.
/// Pull to refresh still reloads it.
const friendTimetableCacheFor = Duration(minutes: 5);

final friendTimetableProvider = FutureProvider.autoDispose.family<FriendTimetable, String>((ref, userId) async {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  final link = ref.keepAlive();
  final timer = Timer(friendTimetableCacheFor, link.close);
  ref.onDispose(timer.cancel);
  try {
    return await ref.watch(friendsRepositoryProvider).timetable(userId);
  } on Object {
    // A failure isn't kept: the next visit tries again.
    link.close();
    rethrow;
  }
}, retry: noRetry);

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

/// The row above the timetable: me, each friend, and "+" (friends sheet, with a dot for new requests).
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
    final incoming = state?.incoming.length ?? 0;
    // A friend who was removed elsewhere: fall back to my own week.
    if (selected != null && state != null && !friends.any((f) => f.userId == selected)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => onSelect(null));
    }
    Widget person(String? id, String name, String label) => UTappable(
      key: ValueKey('friend-chip-${id ?? 'me'}'),
      onTap: () => onSelect(id),
      selected: selected == id,
      builder: (context, s) => DecoratedBox(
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
    );
    // Compact: the week below is what the page is for.
    return SizedBox(
      height: 66,
      child: ListView(
        key: const ValueKey('friends-bar'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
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

class _FriendsSheet extends ConsumerStatefulWidget {
  const _FriendsSheet();

  @override
  ConsumerState<_FriendsSheet> createState() => _FriendsSheetState();
}

class _FriendsSheetState extends ConsumerState<_FriendsSheet> {
  final _code = TextEditingController();
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _code.dispose();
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

  Future<void> _send() => _run(() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final r = await _repo.request(_code.text);
    _code.clear();
    if (!mounted) return;
    toast.show(r.accepted ? l10n.friendsNowFriends(r.user.displayName) : l10n.friendsRequestSent(r.user.displayName));
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(friendsProvider);
    final s = state.value;
    final codeError = ErrorCodeMapper.fieldError(l10n, _error, 'code');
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
          // My code.
          Text(l10n.friendsMyCode, style: theme.textTheme.titleSmall),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  s?.code ?? '········',
                  key: const ValueKey('friends-my-code'),
                  style: theme.textTheme.headlineMedium?.copyWith(letterSpacing: 6, color: theme.colorScheme.primary),
                ),
              ),
              UIconButton(
                tooltip: l10n.copy,
                icon: AppIcons.copy,
                onPressed: s == null
                    ? null
                    : () {
                        Clipboard.setData(ClipboardData(text: s.code));
                        showToast(context, l10n.copied);
                      },
              ),
              UIconButton(
                key: const ValueKey('friends-reset-code'),
                tooltip: l10n.friendsResetCode,
                icon: AppIcons.refreshCw,
                onPressed: _busy || s == null
                    ? null
                    : () async {
                        if (!await confirm(context, title: l10n.friendsResetCode, message: l10n.friendsResetCodeConfirm)) return;
                        await _run(_repo.resetCode);
                      },
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Add by code.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: UTextField(
                  key: const ValueKey('friends-code-input'),
                  controller: _code,
                  enabled: !_busy,
                  textCapitalization: TextCapitalization.characters,
                  maxLength: 8,
                  label: l10n.friendsEnterCode,
                  error: codeError,
                  showCounter: false,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _code.text.trim().length == 8 ? _send() : null,
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: UButton(
                  key: const ValueKey('friends-send'),
                  onPressed: _busy || _code.text.trim().length != 8 ? null : _send,
                  label: Text(l10n.friendsAdd),
                ),
              ),
            ],
          ),
          if (codeError == null) ErrorBanner(error: _error),
          if (s != null && s.incoming.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(l10n.friendsIncoming, style: theme.textTheme.titleSmall),
            for (final f in s.incoming)
              URow(
                key: ValueKey('friend-incoming-${f.userId}'),
                padding: EdgeInsets.zero,
                leading: PersonAvatar(id: f.userId, name: f.displayName, radius: 18),
                title: Text(f.displayName),
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    UButton.quiet(onPressed: _busy ? null : () => _run(() => _repo.remove(f.userId)), label: Text(l10n.friendsDecline)),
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
            const SizedBox(height: 16),
            Text(l10n.friendsOutgoing, style: theme.textTheme.titleSmall),
            for (final f in s.outgoing)
              URow(
                padding: EdgeInsets.zero,
                leading: PersonAvatar(id: f.userId, name: f.displayName, radius: 18),
                title: Text(f.displayName),
                subtitle: Text(l10n.friendsWaiting),
                trailing: UButton.quiet(onPressed: _busy ? null : () => _run(() => _repo.remove(f.userId)), label: Text(l10n.cancel)),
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
              trailing: UIconButton(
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
