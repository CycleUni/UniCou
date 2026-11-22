import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paging/paged.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import 'add_member_dialog.dart';
import 'roster_repository.dart';

/// T-ROS-03: students by seat number (cursor scroll), search, remove; single add and CSV import.
/// T-ROS-07: a seat-order mode (drag on wide windows, up/down buttons on compact ones); groups live on
/// their own page (T-ROS-08～10).
class RosterPage extends ConsumerStatefulWidget {
  const RosterPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<RosterPage> createState() => _RosterPageState();
}

class _RosterPageState extends ConsumerState<RosterPage> {
  late final PagedController<Member> _paged = PagedController(_fetcher());
  final _search = TextEditingController();
  String _role = 'student';

  /// Seat-order mode: the whole student list, in seat order; null while it loads.
  bool _reordering = false;
  List<Member>? _seats;

  PageFetcher<Member> _fetcher() =>
      (cursor) => ref.read(rosterRepositoryProvider).members(widget.courseId, role: _role, cursor: cursor);

  @override
  void initState() {
    super.initState();
    _paged.loadMore();
  }

  @override
  void dispose() {
    _paged.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onSearch(String q) {
    setState(() {});
    // Search covers the whole roster (≤ ROSTER_MAX), so pull the remaining pages once.
    if (q.trim().isNotEmpty) _paged.loadAll();
  }

  Future<void> _add() async {
    final result = await showAddMemberDialog(context, courseId: widget.courseId);
    if (result == null || !mounted) return;
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.alreadyMember
              ? l10n.memberAlreadyIn
              : result.createdAccount
              ? l10n.memberAddedNewAccount
              : l10n.memberAdded,
        ),
      ),
    );
    await _paged.reload();
  }

  Future<void> _import() async {
    final done = await context.push<bool>('/courses/${widget.courseId}/roster/import');
    if (done == true) await _paged.reload();
  }

  Future<void> _startReorder() async {
    _search.clear();
    setState(() {
      _reordering = true;
      _seats = null;
    });
    await _paged.loadAll();
    if (!mounted) return;
    if (_paged.error != null) {
      setState(() => _reordering = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ErrorCodeMapper.describe(context, _paged.error!))));
      return;
    }
    setState(() => _seats = [..._paged.items]);
  }

  void _finishReorder() {
    setState(() {
      _reordering = false;
      _seats = null;
    });
    _paged.reload();
  }

  /// Moves the student at [from] to index [to]; shown right away, then confirmed with the server's seats.
  Future<void> _move(int from, int to) async {
    final before = _seats!;
    if (to < 0 || to >= before.length || from == to) return;
    final next = [...before];
    final m = next.removeAt(from);
    next.insert(to, m);
    final after = to == 0 ? null : next[to - 1].userId;
    setState(() => _seats = [for (var i = 0; i < next.length; i++) next[i].withSeat(i + 1)]);
    try {
      final seats = await ref.read(rosterRepositoryProvider).moveSeat(widget.courseId, userId: m.userId, afterUserId: after);
      if (!mounted || !_reordering) return;
      final updated = [for (final x in _seats!) x.withSeat(seats[x.userId] ?? x.seatNo)]
        ..sort((a, b) => (a.seatNo ?? 1 << 30).compareTo(b.seatNo ?? 1 << 30));
      setState(() => _seats = updated);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _seats = before);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ErrorCodeMapper.describe(context, e))));
    }
  }

  Widget _seatList(AppLocalizations l10n, bool wide) {
    final seats = _seats;
    if (seats == null) return const Center(child: CircularProgressIndicator());
    Widget tile(int i, {Widget? trailing}) {
      final m = seats[i];
      return ListTile(
        key: ValueKey('seat-${m.userId}'),
        leading: CircleAvatar(child: Text(m.seatNo?.toString() ?? '–')),
        title: Text(m.displayName),
        subtitle: m.studentNo == null ? null : Text(m.studentNo!),
        trailing: trailing,
      );
    }

    if (wide) {
      return ReorderableListView.builder(
        key: const ValueKey('seat-list'),
        buildDefaultDragHandles: false,
        itemCount: seats.length,
        onReorderItem: _move,
        itemBuilder: (context, i) => KeyedSubtree(
          key: ValueKey('seat-row-${seats[i].userId}'),
          child: tile(
            i,
            trailing: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
          ),
        ),
      );
    }
    return ListView.builder(
      key: const ValueKey('seat-list'),
      itemCount: seats.length,
      itemBuilder: (context, i) => tile(
        i,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              key: ValueKey('seat-up-${seats[i].userId}'),
              tooltip: l10n.seatMoveUp,
              icon: const Icon(Icons.arrow_upward),
              onPressed: i == 0 ? null : () => _move(i, i - 1),
            ),
            IconButton(
              key: ValueKey('seat-down-${seats[i].userId}'),
              tooltip: l10n.seatMoveDown,
              icon: const Icon(Icons.arrow_downward),
              onPressed: i == seats.length - 1 ? null : () => _move(i, i + 1),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _remove(Member m) async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(
      context,
      title: l10n.memberRemove,
      message: l10n.memberRemoveConfirm(m.displayName),
      confirmLabel: l10n.memberRemove,
      destructive: true,
    )) {
      return;
    }
    try {
      await ref.read(rosterRepositoryProvider).remove(widget.courseId, m.userId);
      _paged.removeWhere((x) => x.userId == m.userId);
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ErrorCodeMapper.describe(context, e))));
    }
  }

  /// T-AUTH-02: owner only (the backend refuses TAs anyway).
  Future<void> _manageTas() async {
    await context.push<void>('/courses/${widget.courseId}/roster/tas');
    if (mounted && _role == 'staff') await _paged.reload();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isOwner = ref.watch(courseProvider(widget.courseId)).value?.role == CourseRole.owner;
    final wide = WindowSize.of(context).showsTwoPanes;
    final students = _role == 'student';
    return Scaffold(
      floatingActionButton: students && !_reordering
          ? FloatingActionButton.extended(
              key: const ValueKey('add-member'),
              onPressed: _add,
              icon: const Icon(Icons.person_add_alt),
              label: Text(l10n.memberAdd),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: _reordering
                ? Row(
                    children: [
                      Expanded(child: Text(l10n.rosterReorderHint)),
                      const SizedBox(width: 8),
                      FilledButton(key: const ValueKey('reorder-done'), onPressed: _finishReorder, child: Text(l10n.rosterReorderDone)),
                    ],
                  )
                : Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SegmentedButton<String>(
                        segments: [
                          ButtonSegment(value: 'student', label: Text(l10n.rosterStudents)),
                          ButtonSegment(value: 'staff', label: Text(l10n.rosterStaff)),
                        ],
                        selected: {_role},
                        onSelectionChanged: (s) {
                          setState(() => _role = s.first);
                          _paged.setFetcher(_fetcher());
                        },
                      ),
                      SizedBox(
                        width: wide ? 320 : double.infinity,
                        child: TextField(
                          key: const ValueKey('roster-search'),
                          controller: _search,
                          onChanged: _onSearch,
                          decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l10n.rosterSearchHint, isDense: true),
                        ),
                      ),
                      if (students)
                        OutlinedButton.icon(
                          key: const ValueKey('import-roster'),
                          onPressed: _import,
                          icon: const Icon(Icons.upload_file),
                          label: Text(l10n.rosterImport),
                        ),
                      if (students)
                        OutlinedButton.icon(
                          key: const ValueKey('reorder-seats'),
                          onPressed: _startReorder,
                          icon: const Icon(Icons.swap_vert),
                          label: Text(l10n.rosterReorder),
                        ),
                      if (students)
                        OutlinedButton.icon(
                          key: const ValueKey('open-groups'),
                          onPressed: () => context.push('/courses/${widget.courseId}/roster/groups'),
                          icon: const Icon(Icons.groups_outlined),
                          label: Text(l10n.rosterGroups),
                        ),
                      if (!students && isOwner)
                        OutlinedButton.icon(
                          key: const ValueKey('manage-tas'),
                          onPressed: _manageTas,
                          icon: const Icon(Icons.supervisor_account_outlined),
                          label: Text(l10n.tasManage),
                        ),
                    ],
                  ),
          ),
          Expanded(
            child: _reordering
                ? _seatList(l10n, wide)
                : PagedListView<Member>(
                    controller: _paged,
                    filter: _search.text.trim().isEmpty ? null : (m) => m.matches(_search.text),
                    empty: _search.text.trim().isNotEmpty
                        ? EmptyView(icon: Icons.search_off, message: l10n.rosterNoMatch)
                        : EmptyView(
                            key: const ValueKey('roster-empty'),
                            icon: Icons.group_add_outlined,
                            message: l10n.rosterEmpty,
                            action: students
                                ? Wrap(
                                    spacing: 8,
                                    children: [
                                      FilledButton(onPressed: _import, child: Text(l10n.rosterImport)),
                                      OutlinedButton(onPressed: _add, child: Text(l10n.memberAdd)),
                                    ],
                                  )
                                : null,
                          ),
                    itemBuilder: (context, m) => ListTile(
                      key: ValueKey('member-${m.userId}'),
                      leading: CircleAvatar(child: Text(m.seatNo?.toString() ?? '–')),
                      title: Text(m.displayName),
                      subtitle: Text([if (m.studentNo != null) m.studentNo!, m.email].join(' · ')),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!m.activated) Chip(label: Text(l10n.memberNotActivated), visualDensity: VisualDensity.compact),
                          if (m.courseRole == 'student')
                            IconButton(
                              tooltip: l10n.memberRemove,
                              icon: const Icon(Icons.person_remove_outlined),
                              onPressed: () => _remove(m),
                            ),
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
