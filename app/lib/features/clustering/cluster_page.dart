import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/action_bar.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/page_column.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/activity_page_nav.dart';
import '../live/other_texts.dart';
import 'answer_clusters.dart';
import 'cluster_poll.dart';
import 'cluster_wall.dart';
import 'reasons_repository.dart';

/// The teacher's boards of this app run, so their rearranging survives leaving the page and coming back. Kept in
/// memory only, and dropped when another account signs in.
final clusterBoardsProvider = Provider<Map<String, ClusterBoard>>((ref) {
  ref.watch(authStateProvider.select((s) => s is SignedIn ? s.userId : null));
  return {};
});

/// P1-15 clustering workspace (`/courses/{cid}/activities/{aid}/clusters?item=`, staff; SDD §22.54): the open answers of one
/// question grouped on this device. Never shows who wrote what, also when the activity is not anonymous.
///
/// Answers are read when the page opens and when the teacher presses refresh, never on every live update.
class ClusterPage extends ConsumerStatefulWidget {
  const ClusterPage({super.key, required this.courseId, required this.activityId, this.itemId, this.reasons = false});
  final String courseId;
  final String activityId;

  /// The item of a set or exam; the first open question when absent.
  final String? itemId;

  /// Group the one-line reasons of a choice question instead (SDD §22.54.3). They arrive without anything that
  /// says who wrote them; each may name the options its author picked.
  final bool reasons;

  @override
  ConsumerState<ClusterPage> createState() => _ClusterPageState();
}

class _ClusterPageState extends ConsumerState<ClusterPage> {
  Activity? _activity;
  ActivityItem? _item;
  ClusterBoard? _board;
  Object? _loadError;
  Object? _refreshError;
  bool _loading = false;
  final _keyword = TextEditingController();

  /// Groups whose members are listed.
  final Set<int> _open = {};

  /// Reasons: the option letters next to each, by doc id.
  Map<String, String> _tags = const {};

