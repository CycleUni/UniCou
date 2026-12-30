import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/rule_divider.dart';
import '../../shared/projector/projector_shell.dart';
import '../../shared/projector/projector_window_button.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../courses/course_models.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider, courseProvider;
import '../safety/safety_repository.dart';
import '../safety/safety_widgets.dart';

/// Longest question (POLICY.LIVE_QA_MAX_CHARS on the server).
const qaMaxChars = 200;

/// Anonymous Q&A wall (T-INT-05/06, S-INT-03/04, D-05, D-22; SDD §22.21): `/courses/{cid}/live-qa`.
class QaRepository {
  QaRepository(this._api);
  final ApiClient _api;

  Future<LiveQa> setOpen(String cid, {required bool open}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/courses/$cid/live-qa', data: {'open': open});
    return LiveQa.fromJson(res.data!);
  });

  Future<LiveQa> clear(String cid) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/live-qa/clear', data: const <String, Object?>{});
    return LiveQa.fromJson(res.data!);
  });

  Future<QaQuestion> ask(String cid, String text) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/courses/$cid/live-qa/questions', data: {'text': text});
    return QaQuestion.fromJson(res.data!);
  });

  Future<void> withdraw(String cid, String qid) => apiCall(() async {
    await _api.dio.delete<void>('/courses/$cid/live-qa/questions/$qid', data: const <String, Object?>{});
  });

  Future<QaQuestion> vote(String cid, String qid, {required bool up}) => apiCall(() async {
    final res = await _api.dio.put<Map<String, dynamic>>('/courses/$cid/live-qa/questions/$qid/vote', data: {'up': up});
    return QaQuestion.fromJson(res.data!);
  });

  Future<QaQuestion> moderate(String cid, String qid, {bool? answered, bool? pinned, bool? hidden}) => apiCall(() async {
    final res = await _api.dio.patch<Map<String, dynamic>>(
      '/courses/$cid/live-qa/questions/$qid',
      data: {'answered': ?answered, 'pinned': ?pinned, 'hidden': ?hidden},
    );
    return QaQuestion.fromJson(res.data!);
  });
}

final qaRepositoryProvider = Provider<QaRepository>((ref) => QaRepository(ref.watch(apiClientProvider)));

void _showError(BuildContext context, Object e) => showToast(context, ErrorCodeMapper.describe(context, e));

/// A frozen question order for the wall and the projector.
///
/// Votes arrive while people read and tap, so re-sorting on every vote moves the question under the
/// reader's finger. The order is taken once (and again when the sort is chosen again); after that, votes
/// update in place and existing questions keep their places. A new question is inserted at its sorted
/// position, a removed one drops out, and pinning still floats a question to the top, because pinning is a
/// deliberate moderation action rather than a vote.
class _FrozenQaOrder {
  QaSort? _sort;
  final List<String> _ids = [];

  /// Take the sorted order again on the next [apply].
  void reset() => _sort = null;

  List<QaQuestion> apply(LiveQa qa, QaSort sort) {
    final sorted = qa.sorted(sort);
    if (_sort != sort) {
      _sort = sort;
      _ids
        ..clear()
        ..addAll(sorted.map((q) => q.id));
    } else {
      final present = sorted.map((q) => q.id).toSet();
      _ids.removeWhere((id) => !present.contains(id));
      for (var i = 0; i < sorted.length; i++) {
        final id = sorted[i].id;
        if (!_ids.contains(id)) _ids.insert(i.clamp(0, _ids.length), id);
      }
    }
    final byId = qa.questions;
    final ordered = [for (final id in _ids) ?byId[id]];
    return [...ordered.where((q) => q.pinned), ...ordered.where((q) => !q.pinned)];
  }
}

// ── entry points ─────────────────────────────────────

