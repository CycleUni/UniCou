import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/realtime/away_from_list.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_throttle.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paging/paged.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/new_content_chip.dart';
import '../ai_changes/ai_changes_repository.dart' show listenAiUndone;
import '../courses/course_badges.dart';
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import 'add_member_dialog.dart';
import 'groups_page.dart' show GroupsBody;
import 'groups_repository.dart' show groupsProvider;
import 'member_status.dart';
import 'roster_repository.dart';
import 'student_no_actions.dart';

/// T-ROS-03: students by seat number (cursor scroll), search, remove; single add and CSV import.
/// T-ROS-07: a seat-order mode (drag on wide windows, up/down buttons on compact ones); groups live on
/// a view of their own beside students and staff (T-ROS-08～10).
/// Unclaimed invitations show their end date and can be renewed; suspected duplicate accounts are marked (§22.36, §22.37).
/// Typed-in and conflicting student numbers are marked and settled from the row, a student without one can be given one,
/// and a notice filters the conflicts (§22.69).
class RosterPage extends ConsumerStatefulWidget {
  const RosterPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<RosterPage> createState() => _RosterPageState();
}

class _RosterPageState extends ConsumerState<RosterPage> {
  late final PagedController<Member> _paged = PagedController(_fetcher());
  final _scroll = ScrollController();

  /// Live updates (`course.changed roster`, SDD 9.4.4): at most one read per [rosterLiveMinGap]; held back while the staff are in
  /// the middle of something (a dialog, seat-order mode, scrolled away from the top) and offered as a chip instead.
  late final LiveThrottle _live = LiveThrottle(_liveRefresh);
  bool _stale = false;
  int _modal = 0;
  final _search = TextEditingController();
  Timer? _searchDebounce;
  String _role = 'student';

  /// The course's unclaimed invitations, from the latest first page.
  InviteSummary _invites = const InviteSummary();
  bool _renewing = false;

  /// Students whose number is in conflict (latest first page), and whether the list shows only them.
  int _conflicts = 0;
  bool _conflictsOnly = false;

  /// Seat-order mode: the whole student list, in seat order; null while it loads.
  bool _reordering = false;
  List<Member>? _seats;

  /// What the last read of the list covers of the `roster` hints.
  late final HintLedger _ledger = HintLedger.of(context, widget.courseId);

  AwayFromList _leaving() => AwayFromList(ref, widget.courseId, ledger: _ledger, scopes: const ['roster']);

  PageFetcher<Member> _fetcher() => (cursor) async {
    Future<MemberPage> read() => ref
        .read(rosterRepositoryProvider)
        .members(widget.courseId, role: _role, cursor: cursor, studentNoState: _conflictsOnly ? 'conflict' : null);
    var page = await (cursor == null ? _ledger.during(read) : read());
    // Nothing left to filter (settled here or by somebody else): the whole roster instead of an empty list (SDD §22.69).
    if (cursor == null && mounted && _conflictsOnly && page.studentNoConflicts == 0) {
      _conflictsOnly = false;
      page = await _ledger.during(read);
    }
    if (cursor == null && mounted) {
      setState(() {
        _invites = page.invites;
        _conflicts = page.studentNoConflicts;
      });
    }
    return page;
  };

  /// Reads the list again (and keeps a running search covering every page).
  Future<void> _reload() async {
    if (_stale) setState(() => _stale = false);
    await _paged.reload();
    if (mounted && _search.text.trim().isNotEmpty) await _paged.loadAll();
  }

  /// The refresh command: the place in the list, the filter and the search stay.
  Future<void> _refresh() async {
    if (_role == 'groups') return ref.refresh(groupsProvider(widget.courseId).future).then<void>((_) {});
    if (_stale) setState(() => _stale = false);
    await _paged.reread();
    if (mounted && _search.text.trim().isNotEmpty) await _paged.loadAll();
  }

