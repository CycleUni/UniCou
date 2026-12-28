import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../exam/exam_models.dart';
import 'answer_clusters.dart';
import 'cluster_page.dart';

/// P2-14 cluster grading (SDD §22.54.2): the answers to one open item, grouped, inside the grading page. A group score is
/// only typed into the members' score fields (a draft): nothing reaches the server until the teacher presses the
/// page's own save, every field stays editable, and each fill can be undone.
///
/// A fill leaves alone: answers already graded by hand, answers the answer key accepted, and fields the teacher
/// typed in themselves ([typed]).
class ClusterGrading extends ConsumerStatefulWidget {
  const ClusterGrading({
    super.key,
    required this.boardKey,
    required this.rows,
    required this.points,
    required this.scores,
    required this.typed,
    required this.enabled,
    required this.row,
    required this.onDraft,
  });

  /// Where the grouping is remembered while the app runs.
  final String boardKey;
  final List<GradeEntry> rows;
  final double? points;

  /// The grading page's score fields, by response id.
  final Map<String, TextEditingController> scores;
  final Set<String> typed;
  final bool enabled;

  /// The grading page's card of one answer, with its own score field.
  final Widget Function(GradeEntry) row;

  /// Score fields were filled or restored.
  final VoidCallback onDraft;

  @override
  ConsumerState<ClusterGrading> createState() => _ClusterGradingState();
}

class _ClusterGradingState extends ConsumerState<ClusterGrading> {
  late final ClusterBoard _board;

  /// The text of every field a fill changed, newest last.
  final List<Map<String, String>> _undo = [];

  /// The score typed for each group.
  final Map<int, TextEditingController> _group = {};
  final Set<int> _open = {};
  String? _notice;

  @override
  void initState() {
    super.initState();
    final docs = [
      for (final r in widget.rows)
        if (r.answer.text != null) ClusterDoc(r.responseId, r.answer.text!),
    ];
    final boards = ref.read(clusterBoardsProvider);
    final known = boards[widget.boardKey];
    if (known == null) {
      boards[widget.boardKey] = _board = ClusterBoard.build(docs);
    } else {
      _board = known..sync(docs);
    }
  }

