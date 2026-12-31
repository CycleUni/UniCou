import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/changed_reader.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import '../activities/activity_page_nav.dart';
import '../question_types/hotspot.dart';
import '../question_types/hotspot_editor.dart';
import 'exam_actions.dart';
import 'exam_models.dart';
import 'exam_repository.dart';
import 'score_correction_models.dart';

/// SDD §22.58 score correction (`/courses/{cid}/activities/{aid}/corrections`, staff): pick a question of a closed exam, say
/// what should have counted, see who changes (nothing is written yet), then apply with a reason. Below it, the record
/// of earlier corrections.
class ScoreCorrectionPage extends ConsumerStatefulWidget {
  const ScoreCorrectionPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<ScoreCorrectionPage> createState() => _ScoreCorrectionPageState();
}

String _opLabel(AppLocalizations l10n, String op) => switch (op) {
  'set_key' => l10n.corrOpSetKey,
  'add_accepted' => l10n.corrOpAdd,
  _ => l10n.corrOpFullCredit,
};

/// The corrections a question can take (the server refuses the others).
List<String> correctionOps(ActivityItem item) => [
  if (item.isChoice || item.isHotspot || item.isNumeric || (item.type == 'text' && !item.requireImage)) 'set_key',
  if (item.type == 'single' || item.isHotspot || item.isKeyedText) 'add_accepted',
  'full_credit',
];

class _ScoreCorrectionPageState extends ConsumerState<ScoreCorrectionPage> {
  Activity? _exam;
  List<ScoreCorrection> _history = const [];
  List<ScoreVersion> _versions = const [];
  Object? _loadError;

  String? _itemId;
  String _op = 'full_credit';
  Set<String> _options = {};
  HotspotSpec _hotspot = const HotspotSpec();
  String _toleranceMode = 'abs';
  final _text = TextEditingController();
  final _formula = TextEditingController();
  final _tolerance = TextEditingController();
  final _reason = TextEditingController();

  CorrectionPreview? _preview;

  /// The proposal [_preview] was made for.
  Map<String, Object?>? _change;
  final Set<String> _override = {};

  /// The hand grades [_preview] replaces: what is ticked, again, when a new preview fails.
  Set<String> _previewed = {};
  bool _acknowledged = false;
  bool _busy = false;
  Object? _error;

  /// One key per request: a retry of the same one cannot apply twice, an edited one is a new request.
  String _key = '';
  String _keyFor = '';

  /// Another teacher's correction adds to the record below: only the record is read again (at most once per gap). The form and
  /// the preview stay as they are; a preview gone stale is refused by the server (409) as before.
  late final ChangedReader _reader = ChangedReader(_readHistory, active: () => mounted);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _readHistory() async {
    try {
      final record = await _repo.corrections(widget.activityId);
      if (mounted) {
        setState(() {
          _history = record.results;
          _versions = record.versions;
        });
      }
    } on Object {
      // The record on screen stays.
    }
  }

  @override
  void dispose() {
    _reader.dispose();
    _text.dispose();
    _formula.dispose();
    _tolerance.dispose();
    _reason.dispose();
    super.dispose();
  }

  ExamRepository get _repo => ref.read(examRepositoryProvider);

  ActivityItem? get _item => _exam?.items.where((i) => i.id == _itemId).firstOrNull;

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final exam = await ref.read(activitiesRepositoryProvider).get(widget.activityId);
      final record = await _repo.corrections(widget.activityId);
      if (!mounted) return;
      setState(() {
        _exam = exam;
        _history = record.results;
        _versions = record.versions;
      });
      final item = _item ?? exam.items.firstOrNull;
      if (item != null) _pickItem(item);
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  /// The inputs as they were before any edit: the question's current key.
  void _fill(ActivityItem item, String op) {
    final add = op == 'add_accepted';
    _options = add
        ? {}
        : {
            for (final o in item.options)
              if (o.isCorrect == true) o.id!,
          };
    _text.text = add ? '' : item.textKeyAnswers.join('\n');
    final spec = item.hotspot ?? const HotspotSpec();
    _hotspot = add ? HotspotSpec(aspect: spec.aspect, tolerance: spec.tolerance) : spec;
    final tolerance = item.numeric?['tolerance'] as Map?;
    _formula.text = item.numeric?['formula'] as String? ?? '';
    _toleranceMode = tolerance?['mode'] as String? ?? 'abs';
    _tolerance.text = '${tolerance?['value'] ?? 0}';
  }

  void _pickItem(ActivityItem item) => setState(() {
    _itemId = item.id;
    _op = correctionOps(item).first;
    _fill(item, _op);
    _discard();
  });