  @override
  void initState() {
    super.initState();
    _paged.loadMore();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _live.dispose();
    _scroll.dispose();
    _paged.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Rows move only when nothing is in progress: not while a dialog or another page is on top (a student number being edited), in
  /// seat-order mode, or with the list scrolled away from the top (the rows under the reader's finger stay).
  bool _holdLive() =>
      _reordering || _modal > 0 || !(ModalRoute.of(context)?.isCurrent ?? true) || (_scroll.hasClients && _scroll.offset > 24);

  Future<void> _liveRefresh() async {
    if (!mounted || _role == 'groups') return;
    if (_holdLive()) {
      if (!_stale) setState(() => _stale = true);
      return;
    }
    await _applyLive();
  }

  /// Reads the shown list again in place, then says in a live region what changed.
  Future<void> _applyLive() async {
    final l10n = AppLocalizations.of(context);
    final view = View.of(context);
    final dir = Directionality.of(context);
    ref.invalidate(savedRosterProvider(widget.courseId));
    final filtered = _conflictsOnly;
    final r = await _paged.refresh((m) => m.userId);
    if (!mounted) return;
    if (_stale) setState(() => _stale = false);
    if (r == null) return;
    // The filter went off with the last conflict: the rows that came back are not new members.
    final text = filtered && !_conflictsOnly
        ? l10n.studentNoConflictsSummary(0)
        : r.added > 0
        ? l10n.rosterLiveAdded(r.added)
        : r.removed > 0
        ? l10n.rosterLiveRemoved(r.removed)
        : null;
    if (text != null) unawaited(SemanticsService.sendAnnouncement(view, text, dir));
  }

  /// Runs [f] (a dialog, another page, a write the staff are making): live updates wait until it is done, then catch up once.
  Future<T> _modally<T>(Future<T> Function() f) async {
    _modal++;
    try {
      return await f();
    } finally {
      _modal--;
      if (mounted) unawaited(_flushStale());
    }
  }

  /// After something that held updates back (a dialog closed): catch up once.
  Future<void> _flushStale() async {
    if (_stale && mounted && !_holdLive()) await _applyLive();
  }

  void _onSearch(String q) {
    setState(() {});
    _searchDebounce?.cancel();
    // Search covers the whole roster (≤ ROSTER_MAX), so debounce keystrokes before pulling remaining pages.
    if (q.trim().isEmpty) return;
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted && _search.text.trim().isNotEmpty) unawaited(_paged.loadAll());
    });
  }

  Future<void> _add() async {
    final result = await _modally(() => showAddMemberDialog(context, courseId: widget.courseId));
    if (result == null || !mounted) return;
    final l10n = AppLocalizations.of(context);
    showToast(
      context,
      result.alreadyMember
          ? l10n.memberAlreadyIn
          : result.createdAccount
          ? l10n.memberAddedNewAccount
          : l10n.memberAdded,
    );
    await _paged.reload();
  }

  Future<void> _import() async {
    final done = await _modally(() => context.push<bool>('/courses/${widget.courseId}/roster/import'));
    if (!mounted) return;
    ref.invalidate(savedRosterProvider(widget.courseId));
    if (done == true) await _paged.reload();
  }

  /// Add/drop: auditors, freezing the roster, difference reports and withdrawn students (SDD §22.43).
  Future<void> _enrolment() async {
    final away = _leaving();
    await _modally(() => context.push<void>('/courses/${widget.courseId}/roster/enrolment'));
    if (mounted && away.mayHaveChanged) await _reload();
  }

  Future<void> _startReorder() async {
    _search.clear();
    setState(() {
      _reordering = true;
      _seats = null;
    });
    if (_conflictsOnly) await _showConflicts(false);
    await _paged.loadAll();
    if (!mounted) return;
    if (_paged.error != null) {
      setState(() => _reordering = false);
      showToast(context, ErrorCodeMapper.describe(context, _paged.error!));
      return;
    }
    setState(() => _seats = [..._paged.items]);
  }

  void _finishReorder() {
    setState(() {
      _reordering = false;
      _seats = null;
      _stale = false;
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
      showToast(context, ErrorCodeMapper.describe(context, e));
    }
  }

  Widget _seatList(AppLocalizations l10n, bool wide) {
    final seats = _seats;
    if (seats == null) return const ULoading();
    Widget tile(int i, {Widget? trailing}) {
      final m = seats[i];
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: UListRow(
          key: ValueKey('seat-${m.userId}'),
          first: i == 0,
          leading: SeatNo(m.seatNo),
          title: Text(m.displayName),
          subtitle: m.studentNo == null ? null : Text(m.studentNo!),
          trailing: trailing,
        ),
      );
    }

    if (wide) {
      return ReorderableListView.builder(
        key: const ValueKey('seat-list'),
        buildDefaultDragHandles: false,
        padding: EdgeInsets.zero.clearOfBottom(context),
        itemCount: seats.length,
        onReorderItem: _move,
        itemBuilder: (context, i) => KeyedSubtree(
          key: ValueKey('seat-row-${seats[i].userId}'),
          child: tile(
            i,
            trailing: ReorderableDragStartListener(index: i, child: const Icon(AppIcons.gripHorizontal)),
          ),
        ),
      );
    }
    return ListView.builder(
      key: const ValueKey('seat-list'),
      padding: EdgeInsets.zero.clearOfBottom(context),
      itemCount: seats.length,
      itemBuilder: (context, i) => tile(
        i,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            UIconButton(
              key: ValueKey('seat-up-${seats[i].userId}'),
              tooltip: l10n.seatMoveUp,
              icon: AppIcons.arrowUp,
              onPressed: i == 0 ? null : () => _move(i, i - 1),
            ),
            UIconButton(
              key: ValueKey('seat-down-${seats[i].userId}'),
              tooltip: l10n.seatMoveDown,
              icon: AppIcons.arrowDown,
              onPressed: i == seats.length - 1 ? null : () => _move(i, i + 1),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _remove(Member m) async {
    final l10n = AppLocalizations.of(context);
    if (!await _modally(
      () => confirm(
        context,
        title: l10n.memberRemove,
        message: l10n.memberRemoveConfirm(m.displayName),
        confirmLabel: l10n.memberRemove,
        destructive: true,
      ),
    )) {
      return;
    }
    try {
      await ref.read(rosterRepositoryProvider).remove(widget.courseId, m.userId);
      if (!mounted) return;
      _paged.removeWhere((x) => x.userId == m.userId);
      // Its twin's mark and the invitation counts change with it, and so does a conflict's other side (SDD §22.69).
      if (m.duplicates.isNotEmpty || !m.activated || m.isConflict || m.studentNoTaken != null) {
        unawaited(ref.read(courseBadgesProvider(widget.courseId).notifier).refresh());
        await _reload();
      }
    } on Object catch (e) {
      if (!mounted) return;
      showToast(context, ErrorCodeMapper.describe(context, e));
    }
  }

  /// Renews one member's invitation, or every unclaimed one of the course when [m] is null.
  Future<void> _renew([Member? m]) async {
    if (_renewing) return;
    _renewing = true;
    try {
      final r = await ref.read(rosterRepositoryProvider).renewInvites(widget.courseId, userId: m?.userId);
      if (!mounted) return;
      showToast(context, renewalMessage(AppLocalizations.of(context), r));
    } on Object catch (e) {
      if (!mounted) return;
      showToast(context, ErrorCodeMapper.describe(context, e));
      // Claimed (or gone) meanwhile: the reload below shows it.
    } finally {
      _renewing = false;
    }
    if (!mounted) return;
    unawaited(ref.read(courseBadgesProvider(widget.courseId).notifier).refresh());
    await _reload();
  }

  Future<void> _showConflicts(bool only) {
    setState(() => _conflictsOnly = only);
    return _paged.setFetcher(_fetcher());
  }

  Future<void> _settleNo(Member m, StudentNoAction action) async {
    // The student number is being settled (dialogs, then the write): live updates wait, and the reload below covers them.
    final done = await _modally(() => runStudentNoAction(context, ref.read(rosterRepositoryProvider), widget.courseId, m, action));
    if (done && mounted) await _reload();
  }

  Future<void> _showDuplicates(Member m) async {
    final remove = await _modally(
      () => showDuplicatesDialog(context, member: m, accountCenterUrl: ref.read(appConfigProvider).accountCenterUrl),
    );
    if (remove && mounted) await _remove(m);
  }

  Widget _memberRow(AppLocalizations l10n, Member m, {required bool archived}) {
    final renewable = !archived && !m.activated && m.inviteExpiresAt != null;
    final student = m.courseRole == 'student';
    final settle = !archived && student && (m.isClaimed || m.isConflict);
    final unset = !archived && student && m.studentNo == null;
    final remove = UIconButton(tooltip: l10n.memberRemove, icon: AppIcons.userMinus, onPressed: () => _remove(m));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: UListRow(
        key: ValueKey('member-${m.userId}'),
        threeLine: true,
        leading: SeatNo(m.seatNo),
        title: Text(m.displayName),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text([if (m.studentNo != null) m.studentNo!, m.email].join(' · ')),
            MemberStatus(member: m, warningDays: _invites.warningDays, onShowDuplicates: () => _showDuplicates(m)),
          ],
        ),
        // A pending invitation or a number to settle or set puts the actions behind "more"; anyone else has only "remove".
        trailing: renewable || settle || unset
            ? UMenuButton<VoidCallback>(
                key: ValueKey('member-menu-${m.userId}'),
                tooltip: l10n.actMore,
                onSelected: (run) => run(),
                items: [
                  if (settle) ...studentNoMenuItems(l10n, (a) => _settleNo(m, a)),
                  if (unset) ...studentNoSetMenuItems(l10n, m, (a) => _settleNo(m, a)),
                  if (renewable)
                    UMenuItem(
                      key: const ValueKey('renew-invite'),
                      value: () => _renew(m),
                      icon: AppIcons.refreshCw,
                      label: l10n.inviteRenew,
                    ),
                  if (student)
                    UMenuItem(
                      key: const ValueKey('remove-member'),
                      value: () => _remove(m),
                      icon: AppIcons.userMinus,
                      label: l10n.memberRemove,
                      destructive: true,
                    ),
                ],
              )
            : student
            ? remove
            : null,
      ),
    );
  }

  /// Above the list while invitations are about to lapse.
  Widget _expiringNotice(AppLocalizations l10n) => Padding(
    key: const ValueKey('invites-expiring'),
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(AppIcons.clock, size: 20, color: context.appColors.brick),
            const SizedBox(width: 8),
            Expanded(child: Text(l10n.inviteExpiringSummary(_invites.expiringSoon, _invites.warningDays))),
          ],
        ),
        UButton.quiet(key: const ValueKey('renew-all-notice'), onPressed: _renew, label: Text(l10n.inviteRenewAll)),
      ],
    ),
  );

  /// Above the student list while numbers are in conflict, or while it shows only those.
  Widget _conflictNotice(AppLocalizations l10n) => Padding(
    key: const ValueKey('student-no-conflicts'),
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(AppIcons.circleAlert, size: 20, color: context.appColors.brick),
            const SizedBox(width: 8),
            Expanded(child: Text(l10n.studentNoConflictsSummary(_conflicts))),
          ],
        ),
        UButton.quiet(
          key: const ValueKey('student-no-conflicts-toggle'),
          onPressed: () => _showConflicts(!_conflictsOnly),
          label: Text(_conflictsOnly ? l10n.rosterFilterAll : l10n.studentNoConflictsOnly),
        ),
      ],
    ),
  );

  /// Above the student list while members who joined are on the kept class list and not confirmed yet (§22.89).
  Widget _savedNotice(AppLocalizations l10n, int toConfirm) => Padding(
    key: const ValueKey('saved-roster-notice'),
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(AppIcons.clipboardCheck, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(l10n.savedRosterToConfirm(toConfirm))),
          ],
        ),
        UButton.quiet(key: const ValueKey('saved-roster-open'), onPressed: _import, label: Text(l10n.savedRosterCompare)),
      ],
    ),
  );

  /// T-AUTH-02: owner only (the backend refuses TAs anyway).
  Future<void> _manageTas() async {
    final away = _leaving();
    await _modally(() => context.push<void>('/courses/${widget.courseId}/roster/tas'));
    if (mounted && _role == 'staff' && away.mayHaveChanged) await _paged.reload();
  }

  /// The search box moves between the two arrangements below and keeps the focus and the keyboard.
  final _searchKey = GlobalKey();

  /// Role switch, search and actions. Phones: each on its own line, the actions sharing one row (a wrap left them
  /// ragged); wide windows: one wrapping row.
  Widget _toolbar(AppLocalizations l10n, bool wide, bool students, bool isOwner, bool archived, {bool withAdd = true}) {
    final segment = USegmented<String>(
      expand: !wide,
      segments: [
        USegment(value: 'student', label: l10n.rosterStudents),
        USegment(value: 'staff', label: l10n.rosterStaff),
        USegment(value: 'groups', label: l10n.rosterGroups),
      ],
      selected: _role,
      onChanged: (s) {
        setState(() {
          _role = s;
          _conflictsOnly = false;
        });
        if (s != 'groups') _paged.setFetcher(_fetcher());
      },
    );
    final search = SizedBox(
      key: _searchKey,
      width: wide ? 320 : double.infinity,
      child: UTextField(
        key: const ValueKey('roster-search'),
        controller: _search,
        onChanged: _onSearch,
        prefixIcon: AppIcons.search,
        hint: l10n.rosterSearchHint,
      ),
    );
    // "Add" is the one main action and stays in view; import and seat order go into "more" (two lines).
    final add = UButton(key: const ValueKey('add-member'), onPressed: _add, icon: AppIcons.userPlus, label: Text(l10n.memberAdd));
    final more = UMenuButton<VoidCallback>(
      key: const ValueKey('roster-more'),
      tooltip: l10n.actMore,
      onSelected: (run) => run(),
      items: [
        UMenuItem(key: const ValueKey('import-roster'), value: _import, icon: AppIcons.fileUp, label: l10n.rosterImport),
        UMenuItem(key: const ValueKey('reorder-seats'), value: _startReorder, icon: AppIcons.arrowUpDown, label: l10n.rosterReorder),
        UMenuItem(key: const ValueKey('roster-enrolment'), value: _enrolment, icon: AppIcons.clipboardCheck, label: l10n.enrolTitle),
        if (!archived && _invites.pending > 0)
          UMenuItem(key: const ValueKey('renew-all'), value: _renew, icon: AppIcons.refreshCw, label: l10n.inviteRenewAll),
      ],
    );
    final manageTas = UButton.secondary(
      key: const ValueKey('manage-tas'),
      onPressed: _manageTas,
      icon: AppIcons.usersRound,
      label: Text(l10n.tasManage),
    );
    if (_role == 'groups') {
      return Align(alignment: AlignmentDirectional.centerStart, child: segment);
    }
    if (wide) {
      return Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          segment,
          search,
          if (students) ...[if (withAdd) add, more],
          if (!students && isOwner) manageTas,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        segment,
        const SizedBox(height: 8),
        search,
        if (students)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Expanded(child: withAdd ? SizedBox(height: 48, child: add) : const SizedBox.shrink()),
                const SizedBox(width: 8),
                more,
              ],
            ),
          ),
        if (!students && isOwner) Padding(padding: const EdgeInsets.only(top: 8), child: manageTas),
      ],
    );
  }

  /// The tools go from one view of the page to the next and keep the focus.
  final _toolsKey = GlobalKey();

  List<Widget> _notices(AppLocalizations l10n, {required bool students, required bool archived}) {
    if (archived) return const [];
    final toConfirm = ref.watch(savedRosterProvider(widget.courseId)).value?.toConfirm ?? 0;
    return [
      if (_invites.expiringSoon > 0) _expiringNotice(l10n),
      if (students && (_conflicts > 0 || _conflictsOnly)) _conflictNotice(l10n),
      if (students && toConfirm > 0) _savedNotice(l10n, toConfirm),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final course = ref.watch(courseProvider(widget.courseId)).value;
    final isOwner = course?.role == CourseRole.owner;
    final archived = course?.isArchived ?? false;
    // Narrower, the row would break and leave its buttons ragged.
    final wide = WindowSize.of(context) == WindowSize.large;
    final students = _role == 'student';
    listenCourseChanged(ref, widget.courseId, 'roster', _live.poke, active: () => mounted, ledger: _ledger);
    listenAiUndone(ref, widget.courseId, const {'member', 'staff', 'roster', 'group'}, _reload);
    Widget toolbar({bool withAdd = true}) => Padding(
      key: _toolsKey,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: _toolbar(l10n, wide, students, isOwner, archived, withAdd: withAdd),
    );
    final tools = toolbar();
    Widget head(Widget tools) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        tools,
        ..._notices(l10n, students: students, archived: archived),
      ],
    );
    return UPage(
      // Not while the seats are put in order.
      onRefresh: _reordering ? null : _refresh,
      body: Column(
        children: [
          if (_reordering)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  Expanded(child: Text(l10n.rosterReorderHint)),
                  const SizedBox(width: 8),
                  UButton(key: const ValueKey('reorder-done'), onPressed: _finishReorder, label: Text(l10n.rosterReorderDone)),
                ],
              ),
            ),
          if (_stale && !_reordering && _role != 'groups')
            NewContentChip(
              label: l10n.rosterLiveStale,
              onTap: () {
                setState(() => _stale = false);
                if (_scroll.hasClients) _scroll.jumpTo(0);
                unawaited(_applyLive());
              },
            ),
          Expanded(
            child: _role == 'groups'
                ? GroupsBody(key: const ValueKey('roster-groups'), courseId: widget.courseId, head: tools)
                : _reordering
                ? _seatList(l10n, wide)
                : PagedListView<Member>(
                    controller: _paged,
                    scroll: _scroll,
                    ruled: true,
                    filter: _search.text.trim().isEmpty ? null : (m) => m.matches(_search.text),
                    // D22: no search match is not an empty roster; it offers clearing the search instead.
                    empty: _search.text.trim().isNotEmpty
                        ? EmptyView(
                            icon: AppIcons.searchX,
                            kind: EmptyKind.notFound,
                            message: l10n.rosterNoMatch,
                            action: UButton.secondary(
                              key: const ValueKey('roster-clear-search'),
                              onPressed: () {
                                _search.clear();
                                setState(() {});
                              },
                              label: Text(l10n.emptyClearFilters),
                            ),
                          )
                        : EmptyView(
                            key: const ValueKey('roster-empty'),
                            icon: AppIcons.userPlus,
                            message: l10n.rosterEmpty,
                            action: students
                                ? Wrap(
                                    spacing: 8,
                                    children: [
                                      UButton(
                                        key: const ValueKey('roster-empty-import'),
                                        onPressed: _import,
                                        label: Text(l10n.rosterImport),
                                      ),
                                      UButton.secondary(
                                        key: const ValueKey('roster-empty-add'),
                                        onPressed: _add,
                                        label: Text(l10n.memberAdd),
                                      ),
                                    ],
                                  )
                                : null,
                          ),
                    head: head(tools),
                    // The empty view adds the first ones; a search without a match does not.
                    emptyHead: students && _search.text.trim().isEmpty ? head(toolbar(withAdd: false)) : null,
                    itemBuilder: (context, m) => _memberRow(l10n, m, archived: archived),
                  ),
          ),
        ],
      ),
    );
  }
}