/// S-INT-03: a slim bar on the student's live page while the wall is on (or still shows questions).
class StudentQaBar extends ConsumerWidget {
  const StudentQaBar({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final qa = ref.watch(liveProvider(courseId).select((s) => s.qa));
    if (!qa.open && qa.questions.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final theme = Theme.of(context);
    return UTappable(
      key: const ValueKey('qa-bar'),
      semanticLabel: l10n.qaTitle,
      onTap: () => context.push('/courses/$courseId/live/qa'),
      builder: (context, _) => DecoratedBox(
        decoration: BoxDecoration(
          color: c.card,
          border: Border(
            top: BorderSide(color: c.line, width: context.ui.lineWidth),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Icon(AppIcons.messageCircleQuestion, size: 18, color: qa.open ? c.brick : c.inkSoft),
              const SizedBox(width: 8),
              Expanded(child: Text(l10n.qaTitle, style: theme.textTheme.titleSmall)),
              Text(l10n.qaQuestions(qa.questions.length), style: theme.textTheme.bodySmall?.copyWith(color: c.muted)),
              const SizedBox(width: 4),
              Icon(AppIcons.chevronRight, size: 16, color: c.muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens the wall from the class page. The switch flips at once; a refusal puts it back and says why.
Future<void> openQa(BuildContext context, WidgetRef ref, String courseId) async {
  final live = ref.read(liveProvider(courseId).notifier);
  final repo = ref.read(qaRepositoryProvider);
  final prev = ref.read(liveProvider(courseId)).qa;
  final toast = UToaster.of(context);
  final l10n = AppLocalizations.of(context);
  live.recordQa(prev.copyWith(open: true));
  try {
    live.recordQa(await repo.setOpen(courseId, open: true));
  } on Object catch (e) {
    live.recordQa(prev);
    toast.show(ErrorCodeMapper.text(l10n, e));
  }
}

/// T-INT-05 in the live console: the switch; when on (or questions remain), the count, the wall and the projector.
class QaStrip extends ConsumerStatefulWidget {
  const QaStrip({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<QaStrip> createState() => _QaStripState();
}

class _QaStripState extends ConsumerState<QaStrip> {
  bool _busy = false;

  Future<void> _switch(bool open) async {
    if (_busy) return;
    final live = ref.read(liveProvider(widget.courseId).notifier);
    final prev = ref.read(liveProvider(widget.courseId)).qa;
    setState(() => _busy = true);
    // Optimistic flip; the response confirms, a failure restores the wall with a toast.
    live.recordQa(prev.copyWith(open: open));
    try {
      final qa = await ref.read(qaRepositoryProvider).setOpen(widget.courseId, open: open);
      live.recordQa(qa);
    } on Object catch (e) {
      live.recordQa(prev);
      if (mounted) _showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final theme = Theme.of(context);
    final qa = ref.watch(liveProvider(widget.courseId).select((s) => s.qa));
    final archived = ref.watch(courseArchivedProvider(widget.courseId));
    final active = qa.open || qa.questions.isNotEmpty;
    // Off and empty: the class page's own row opens it.
    if (!active) return const SizedBox.shrink();
    final cid = widget.courseId;
    return DecoratedBox(
      key: const ValueKey('qa-strip'),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: c.line, width: context.ui.lineWidth),
        ),
      ),
      child: Padding(
        // The switch brings 4 of its own: it ends in line with the rest of the page, clear of the scrollbar.
        padding: const EdgeInsets.fromLTRB(16, 0, 12, 0),
        child: Row(
          children: [
            Icon(AppIcons.messageCircleQuestion, size: 18, color: c.inkSoft),
            const SizedBox(width: 8),
            Text(l10n.qaTitle, style: theme.textTheme.titleSmall),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                l10n.qaQuestions(qa.questions.values.where((q) => !q.hidden).length),
                key: const ValueKey('qa-count'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: c.muted),
              ),
            ),
            UButton.quiet(
              key: const ValueKey('qa-view'),
              compact: true,
              onPressed: () => context.push('/courses/$cid/live/qa'),
              label: Text(l10n.qaView),
            ),
            UIconButton(
              key: const ValueKey('qa-projector'),
              tooltip: l10n.liveProjector,
              icon: AppIcons.presentation,
              onPressed: () => context.push('/courses/$cid/live/qa-projector'),
            ),
            if (ref.watch(projectorWindowAvailableProvider))
              ProjectorWindowButton(
                key: const ValueKey('qa-projector-window'),
                location: '/courses/$cid/live/qa-projector',
                iconOnly: true,
              ),
            USwitch(
              key: const ValueKey('qa-switch'),
              value: qa.open,
              semanticLabel: l10n.qaTitle,
              onChanged: _busy || archived ? null : _switch,
            ),
          ],
        ),
      ),
    );
  }
}

// ── the wall ─────────────────────────────────────────

/// The wall for students (ask, upvote, withdraw their own) and staff (switch, moderate, clear).
class QaWallPage extends ConsumerStatefulWidget {
  const QaWallPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<QaWallPage> createState() => _QaWallPageState();
}

class _QaWallPageState extends ConsumerState<QaWallPage> {
  final _text = TextEditingController();
  QaSort _sort = QaSort.top;
  final _order = _FrozenQaOrder();
  bool _sending = false;
  final Set<String> _busy = {};

  String get cid => widget.courseId;
  LiveController get _live => ref.read(liveProvider(cid).notifier);
  QaRepository get _repo => ref.read(qaRepositoryProvider);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      _live.recordQaQuestion(await _repo.ask(cid, text));
      _text.clear();
    } on Object catch (e) {
      if (mounted) _showError(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// One action on question [q]; [removes] drops it locally on success.
  Future<void> _on(QaQuestion q, Future<QaQuestion?> Function() call) async {
    if (_busy.contains(q.id)) return;
    setState(() => _busy.add(q.id));
    try {
      final r = await call();
      if (r == null) {
        _live.recordQaRemoved(q.id);
      } else {
        _live.recordQaQuestion(r);
      }
    } on Object catch (e) {
      if (mounted) _showError(context, e);
    } finally {
      if (mounted) setState(() => _busy.remove(q.id));
    }
  }

  Future<void> _staffAction(String v) async {
    final l10n = AppLocalizations.of(context);
    if (v == 'clear') {
      final ok = await confirm(context, title: l10n.qaClear, message: l10n.qaClearConfirm, confirmLabel: l10n.qaClear, destructive: true);
      if (!ok) return;
    }
    // Optimistic flip / clear; the response confirms, a failure restores the wall with a toast.
    final prev = ref.read(liveProvider(cid)).qa;
    _live.recordQa(v == 'clear' ? prev.copyWith(questions: const {}) : prev.copyWith(open: v == 'on'));
    try {
      _live.recordQa(v == 'clear' ? await _repo.clear(cid) : await _repo.setOpen(cid, open: v == 'on'));
    } on Object catch (e) {
      _live.recordQa(prev);
      if (mounted) _showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final theme = Theme.of(context);
    final role = ref.watch(courseProvider(cid)).value?.role;
    final staff = role?.isStaff ?? false;
    final archived = ref.watch(courseArchivedProvider(cid));
    final qa = ref.watch(liveProvider(cid).select((s) => s.qa));
    final list = _order.apply(qa, _sort);
    final asking = !staff && qa.open && !archived;
    return UPage(
      title: Text(l10n.qaTitle),
      actions: [
        if (staff && !archived)
          UMenuButton<String>(
            key: const ValueKey('qa-menu'),
            items: [
              if (qa.open)
                UMenuItem(value: 'off', label: l10n.qaTurnOff, icon: AppIcons.x)
              else
                UMenuItem(value: 'on', label: l10n.qaTitle, icon: AppIcons.messageCircleQuestion),
              UMenuItem(value: 'clear', label: l10n.qaClear, icon: AppIcons.eraser, destructive: true),
            ],
            onSelected: _staffAction,
          ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              // The composer keeps clear of the bottom itself.
              removeBottom: asking,
              child: UHeadBody(
                width: PageWidth.list,
                head: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: Row(
                        children: [
                          // Chips wrap and the count ellipsizes: narrow screens at large text sizes
                          // squeeze instead of overflowing the row.
                          Expanded(
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final s in QaSort.values) ...[
                                  UChip(
                                    key: ValueKey('qa-sort-${s.name}'),
                                    label: s == QaSort.top ? l10n.qaSortTop : l10n.qaSortNewest,
                                    selected: _sort == s,
                                    showCheck: false,
                                    // Choosing a sort (including the current one) takes the order again; votes alone never move a row.
                                    onSelected: (_) => setState(() {
                                      _sort = s;
                                      _order.reset();
                                    }),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Takes its share whole, or the count would end short of the column's edge.
                          Expanded(
                            child: Text(
                              l10n.qaQuestions(list.length),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                              style: theme.textTheme.bodySmall?.copyWith(color: c.muted),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!qa.open)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: Text(
                          l10n.qaClosedNote,
                          key: const ValueKey('qa-closed'),
                          style: theme.textTheme.bodyMedium?.copyWith(color: c.brick),
                        ),
                      ),
                  ],
                ),
                slivers: [
                  list.isEmpty
                      ? UFillSliver(
                          child: Center(child: Text(l10n.qaEmpty, key: const ValueKey('qa-empty'))),
                        )
                      : SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          sliver: SliverList.separated(
                            itemCount: list.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 8),
                            itemBuilder: (context, i) {
                              final q = list[i];
                              return QaQuestionTile(
                                key: ValueKey('qa-${q.id}'),
                                question: q,
                                staff: staff,
                                canAct: qa.open && !archived,
                                canModerate: !archived,
                                busy: _busy.contains(q.id),
                                onVote: () => _on(q, () => _repo.vote(cid, q.id, up: !q.voted)),
                                onWithdraw: () => _on(q, () async {
                                  await _repo.withdraw(cid, q.id);
                                  return null;
                                }),
                                onModerate: (answered, pinned, hidden) =>
                                    _on(q, () => _repo.moderate(cid, q.id, answered: answered, pinned: pinned, hidden: hidden)),
                                onReport: () => showReportDialog(context, kind: ReportKind.question, targetId: q.id, courseId: cid),
                              );
                            },
                          ),
                        ),
                ],
              ),
            ),
          ),
          if (asking) UKeepClear(child: _composer(l10n, c, theme)),
        ],
      ),
    );
  }

  Widget _composer(AppLocalizations l10n, AppColors c, ThemeData theme) => DecoratedBox(
    decoration: BoxDecoration(
      color: c.card,
      border: Border(
        top: BorderSide(color: c.line, width: context.ui.lineWidth),
      ),
    ),
    child: SafeArea(
      top: false,
      child: PageColumn(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: UTextField(
                      key: const ValueKey('qa-input'),
                      controller: _text,
                      hint: l10n.qaAskHint,
                      maxLength: qaMaxChars,
                      maxLines: 4,
                      minLines: 1,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _ask(),
                    ),
                  ),
                  const SizedBox(width: 4),
                  UIconButton(key: const ValueKey('qa-send'), tooltip: l10n.qaSend, icon: AppIcons.send, onPressed: _sending ? null : _ask),
                ],
              ),
              Text(l10n.qaAnonymousNote, style: theme.textTheme.bodyMedium?.copyWith(color: c.muted)),
            ],
          ),
        ),
      ),
    ),
  );
}

/// One question: text, badges, the upvote button (students) or the moderation menu (staff).
class QaQuestionTile extends StatelessWidget {
  const QaQuestionTile({
    super.key,
    required this.question,
    required this.staff,
    required this.canAct,
    required this.canModerate,
    required this.busy,
    required this.onVote,
    required this.onWithdraw,
    required this.onModerate,
    this.onReport,
  });