  String get _boardKey => '${widget.activityId}/${_item?.id}${widget.reasons ? '/reasons' : ''}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _keyword.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _loadError = null;
      _refreshError = null;
    });
    final repo = ref.read(activitiesRepositoryProvider);
    try {
      final a = await repo.get(widget.activityId);
      final items = a.isMultiItem ? a.items : [?a.item];
      final open = [
        for (final i in items)
          if (!i.isChoice && !i.isImage) i,
      ];
      final item = widget.reasons ? items.firstOrNull : open.where((i) => i.id == widget.itemId).firstOrNull ?? open.firstOrNull;
      var docs = const <ClusterDoc>[];
      final tags = <String, String>{};
      if (item != null && widget.reasons) {
        final report = await ref.read(reasonsRepositoryProvider).report(widget.activityId);
        final seen = <String, int>{};
        docs = [
          for (final r in report.reasons)
            () {
              final letters = [
                for (var i = 0; i < item.options.length; i++)
                  if (r.optionIds?.contains(item.options[i].id) ?? false) optionLetter(i),
              ].join();
              final base = '$letters:${r.text}';
              final id = '$base#${seen[base] = (seen[base] ?? 0) + 1}';
              if (letters.isNotEmpty) tags[id] = letters;
              return ClusterDoc(id, r.text);
            }(),
        ];
      } else if (item != null) {
        final rows = await loadItemResponses(repo, widget.activityId, a.isMultiItem ? item.id : null);
        docs = [
          for (final r in rows)
            if (r.answer.text != null) ClusterDoc(r.id, r.answer.text!),
        ];
      }
      if (!mounted) return;
      setState(() {
        _activity = a;
        _item = item;
        _tags = tags;
        if (item != null) {
          final boards = ref.read(clusterBoardsProvider);
          final board = boards[_boardKey];
          if (board == null) {
            boards[_boardKey] = _board = ClusterBoard.build(docs);
          } else {
            _board = board..sync(docs);
          }
        }
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _activity == null ? _loadError = e : _refreshError = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _change(VoidCallback f) => setState(f);

  Future<void> _regroup() async {
    final board = _board!;
    if (board.edited) {
      final l10n = AppLocalizations.of(context);
      if (!await confirm(context, title: l10n.clusterRegroup, message: l10n.clusterRegroupConfirm)) return;
    }
    if (mounted) _change(board.regroup);
  }

  Future<void> _addKeyword() async {
    final word = _keyword.text.trim();
    final board = _board!;
    if (word.isEmpty || board.keywords.contains(word)) return;
    board.keywords = [...board.keywords, word];
    _keyword.clear();
    await _regroup();
    if (mounted) setState(() {});
  }

  String _groupName(AppLocalizations l10n, ClusterBoard board, ClusterGroup g) {
    if (g.keyword != null) return l10n.clusterKeywordGroup(g.keyword!);
    final text = board.representative(g).text.replaceAll('\n', ' ');
    final runes = text.runes.toList();
    return runes.length <= 18 ? text : '${String.fromCharCodes(runes.take(18))}…';
  }

  /// Where an answer in [from] (null = the pool) may go.
  List<UMenuItem<int>> _targets(AppLocalizations l10n, ClusterBoard board, int? from) => [
    for (final g in board.groups)
      if (g.key != from) UMenuItem(value: g.key, label: l10n.clusterMoveTo(_groupName(l10n, board, g))),
    UMenuItem(value: _newGroup, label: l10n.clusterMoveNew),
    if (from != null) UMenuItem(value: _pool, label: l10n.clusterMovePool),
  ];

  static const _newGroup = -1;
  static const _pool = -2;

  /// Inside a group card the answers stay grouped rows; in the pool each answer is its own object.
  Widget _answerRow(AppLocalizations l10n, ClusterBoard board, String id, int? from) {
    final trailing = UMenuButton<int>(
      key: ValueKey('cluster-move-$id'),
      tooltip: l10n.clusterMove,
      items: _targets(l10n, board, from),
      onSelected: (to) => _change(() => to == _newGroup ? board.split(id) : board.move(id, to == _pool ? null : to)),
    );
    if (from == null) {
      return UObjectRow(
        key: ValueKey('cluster-answer-$id'),
        title: Text(board.doc(id).text),
        subtitle: _tags[id] == null ? null : Text(l10n.reasonChose(_tags[id]!)),
        trailing: trailing,
      );
    }
    return URow(
      key: ValueKey('cluster-answer-$id'),
      dense: true,
      padding: EdgeInsets.zero,
      title: Text(board.doc(id).text),
      subtitle: _tags[id] == null ? null : Text(l10n.reasonChose(_tags[id]!)),
      trailing: trailing,
    );
  }

  /// "A × 3　B × 1": which options the reasons of a group came with.
  String _tagCounts(ClusterGroup g) {
    final n = <String, int>{};
    for (final id in g.ids) {
      final t = _tags[id];
      if (t != null) n[t] = (n[t] ?? 0) + 1;
    }
    return [for (final t in n.keys.toList()..sort()) '$t × ${n[t]}'].join('　');
  }

  Widget _groupCard(BuildContext context, ClusterBoard board, ClusterGroup g) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final open = _open.contains(g.key);
    final terms = board.terms(g);
    final head = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The buttons start at the card's edge, level with this first line.
              const SizedBox(height: 12),
              Text(
                [l10n.clusterCount(g.size), if (g.keyword != null) l10n.clusterKeywordGroup(g.keyword!)].join(' · '),
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              Text(board.representative(g).text, key: ValueKey('cluster-rep-${g.key}'), style: theme.textTheme.titleMedium),
              if (terms.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    [for (final t in terms) '${t.term} ${t.count}'].join('　'),
                    style: theme.textTheme.bodySmall?.copyWith(color: c.muted),
                  ),
                ),
              if (_tagCounts(g).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(_tagCounts(g), key: ValueKey('cluster-tags-${g.key}'), style: theme.textTheme.bodySmall),
                ),
              if (board.isMixed(g))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    l10n.clusterMixed,
                    key: ValueKey('cluster-mixed-${g.key}'),
                    style: theme.textTheme.bodyMedium?.copyWith(color: c.warning),
                  ),
                ),
            ],
          ),
        ),
        UIconButton(
          key: ValueKey('cluster-pin-${g.key}'),
          tooltip: g.pinned ? l10n.clusterUnpin : l10n.clusterPin,
          icon: g.pinned ? AppIcons.pinOff : AppIcons.pin,
          color: g.pinned ? c.accent : null,
          onPressed: () => _change(() => board.togglePin(g.key)),
        ),
        if (board.groups.length > 1)
          UMenuButton<int>(
            key: ValueKey('cluster-merge-${g.key}'),
            tooltip: l10n.clusterMerge,
            items: [
              for (final o in board.groups)
                if (o.key != g.key) UMenuItem(value: o.key, label: l10n.clusterMergeInto(_groupName(l10n, board, o))),
            ],
            onSelected: (into) => _change(() => board.merge(g.key, into)),
          ),
      ],
    );
    return DragTarget<int>(
      onWillAcceptWithDetails: (d) => d.data != g.key,
      onAcceptWithDetails: (d) => _change(() => board.merge(d.data, g.key)),
      builder: (context, candidates, _) => UObjectCard(
        key: ValueKey('cluster-group-${g.key}'),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        selected: candidates.isNotEmpty,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Long press and drop on another group to merge; the menu does the same without dragging. The head is that
            // drag handle, so its text stays out of selection and it shows a grab cursor (the buttons in it keep their
            // own pointer cursor); the answers below remain selectable content.
            LongPressDraggable<int>(
              data: g.key,
              feedback: DefaultTextStyle(
                style: theme.textTheme.bodyMedium!.copyWith(decoration: TextDecoration.none),
                child: UChip(label: _groupName(l10n, board, g), selected: true, showCheck: false),
              ),
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                hitTestBehavior: HitTestBehavior.opaque,
                child: SelectionContainer.disabled(child: head),
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: UButton.quiet(
                key: ValueKey('cluster-expand-${g.key}'),
                compact: true,
                onPressed: () => _change(() => open ? _open.remove(g.key) : _open.add(g.key)),
                label: Text(open ? l10n.clusterHideAnswers : l10n.clusterShowAnswers),
              ),
            ),
            if (open)
              for (final id in g.ids) _answerRow(l10n, board, id, g.key),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, ClusterBoard board) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final a = _activity!;
    final pinned = [
      for (final g in board.groups)
        if (g.pinned) g,
    ];
    // Others' words go to students only once this question stopped taking answers.
    final answering = a.status == 'open' || a.status == 'closing';
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: PageColumn.wide),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(_item!.prompt, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              l10n.clusterSummary(board.total, board.groups.length, board.loose.length, (board.looseRatio * 100).round()),
              key: const ValueKey('cluster-summary'),
            ),
            Text(l10n.clusterRuleNote, style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.muted)),
            if (board.skipped > 0) Text(l10n.clusterSkipped(board.skipped), style: theme.textTheme.bodyMedium),
            const SizedBox(height: 8),
            ErrorBanner(error: _refreshError),
            ActionBar.of(
              padding: EdgeInsets.zero,
              moreKey: const ValueKey('cluster-more'),
              actions: [
                PageAction(
                  key: const ValueKey('cluster-wall'),
                  icon: AppIcons.presentation,
                  onPressed: pinned.isEmpty
                      ? null
                      : () => showClusterWall(
                          context,
                          courseId: widget.courseId,
                          title: _item!.prompt,
                          entries: [for (final g in pinned) (text: board.representative(g).text, count: g.size)],
                        ),
                  label: l10n.clusterWall,
                ),
                PageAction(
                  key: const ValueKey('cluster-poll'),
                  icon: AppIcons.zap,
                  onPressed: answering || board.groups.length < 2
                      ? null
                      : () => showClusterPoll(
                          context,
                          courseId: widget.courseId,
                          anonymous: a.anonymous,
                          options: [for (final g in (pinned.length >= 2 ? pinned : board.groups.take(4))) board.representative(g).text],
                        ),
                  label: l10n.clusterPoll,
                ),
                PageAction(key: const ValueKey('cluster-regroup'), icon: AppIcons.shuffle, onPressed: _regroup, label: l10n.clusterRegroup),
              ],
            ),
            if (answering) Text(l10n.clusterPollAfterClose, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: UTextField(
                    key: const ValueKey('cluster-keyword'),
                    controller: _keyword,
                    label: l10n.clusterKeywordLabel,
                    maxLength: 20,
                    showCounter: false,
                    onSubmitted: (_) => _addKeyword(),
                  ),
                ),
                UIconButton(
                  key: const ValueKey('cluster-keyword-add'),
                  icon: AppIcons.plus,
                  tooltip: l10n.clusterKeywordAdd,
                  onPressed: _addKeyword,
                ),
              ],
            ),
            if (board.keywords.isNotEmpty)
              Wrap(
                spacing: 8,
                children: [
                  for (final k in board.keywords)
                    UChip(
                      key: ValueKey('cluster-keyword-$k'),
                      label: k,
                      onDeleted: () async {
                        board.keywords = [...board.keywords]..remove(k);
                        await _regroup();
                        if (mounted) setState(() {});
                      },
                    ),
                ],
              ),
            const SizedBox(height: 12),
            for (final g in board.groups) _groupCard(context, board, g),
            if (board.loose.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.clusterPool(board.loose.length, (board.looseRatio * 100).round()),
                      key: const ValueKey('cluster-pool'),
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  if (board.groups.isNotEmpty)
                    UButton.quiet(
                      key: const ValueKey('cluster-assign'),
                      onPressed: () {
                        var moved = 0;
                        _change(() => moved = board.assignLoose());
                        showToast(context, l10n.clusterAssigned(moved));
                      },
                      label: Text(l10n.clusterAssign),
                    ),
                ],
              ),
              for (var i = 0; i < board.loose.length; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                _answerRow(l10n, board, board.loose[i], null),
              ],
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final board = _board;
    final Widget body;
    if (_activity == null) {
      body = _loadError == null ? const ULoading() : ErrorView(error: _loadError!, describe: ErrorCodeMapper.describe, onRetry: _load);
    } else if (board == null || board.total == 0) {
      body = EmptyView(
        key: const ValueKey('cluster-empty'),
        icon: AppIcons.messageCircle,
        message: widget.reasons ? l10n.reasonEmpty : l10n.clusterEmpty,
        action: _item == null ? null : UButton.secondary(onPressed: _loading ? null : _load, label: Text(l10n.clusterRefresh)),
      );
    } else {
      body = _body(context, board);
    }
    return UPage(
      strip: const ActivityPageNav(),
      title: Text(widget.reasons ? l10n.reasonTitle : l10n.clusterTitle),
      actions: [
        if (_item != null && board != null)
          UIconButton(
            key: const ValueKey('cluster-refresh'),
            icon: AppIcons.refreshCw,
            tooltip: l10n.clusterRefresh,
            onPressed: _loading ? null : _load,
          ),
      ],
      body: body,
    );
  }
}