  /// Any edit makes the preview out of date.
  void _discard() {
    _preview = null;
    _change = null;
    _override.clear();
    _previewed = {};
    _acknowledged = false;
    _error = null;
  }

  void _edit(VoidCallback f) => setState(() {
    f();
    _discard();
  });

  /// The request body's `change`, or null while the inputs say nothing.
  Map<String, Object?>? _proposal(ActivityItem item) {
    if (_op == 'full_credit') return {'op': _op};
    if (item.isChoice) {
      if (_options.isEmpty) return null;
      return {
        'op': _op,
        'option_ids': [
          for (final o in item.options)
            if (_options.contains(o.id)) o.id,
        ],
      };
    }
    if (item.isHotspot) {
      if (_hotspot.regions.isEmpty) return null;
      return {
        'op': _op,
        'hotspot': {
          'tolerance': _hotspot.tolerance,
          'regions': [for (final r in _hotspot.regions) r.toJson()],
        },
      };
    }
    if (item.isNumeric) {
      final value = double.tryParse(_tolerance.text.trim());
      if (_formula.text.trim().isEmpty || value == null) return null;
      return {
        'op': _op,
        'numeric': {
          'formula': _formula.text.trim(),
          'tolerance': {'mode': _toleranceMode, 'value': value},
        },
      };
    }
    final lines = textKeyLines(_text.text);
    return lines.isEmpty ? null : {'op': _op, 'correct_text': lines.join('\n')};
  }