  final QaQuestion question;
  final bool staff;

  /// The wall is on and the course is active: students may upvote.
  final bool canAct;
  final bool canModerate;
  final bool busy;
  final VoidCallback onVote;
  final VoidCallback onWithdraw;
  final void Function(bool? answered, bool? pinned, bool? hidden) onModerate;

  /// A student reports a classmate's question (SDD §22.63).
  final VoidCallback? onReport;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final theme = Theme.of(context);
    final q = question;
    final badges = [
      if (q.pinned) (AppIcons.pin, l10n.qaPinned, c.brick),
      if (q.answered) (AppIcons.check, l10n.qaAnswered, c.success),
      if (q.hidden) (AppIcons.eyeOff, l10n.qaHidden, c.muted),
      if (q.mine) (AppIcons.user, l10n.qaMine, c.info),
    ];
    // Answered and hidden questions recede through the muted ink, not through opacity: fading the whole
    // tile would take its text and badges below a readable contrast.
    final dimmed = q.hidden || q.answered;
    final voteTone = dimmed ? c.muted : (q.voted ? c.brick : c.inkSoft);
    return UCard(
      padding: const EdgeInsets.fromLTRB(12, 0, 4, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Upvotes: a button for others' questions, a plain count otherwise.
          SizedBox(
            width: 52,
            child: UTappable(
              key: ValueKey('qa-vote-${q.id}'),
              selected: q.voted,
              semanticLabel: l10n.qaUpvote(q.votes),
              onTap: !staff && !q.mine && canAct && !busy ? onVote : null,
              builder: (context, _) => Column(
                children: [
                  const SizedBox(height: 12),
                  Icon(AppIcons.thumbsUp, size: 20, color: voteTone),
                  Text(
                    '${q.votes}',
                    key: ValueKey('qa-votes-${q.id}'),
                    style: theme.textTheme.titleSmall?.copyWith(color: voteTone, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 12),
                Text(q.text, style: theme.textTheme.bodyLarge?.copyWith(color: dimmed ? c.muted : null)),
                // Reserved height: the badge line keeps its space before any badge appears, so pinning,
                // answering or hiding a question does not push the questions below it.
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: MediaQuery.textScalerOf(context).scale(15)),
                  child: badges.isEmpty
                      ? const SizedBox.shrink()
                      : Wrap(
                          spacing: 10,
                          children: [
                            for (final (icon, label, tone) in badges)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(icon, size: 14, color: tone),
                                  const SizedBox(width: 3),
                                  Text(label, style: theme.textTheme.labelSmall?.copyWith(color: tone)),
                                ],
                              ),
                          ],
                        ),
                ),
              ],
            ),
          ),
          if (staff && canModerate)
            UMenuButton<String>(
              key: ValueKey('qa-mod-${q.id}'),
              items: [
                UMenuItem(value: 'answered', label: q.answered ? l10n.qaUnmarkAnswered : l10n.qaMarkAnswered, icon: AppIcons.check),
                UMenuItem(value: 'pinned', label: q.pinned ? l10n.qaUnpin : l10n.qaPin, icon: q.pinned ? AppIcons.pinOff : AppIcons.pin),
                UMenuItem(value: 'hidden', label: q.hidden ? l10n.qaUnhide : l10n.qaHide, icon: q.hidden ? AppIcons.eye : AppIcons.eyeOff),
              ],
              onSelected: (v) => busy
                  ? null
                  : onModerate(v == 'answered' ? !q.answered : null, v == 'pinned' ? !q.pinned : null, v == 'hidden' ? !q.hidden : null),
            )
          else if (!staff && q.mine && canModerate)
            UIconButton(
              key: ValueKey('qa-withdraw-${q.id}'),
              tooltip: l10n.qaWithdraw,
              icon: AppIcons.trash2,
              color: c.muted,
              onPressed: busy ? null : onWithdraw,
            )
          else if (!staff && !q.mine && onReport != null)
            UIconButton(
              key: ValueKey('qa-report-${q.id}'),
              tooltip: l10n.safetyReportQuestion,
              icon: AppIcons.flag,
              color: c.muted,
              onPressed: onReport,
            ),
        ],
      ),
    );
  }
}