  @override
  void dispose() {
    for (final c in _group.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _field(int key) => _group.putIfAbsent(key, TextEditingController.new);

  bool _keeps(GradeEntry r) => (r.graded && (r.manual || (r.score ?? 0) > 0)) || widget.typed.contains(r.responseId);

  Future<void> _fill(ClusterGroup g) async {
    final l10n = AppLocalizations.of(context);
    final parsed = parseScore(_field(g.key).text, max: widget.points);
    if (parsed.value == null || parsed.error != null) return;
    if (_board.isMixed(g)) {
      final ok = await confirm(context, title: l10n.clusterGradeFill, message: l10n.clusterGradeMixedConfirm);
      if (!ok || !mounted) return;
    }
    final ids = g.ids.toSet();
    final before = <String, String>{};
    var kept = 0;
    for (final r in widget.rows) {
      if (!ids.contains(r.responseId)) continue;
      final field = widget.scores[r.responseId];
      if (field == null) continue;
      if (_keeps(r)) {
        kept++;
        continue;
      }
      before[r.responseId] = field.text;
      field.text = formatScore(parsed.value);
    }
    if (before.isNotEmpty) _undo.add(before);
    setState(() => _notice = l10n.clusterGradeFilled(before.length, kept));
    widget.onDraft();
  }

  void _revert() {
    final last = _undo.removeLast();
    for (final e in last.entries) {
      widget.scores[e.key]?.text = e.value;
    }
    setState(() => _notice = null);
    widget.onDraft();
  }

  Widget _members(AppLocalizations l10n, Iterable<String> ids, int? from) {
    final byId = {for (final r in widget.rows) r.responseId: r};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final id in ids)
          if (byId[id] != null) ...[
            widget.row(byId[id]!),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: UMenuButton<int>(
                key: ValueKey('cluster-move-$id'),
                tooltip: l10n.clusterMove,
                items: [
                  for (var i = 0; i < _board.groups.length; i++)
                    if (_board.groups[i].key != from)
                      UMenuItem(value: _board.groups[i].key, label: l10n.clusterMoveTo(l10n.clusterGroupNo(i + 1))),
                  UMenuItem(value: -1, label: l10n.clusterMoveNew),
                  if (from != null) UMenuItem(value: -2, label: l10n.clusterMovePool),
                ],
                onSelected: (to) => setState(() => to == -1 ? _board.split(id) : _board.move(id, to == -2 ? null : to)),
              ),
            ),
          ],
      ],
    );
  }

  Widget _card(BuildContext context, int index) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final g = _board.groups[index];
    final open = _open.contains(g.key);
    final field = _field(g.key);
    final parsed = parseScore(field.text, max: widget.points);
    return UObjectCard(
      key: ValueKey('cluster-group-${g.key}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('${l10n.clusterGroupNo(index + 1)} · ${l10n.clusterCount(g.size)}', style: theme.textTheme.labelLarge)),
              if (_board.groups.length > 1)
                UMenuButton<int>(
                  key: ValueKey('cluster-merge-${g.key}'),
                  tooltip: l10n.clusterMerge,
                  items: [
                    for (var i = 0; i < _board.groups.length; i++)
                      if (i != index) UMenuItem(value: _board.groups[i].key, label: l10n.clusterMergeInto(l10n.clusterGroupNo(i + 1))),
                  ],
                  onSelected: (into) => setState(() => _board.merge(g.key, into)),
                ),
            ],
          ),
          Text(_board.representative(g).text, style: theme.textTheme.bodyLarge),
          if (_board.isMixed(g))
            Text(
              l10n.clusterMixed,
              key: ValueKey('cluster-mixed-${g.key}'),
              style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.warning),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 140,
                child: UTextField(
                  key: ValueKey('cluster-score-${g.key}'),
                  controller: field,
                  enabled: widget.enabled,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  dense: true,
                  label: l10n.clusterGradeScore,
                  suffixText: '/ ${formatScore(widget.points)}',
                  error: parsed.error == null ? null : ErrorCodeMapper.field(l10n, parsed.error!),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              UButton.secondary(
                key: ValueKey('cluster-fill-${g.key}'),
                compact: true,
                onPressed: !widget.enabled || parsed.value == null || parsed.error != null ? null : () => _fill(g),
                label: Text(l10n.clusterGradeFill),
              ),
              UButton.quiet(
                key: ValueKey('cluster-expand-${g.key}'),
                compact: true,
                onPressed: () => setState(() => open ? _open.remove(g.key) : _open.add(g.key)),
                label: Text(open ? l10n.clusterHideAnswers : l10n.clusterShowAnswers),
              ),
            ],
          ),
          if (open) _members(l10n, g.ids, g.key),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('cluster-grading'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.clusterGradeNote, style: theme.textTheme.bodyMedium),
        UHelpText(l10n.clusterRuleNote, style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.muted)),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: _notice == null ? const SizedBox.shrink() : Text(_notice!, key: const ValueKey('cluster-grade-notice'))),
            UButton.quiet(
              key: const ValueKey('cluster-undo'),
              compact: true,
              onPressed: !widget.enabled || _undo.isEmpty ? null : _revert,
              label: Text(l10n.clusterGradeUndo),
            ),
          ],
        ),
        for (var i = 0; i < _board.groups.length; i++) _card(context, i),
        if (_board.loose.isNotEmpty) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(l10n.clusterPool(_board.loose.length, (_board.looseRatio * 100).round()), style: theme.textTheme.titleSmall),
              ),
              if (_board.groups.isNotEmpty)
                UButton.quiet(
                  key: const ValueKey('cluster-assign'),
                  onPressed: () => setState(_board.assignLoose),
                  label: Text(l10n.clusterAssign),
                ),
            ],
          ),
          _members(l10n, _board.loose, null),
        ],
        // Answers without text (an empty hand-in) are graded here too.
        for (final r in widget.rows)
          if (r.answer.text == null || r.answer.text!.trim().isEmpty) widget.row(r),
      ],
    );
  }
}
