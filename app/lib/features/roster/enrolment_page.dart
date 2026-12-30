import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/realtime/live_throttle.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/error_view.dart';
import '../attendance/attendance_labels.dart' show dateTime;
import '../courses/course_models.dart';
import '../courses/courses_repository.dart';
import 'roster_repository.dart';

/// Add/drop (SDD §22.43): freeze the official roster, read what each import or school sync changed, mark auditors, and
/// see who has withdrawn (their records are kept).
class EnrolmentPage extends ConsumerStatefulWidget {
  const EnrolmentPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<EnrolmentPage> createState() => _EnrolmentPageState();
}

typedef _Data = ({FreezeState freeze, List<RosterDiff> diffs, List<Member> students, List<Member> withdrawn});

class _EnrolmentPageState extends ConsumerState<EnrolmentPage> {
  _Data? _data;
  Object? _loadError;
  Object? _error;
  bool _busy = false;

  RosterRepository get _repo => ref.read(rosterRepositoryProvider);

  /// Live (`course.changed roster`, SDD 9.4.4): the whole page is read again, at most once per [rosterLiveMinGap]. It is held back
  /// while an action of this page is running (its own reload follows) or a dialog is open; the page shows nothing in between.
  late final LiveThrottle _live = LiveThrottle(() async {
    if (!mounted) return;
    if (_busy || !(ModalRoute.of(context)?.isCurrent ?? true)) {
      _dirty = true;
      return;
    }
    await _load();
  });
  bool _dirty = false;

  @override
  void dispose() {
    _live.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<List<Member>> _all(String role) async {
    final out = <Member>[];
    String? cursor;
    do {
      final page = await _repo.members(widget.courseId, role: role, cursor: cursor, limit: 100);
      out.addAll(page.items);
      cursor = page.nextCursor;
    } while (cursor != null);
    return out;
  }

  Future<void> _load() async {
    try {
      final freeze = await _repo.freezeState(widget.courseId);
      final diffs = await _repo.diffs(widget.courseId);
      final students = await _all('student');
      final withdrawn = await _all('withdrawn');
      if (!mounted) return;
      setState(() {
        _data = (freeze: freeze, diffs: diffs, students: students, withdrawn: withdrawn);
        _loadError = null;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _run(Future<Object?> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
    _dirty = false;
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _setFrozen(bool frozen, int counted) async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: frozen ? l10n.enrolFreeze : l10n.enrolUnfreeze,
      message: frozen ? l10n.enrolFreezeConfirm(counted) : l10n.enrolUnfreezeConfirm,
      confirmLabel: frozen ? l10n.enrolFreeze : l10n.enrolUnfreeze,
    );
    if (ok) {
      await _run(() => _repo.setFrozen(widget.courseId, frozen));
    } else if (_dirty && mounted) {
      // The dialog held a live update back: catch up now it is closed.
      _dirty = false;
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final isOwner = ref.watch(courseProvider(widget.courseId)).value?.role == CourseRole.owner;
    listenCourseChanged(ref, widget.courseId, 'roster', _live.poke, active: () => mounted);
    final d = _data;
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(text, style: theme.textTheme.titleMedium),
    );
    Widget note(String text) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Text(text, style: theme.textTheme.bodyMedium),
    );
    return UPage(
      title: Text(l10n.enrolTitle),
      onRefresh: _busy ? null : _load,
      body: d == null
          ? (_loadError == null
                ? const ULoading()
                : ErrorView(
                    error: _loadError!,
                    describe: ErrorCodeMapper.describe,
                    onRetry: () {
                      setState(() => _loadError = null);
                      _load();
                    },
                  ))
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 32).clearOfBottom(context),
                  children: [
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: ErrorBanner(error: _error),
                      ),
                    ..._freeze(l10n, d, isOwner, heading, note),
                    heading(l10n.enrolDiffs),
                    if (d.diffs.isEmpty) note(l10n.enrolNoDiffs),
                    for (final diff in d.diffs) _diff(l10n, diff),
                    heading(l10n.enrolAuditors),
                    note(l10n.enrolAuditorsNote),
                    for (final m in d.students)
                      UObjectCard(
                        margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: USwitchRow(
                          key: ValueKey('audit-${m.userId}'),
                          title: Text(m.displayName),
                          subtitle: Text([?m.studentNo, m.email].join(' · ')),
                          value: m.auditing,
                          onChanged: _busy || d.freeze.frozen != null
                              ? null
                              : (v) => _run(() => _repo.setAuditing(widget.courseId, m.userId, v)),
                        ),
                      ),
                    heading(l10n.enrolWithdrawn(d.withdrawn.length)),
                    if (d.withdrawn.isEmpty) note(l10n.enrolNoWithdrawn),
                    for (final (i, m) in d.withdrawn.indexed)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: UListRow(
                          key: ValueKey('withdrawn-${m.userId}'),
                          first: i == 0,
                          title: Text(m.displayName),
                          subtitle: Text([?m.studentNo, m.email].join(' · ')),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  List<Widget> _freeze(AppLocalizations l10n, _Data d, bool isOwner, Widget Function(String) heading, Widget Function(String) note) {
    final f = d.freeze.frozen;
    final counted = d.students.where((m) => !m.auditing).length;
    return [
      heading(l10n.enrolRoster),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Text(
          f == null ? l10n.enrolNotFrozen(counted) : l10n.enrolFrozen(dateTime(f.frozenAt), f.frozenBy ?? '—', f.studentCount),
          key: const ValueKey('freeze-state'),
        ),
      ),
      if (isOwner)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: f == null
                ? UButton(
                    key: const ValueKey('freeze'),
                    onPressed: _busy ? null : () => _setFrozen(true, counted),
                    label: Text(l10n.enrolFreeze),
                  )
                : UButton.secondary(
                    key: const ValueKey('unfreeze'),
                    onPressed: _busy ? null : () => _setFrozen(false, counted),
                    label: Text(l10n.enrolUnfreeze),
                  ),
          ),
        ),
      for (final past in d.freeze.history.where((h) => h.unfrozenAt != null))
        note(l10n.enrolFreezeHistory(dateTime(past.frozenAt), past.frozenBy ?? '—', dateTime(past.unfrozenAt!), past.unfrozenBy ?? '—')),
    ];
  }

  Widget _diff(AppLocalizations l10n, RosterDiff diff) {
    List<Widget> group(String title, List<RosterPerson> people) => [
      if (people.isNotEmpty) ...[
        Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: PaperTag(title)),
        for (final p in people) URow(dense: true, title: Text(p.label)),
      ],
    ];
    return UObjectCard(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: UExpander(
        key: ValueKey('diff-${diff.id}'),
        title: Text(
          [
            dateTime(diff.createdAt),
            diff.source == 'sync' ? l10n.enrolSourceSync : l10n.enrolSourceImport,
            if (!diff.applied) l10n.enrolNotApplied,
          ].join(' · '),
        ),
        subtitle: Text(l10n.enrolDiffCounts(diff.added.length, diff.removed.length, diff.missing.length)),
        children: [
          ...group(l10n.enrolAdded, diff.added),
          ...group(l10n.enrolRemoved, diff.removed),
          ...group(l10n.enrolMissing, diff.missing),
        ],
      ),
    );
  }
}