  Future<void> _runPreview() async {
    final item = _item;
    final change = item == null ? null : _proposal(item);
    if (item == null || change == null) {
      setState(() => _error = null);
      showToast(context, AppLocalizations.of(context).corrNeedKey);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final override = _override.toList();
    try {
      final p = await _repo.previewCorrection(widget.activityId, item.id!, change, override);
      if (mounted) {
        setState(() {
          _preview = p;
          _change = change;
          _previewed = override.toSet();
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          // Applying sends what the preview on screen was made for.
          _override
            ..clear()
            ..addAll(_previewed);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    final l10n = AppLocalizations.of(context);
    final item = _item;
    final p = _preview;
    final change = _change;
    if (item == null || p == null || change == null) return;
    final reason = _reason.text.trim();
    final ok = await showUDialog<bool>(
      context: context,
      builder: (context) => UDialog(
        title: Text(l10n.corrConfirmTitle),
        content: Text(l10n.corrConfirmBody(p.count('changed'))),
        actions: [
          UButton.quiet(onPressed: () => Navigator.of(context).pop(false), label: Text(l10n.cancel)),
          UButton(key: const ValueKey('corr-confirm'), onPressed: () => Navigator.of(context).pop(true), label: Text(l10n.corrApply)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final signature = '${item.id}|$change|${_override.toList()..sort()}|$reason';
    if (signature != _keyFor) {
      _keyFor = signature;
      _key = const Uuid().v4();
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _repo.applyCorrection(
        widget.activityId,
        item.id!,
        change: change,
        overrideManual: _override.toList(),
        reason: reason,
        digest: p.digest,
        acknowledgeFrozen: _acknowledged,
        idempotencyKey: _key,
      );
      if (!mounted) return;
      showToast(context, l10n.corrApplied);
      _reason.clear();
      _keyFor = '';
      setState(_discard);
      await _load();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final exam = _exam;
    final item = _item;
    listenChangedScope(ref, widget.courseId, 'exam_grading', _reader, onlyId: widget.activityId);
    return UPage(
      strip: const ActivityPageNav(),
      title: Text(l10n.corrTitle),
      body: _loadError != null
          ? ErrorView(error: _loadError!, describe: ErrorCodeMapper.describe, onRetry: _load)
          : exam == null
          ? const ULoading()
          : PageInsets(
              width: PageWidth.form,
              padding: const EdgeInsets.all(16).clearOfBottom(context),
              builder: (context, padding) => ListView(
                padding: padding,
                children: [
                  UFormColumn(
                    children: [
                      Text(l10n.corrIntro, style: theme.textTheme.bodyMedium),
                      USelect<String>(
                        key: const ValueKey('corr-item'),
                        label: l10n.corrQuestion,
                        value: _itemId,
                        options: [
                          for (var i = 0; i < exam.items.length; i++)
                            USelectOption(
                              exam.items[i].id!,
                              '${l10n.actItemNo(i + 1)} · ${actTypeLabel(l10n, exam.items[i].type)} · ${exam.items[i].prompt}',
                            ),
                        ],
                        onChanged: _busy ? null : (id) => _pickItem(exam.items.firstWhere((i) => i.id == id)),
                      ),
                      if (item != null) ...[
                        USegmented<String>(
                          key: const ValueKey('corr-op'),
                          segments: [for (final op in correctionOps(item)) USegment(value: op, label: _opLabel(l10n, op))],
                          selected: _op,
                          showIcons: false,
                          onChanged: _busy
                              ? null
                              : (op) => _edit(() {
                                  _op = op;
                                  _fill(item, op);
                                }),
                        ),
                        ..._keyInputs(l10n, theme, item),
                        UFormActions(
                          children: [
                            UButton.secondary(
                              key: const ValueKey('corr-preview'),
                              onPressed: _busy ? null : _runPreview,
                              label: Text(l10n.corrPreview),
                            ),
                          ],
                        ),
                      ],
                      if (ErrorBanner.shows(_error)) ErrorBanner(error: _error),
                    ],
                  ),
                  if (_preview != null) ..._previewSection(l10n, theme, _preview!),
                  const SizedBox(height: 24),
                  Text(l10n.corrHistory, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 12),
                  if (_history.isEmpty) Text(l10n.corrHistoryEmpty, key: const ValueKey('corr-history-empty')),
                  for (final c in _history) _historyRow(context, l10n, c),
                  if (_versions.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    Text(l10n.corrVersions, style: theme.textTheme.titleMedium),
                    for (final v in _versions) _versionRow(context, l10n, v),
                  ],
                ],
              ),
            ),
    );
  }

  List<Widget> _keyInputs(AppLocalizations l10n, ThemeData theme, ActivityItem item) {
    if (_op == 'full_credit') return [Text(l10n.corrFullCreditHint, style: theme.textTheme.bodyMedium)];
    final add = _op == 'add_accepted';
    if (item.isChoice) {
      final single = item.type == 'single';
      return [
        Text(add ? l10n.corrAlsoAccept : l10n.corrCorrectOptions, style: theme.textTheme.bodyMedium),
        for (var i = 0; i < item.options.length; i++)
          UCheckRow(
            key: ValueKey('corr-option-$i'),
            title: Text(item.options[i].label),
            subtitle: add && item.options[i].isCorrect == true ? Text(l10n.corrAlreadyCorrect) : null,
            value: _options.contains(item.options[i].id) || (add && item.options[i].isCorrect == true),
            onChanged: _busy || (add && item.options[i].isCorrect == true)
                ? null
                : (v) => _edit(() {
                    // Single choice has one key; "also accept" is where it gets more.
                    if (single && !add) _options.clear();
                    v ? _options.add(item.options[i].id!) : _options.remove(item.options[i].id);
                  }),
          ),
      ];
    }
    if (item.isHotspot) {
      return [HotspotEditor(fileId: item.mediaFileId, spec: _hotspot, enabled: !_busy, onChanged: (s) => _edit(() => _hotspot = s))];
    }
    if (item.isNumeric) {
      return [
        UTextField(
          key: const ValueKey('corr-formula'),
          controller: _formula,
          enabled: !_busy,
          label: l10n.corrFormula,
          onChanged: (_) => _edit(() {}),
        ),
        USegmented<String>(
          key: const ValueKey('corr-tolerance-mode'),
          segments: [
            USegment(value: 'abs', label: l10n.corrToleranceAbs),
            USegment(value: 'rel', label: l10n.corrToleranceRel),
          ],
          selected: _toleranceMode,
          showIcons: false,
          onChanged: _busy ? null : (v) => _edit(() => _toleranceMode = v),
        ),
        UTextField(
          key: const ValueKey('corr-tolerance'),
          controller: _tolerance,
          enabled: !_busy,
          label: l10n.corrTolerance,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => _edit(() {}),
        ),
      ];
    }
    return [
      UTextField(
        key: const ValueKey('corr-text'),
        controller: _text,
        enabled: !_busy,
        label: add ? l10n.corrAlsoAccept : l10n.corrAcceptedAnswers,
        helper: l10n.corrOnePerLine,
        minLines: 2,
        maxLines: 6,
        onChanged: (_) => _edit(() {}),
      ),
    ];
  }

  List<Widget> _previewSection(AppLocalizations l10n, ThemeData theme, CorrectionPreview p) {
    final caution = theme.textTheme.bodyMedium?.copyWith(color: context.appColors.caution);
    final manual = [
      for (final s in p.students)
        if (s.manual != null) s,
    ];
    final changed = [
      for (final s in p.students)
        if (s.totalChanged) s,
    ];
    return [
      const SizedBox(height: 16),
      Text(
        l10n.corrSummary(p.count('papers'), p.count('changed'), p.count('up'), p.count('down')),
        key: const ValueKey('corr-summary'),
        style: theme.textTheme.titleMedium,
      ),
      if (p.count('blank') > 0) Text(l10n.corrBlank(p.count('blank'))),
      if (p.noChange) Text(l10n.corrNoChange, key: const ValueKey('corr-no-change')),
      if (p.pendingWindows > 0) Text(l10n.corrPendingWindows(p.pendingWindows), style: caution),
      Text(p.revealed ? l10n.corrWillNotify : l10n.corrNotRevealed, style: theme.textTheme.bodyMedium),
      Text(l10n.corrExportsStale, style: theme.textTheme.bodyMedium),
      if (manual.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(l10n.corrManualTitle, style: theme.textTheme.titleSmall),
        Text(l10n.corrManualHint, style: theme.textTheme.bodyMedium),
        for (final s in manual)
          UCheckRow(
            key: ValueKey('corr-manual-${s.userId}'),
            title: Text(s.label),
            subtitle: Text(l10n.corrManualRow(formatScore(s.manual!.score ?? 0), formatScore(s.manual!.corrected ?? 0))),
            value: _override.contains(s.manual!.responseId),
            onChanged: _busy
                ? null
                : (v) {
                    v ? _override.add(s.manual!.responseId) : _override.remove(s.manual!.responseId);
                    _runPreview();
                  },
          ),
      ],
      if (changed.isNotEmpty) ...[
        const SizedBox(height: 12),
        for (final s in changed)
          Text(
            l10n.corrStudentRow(s.label, formatScore(s.totalBefore ?? 0), formatScore(s.totalAfter ?? 0)),
            key: ValueKey('corr-student-${s.userId}'),
          ),
      ],
      if (!p.noChange) ...[
        if (p.rosterFrozen) ...[
          const SizedBox(height: 12),
          Text(l10n.corrFrozen, style: caution),
          UCheckRow(
            key: const ValueKey('corr-frozen-ack'),
            title: Text(l10n.corrFrozenAck),
            value: _acknowledged,
            onChanged: _busy ? null : (v) => setState(() => _acknowledged = v),
          ),
        ],
        const SizedBox(height: 16),
        UTextField(
          key: const ValueKey('corr-reason'),
          controller: _reason,
          label: l10n.corrReason,
          helper: l10n.corrReasonHint,
          maxLength: 200,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        UFormActions(
          children: [
            UButton(
              key: const ValueKey('corr-apply'),
              onPressed: _busy || _reason.text.trim().isEmpty || (p.rosterFrozen && !_acknowledged) ? null : _apply,
              label: Text(l10n.corrApply),
            ),
          ],
        ),
      ],
    ];
  }

  Widget _versionRow(BuildContext context, AppLocalizations l10n, ScoreVersion v) => Padding(
    key: ValueKey('score-version-${v.no}'),
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(switch ((v.reason == 'published' ? l10n.corrVersionPublished : l10n.corrVersionCorrected, v.changed)) {
                (final reason, null) => l10n.corrVersionFirst(v.no, reason),
                (final reason, final n?) => l10n.corrVersionLine(v.no, reason, n),
              }),
              Text(
                [
                  MaterialLocalizations.of(context).formatShortDate(v.at),
                  MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(v.at), alwaysUse24HourFormat: true),
                  ?v.actorName,
                ].join(' · '),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.appColors.inkSoft),
              ),
            ],
          ),
        ),
        UIconButton(
          key: ValueKey('score-version-export-${v.no}'),
          icon: AppIcons.download,
          tooltip: l10n.examExportScores,
          onPressed: () => showExamScoresExport(context, ref, courseId: widget.courseId, activityId: widget.activityId, version: v.no),
        ),
      ],
    ),
  );

  Widget _historyRow(BuildContext context, AppLocalizations l10n, ScoreCorrection c) {
    final when = DateTime.fromMillisecondsSinceEpoch(c.createdAt);
    final date = MaterialLocalizations.of(context).formatShortDate(when);
    final time = MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(when), alwaysUse24HourFormat: true);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: UObjectCard(
        child: UExpander(
          key: ValueKey('corr-history-${c.id}'),
          title: Text('${l10n.actItemNo(c.itemNo)} · ${_opLabel(l10n, c.op)}'),
          subtitle: Text(
            [
              '$date $time',
              c.actorName,
              l10n.corrChangedCount(c.changes.where((x) => x.totalChanged).length),
              if (c.rosterFrozen) l10n.corrWhileFrozen,
              l10n.corrReasonShown(c.reason),
            ].join(' · '),
          ),
          children: [
            for (final x in c.changes)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 2),
                child: Text(
                  [
                    l10n.corrStudentRow(x.label, formatScore(x.totalBefore ?? 0), formatScore(x.totalAfter ?? 0)),
                    if (x.replacedManual != null) l10n.corrReplacedManual(formatScore(x.replacedManual!)),
                  ].join(' · '),
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
