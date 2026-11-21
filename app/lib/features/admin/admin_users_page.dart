import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/errors/app_error.dart';
import '../../core/layout/breakpoints.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paging/paged.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../auth/account_page.dart' show roleLabel;
import 'admin_repository.dart';
import 'admin_scaffold.dart';

enum _Action { approve, reject, ban, unban }

/// M1-F06: teacher approval (A-07), bans, search. Large screens get a table.
class AdminUsersPage extends ConsumerStatefulWidget {
  const AdminUsersPage({super.key});

  @override
  ConsumerState<AdminUsersPage> createState() => _AdminUsersPageState();
}

class _AdminUsersPageState extends ConsumerState<AdminUsersPage> {
  /// Opens on pending teacher applications — the queue that needs action.
  bool _pendingOnly = true;
  String _query = '';
  Object? _error;
  String? get _myId => switch (ref.read(authStateProvider)) {
    SignedIn(:final userId) => userId,
    _ => null,
  };

  late final PagedController<AdminUser> _paged = PagedController(_fetcher());

  PageFetcher<AdminUser> _fetcher() =>
      (cursor) => ref.read(adminRepositoryProvider).users(q: _query, teacherStatus: _pendingOnly ? 'pending' : null, cursor: cursor);

  @override
  void initState() {
    super.initState();
    _paged.loadMore();
  }

  @override
  void dispose() {
    _paged.dispose();
    super.dispose();
  }

  Future<void> _act(AdminUser u, _Action a) async {
    final l10n = AppLocalizations.of(context);
    if (a == _Action.ban &&
        !await confirm(
          context,
          title: l10n.adminBan,
          message: l10n.adminBanConfirm(u.displayName),
          confirmLabel: l10n.adminBan,
          destructive: true,
        )) {
      return;
    }
    setState(() => _error = null);
    final repo = ref.read(adminRepositoryProvider);
    try {
      final updated = await switch (a) {
        _Action.approve => repo.update(u, teacherStatus: 'approved'),
        _Action.reject => repo.update(u, teacherStatus: 'none'),
        _Action.ban => repo.update(u, isBanned: true),
        _Action.unban => repo.update(u, isBanned: false),
      };
      if (_pendingOnly && updated.teacherStatus != 'pending') {
        _paged.removeWhere((x) => x.id == u.id);
      } else {
        _paged.replaceWhere((x) => x.id == u.id, updated);
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
      // Someone else changed this user: show the current state.
      if (e is AppError && e.code == 'common.errConflict') await _paged.reload();
    }
  }

  /// The server refuses self-modification (`admin.errSelfModify`); don't offer it.
  List<_Action> _actionsFor(AdminUser u) => u.id == _myId
      ? const []
      : [
          if (u.teacherStatus == 'pending') ...[_Action.approve, _Action.reject],
          if (u.isBanned) _Action.unban else _Action.ban,
        ];

  String _actionLabel(AppLocalizations l10n, _Action a) => switch (a) {
    _Action.approve => l10n.adminApproveTeacher,
    _Action.reject => l10n.adminRejectTeacher,
    _Action.ban => l10n.adminBan,
    _Action.unban => l10n.adminUnban,
  };

  List<Widget> _badges(AppLocalizations l10n, AdminUser u) => [
    if (u.teacherStatus == 'pending') Chip(label: Text(l10n.adminTeacherPending), visualDensity: VisualDensity.compact),
    if (u.isBanned) Chip(label: Text(l10n.adminBanned), visualDensity: VisualDensity.compact),
    if (!u.activated) Chip(label: Text(l10n.memberNotActivated), visualDensity: VisualDensity.compact),
  ];

  Widget _actionButtons(AppLocalizations l10n, AdminUser u) => Wrap(
    spacing: 4,
    children: [
      for (final a in _actionsFor(u))
        TextButton(key: ValueKey('${a.name}-${u.id}'), onPressed: () => _act(u, a), child: Text(_actionLabel(l10n, a))),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final large = WindowSize.of(context) == WindowSize.large;
    final needsSignIn = _error is AppError && (_error! as AppError).code == 'auth.errRecentSignInRequired';
    return AdminScaffold(
      selected: 0,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(value: true, label: Text(l10n.adminPendingTeachers)),
                    ButtonSegment(value: false, label: Text(l10n.adminAllUsers)),
                  ],
                  selected: {_pendingOnly},
                  onSelectionChanged: (s) {
                    setState(() => _pendingOnly = s.first);
                    _paged.setFetcher(_fetcher());
                  },
                ),
                SizedBox(
                  width: 320,
                  child: TextField(
                    key: const ValueKey('admin-search'),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l10n.adminSearchHint, isDense: true),
                    onSubmitted: (q) {
                      _query = q.trim();
                      _paged.setFetcher(_fetcher());
                    },
                  ),
                ),
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ErrorBanner(error: _error),
                  if (needsSignIn) TextButton(onPressed: () => ref.read(sessionProvider).logout(), child: Text(l10n.signInAgain)),
                ],
              ),
            ),
          Expanded(
            child: PagedListView<AdminUser>(
              controller: _paged,
              padding: EdgeInsets.zero,
              empty: EmptyView(
                key: const ValueKey('admin-empty'),
                icon: Icons.verified_user_outlined,
                message: _pendingOnly ? l10n.adminNoPending : l10n.adminNoUsers,
              ),
              itemBuilder: (context, u) => large
                  ? _UserRow(
                      key: ValueKey('user-${u.id}'),
                      cells: [
                        Text(u.displayName),
                        Text(u.email),
                        Text(roleLabel(l10n, u.role)),
                        Wrap(spacing: 4, children: _badges(l10n, u)),
                        _actionButtons(l10n, u),
                      ],
                    )
                  : ListTile(
                      key: ValueKey('user-${u.id}'),
                      title: Text('${u.displayName} · ${roleLabel(l10n, u.role)}'),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(u.email),
                          Wrap(spacing: 4, children: [..._badges(l10n, u), _actionButtons(l10n, u)]),
                        ],
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Table-like row for the large breakpoint (fixed column flex, so rows line up while scrolling).
class _UserRow extends StatelessWidget {
  const _UserRow({super.key, required this.cells});
  final List<Widget> cells;
  static const _flex = [3, 4, 2, 3, 4];

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [for (var i = 0; i < cells.length; i++) Expanded(flex: _flex[i], child: cells[i])],
      ),
    ),
  );
}