// ── projector ────────────────────────────────────────

/// T-INT-06 projector: the top visible questions in large type, with their upvotes; never who asked.
class QaProjectorPage extends ConsumerStatefulWidget {
  const QaProjectorPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<QaProjectorPage> createState() => _QaProjectorPageState();
}

class _QaProjectorPageState extends ConsumerState<QaProjectorPage> {
  LiveController? _live;
  final _scroll = ScrollController();
  final _order = _FrozenQaOrder();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final live = ref.read(liveProvider(widget.courseId).notifier);
      _live = live;
      live.enterProjector();
    });
  }

  @override
  void dispose() {
    _live?.leaveProjector();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final qa = ref.watch(liveProvider(widget.courseId).select((s) => s.qa));
    final list = _order.apply(qa, QaSort.top).where((q) => !q.hidden).toList();
    return ProjectorMode(
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final c = context.appColors;
          return ProjectorShell(
            courseId: widget.courseId,
            pager: _scroll,
            trailing: Text(
              qa.open ? l10n.qaQuestions(list.length) : l10n.actStatusClosed,
              key: const ValueKey('projector-qa-count'),
              style: theme.textTheme.titleLarge?.copyWith(color: qa.open ? c.muted : c.brick),
            ),
            empty: list.isEmpty ? ProjectorEmpty(text: l10n.qaEmpty, icon: AppIcons.messageCircleQuestion) : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 16),
                Semantics(
                  header: true,
                  child: Text(l10n.qaTitle, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 24),
                Expanded(
                  child: ListView.separated(
                    controller: _scroll,
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const RuleDivider(height: 32),
                    itemBuilder: (context, i) {
                      final q = list[i];
                      return Row(
                        key: ValueKey('projector-qa-${q.id}'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Three digits are wider than the column: it grows instead of overflowing.
                          ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 96),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(q.pinned ? AppIcons.pin : AppIcons.thumbsUp, size: 28, color: c.brick),
                                const SizedBox(width: 8),
                                Text(
                                  '${q.votes}',
                                  style: theme.textTheme.headlineSmall?.numerals.copyWith(
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                                const SizedBox(width: 12),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Text(
                              q.text,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                height: 1.35,
                                color: q.answered ? c.muted : null,
                                decoration: q.answered ? TextDecoration.lineThrough : null,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
