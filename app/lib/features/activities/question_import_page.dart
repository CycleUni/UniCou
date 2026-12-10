import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/platform/file_saver.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/math/math_text.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import 'activity_labels.dart';
import 'quality_hints.dart';
import 'question_import.dart';
import 'question_quality.dart';

enum _Step { pick, preview, done }

/// Most questions per file (POLICY.QUESTION_IMPORT_MAX_ROWS).
const questionImportMaxRows = 200;

/// T-QST-14 wizard (`/courses/{cid}/activities/import`): download a template, choose an .xlsx / .csv →
/// server preview, every row checked with its reasons → import as draft or ready (all rows or none).
/// Pops `true` when something was imported so the question bank reloads.
class QuestionImportPage extends ConsumerStatefulWidget {
  const QuestionImportPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<QuestionImportPage> createState() => _QuestionImportPageState();
}

class _QuestionImportPageState extends ConsumerState<QuestionImportPage> {
  _Step _step = _Step.pick;
  bool _busy = false;
  Object? _error;
  PickedSheet? _file;
  QuestionImportPreview? _preview;
  QuestionImportResult? _result;
  String _status = 'ready';

  /// Idempotency-Key per status for the file picked (SDD §22.27): a new file starts afresh.
  Map<String, String> _commitKeys = {};

  QuestionImportRepository get _repo => ref.read(questionImportRepositoryProvider);

  Future<void> _guard(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _template(String format) => _guard(() async {
    final lang = Localizations.localeOf(context).languageCode == 'en' ? 'en' : 'zh';
    // Read now: the page may be left while the file is on its way.
    final save = ref.read(fileSaverProvider);
    final bytes = await _repo.template(widget.courseId, format: format, lang: lang);
    final name = lang == 'en' ? 'question-import-template-en.$format' : 'question-import-template.$format';
    await save(name, bytes, format == 'xlsx' ? xlsxMime : 'text/csv');
  });

  Future<void> _pick() => _guard(() async {
    final file = await ref.read(questionFilePickerProvider)();
    if (file == null) return;
    final preview = await _repo.preview(widget.courseId, file);
    if (!mounted) return;
    setState(() {
      _file = file;
      _commitKeys = {};
      _preview = preview;
      _step = _Step.preview;
    });
  });

  Future<void> _commit() => _guard(() async {
    final key = _commitKeys[_status] ??= const Uuid().v7();
    final result = await _repo.commit(widget.courseId, _file!, status: _status, idempotencyKey: key);
    if (!mounted) return;
    setState(() {
      _result = result;
      _step = _Step.done;
    });
  });

  void _restart() => setState(() {
    _step = _Step.pick;
    _preview = null;
    _file = null;
    _commitKeys = {};
    _error = null;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UPage(
      leading: UBackButton(onPressed: () => context.pop(_step == _Step.done)),
      title: Text(l10n.qimpTitle),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: switch (_step) {
            _Step.pick => _pickStep(l10n),
            _Step.preview => _previewStep(l10n, _preview!),
            _Step.done => _doneStep(l10n, _result!),
          },
        ),
      ),
    );
  }

  Widget _pickStep(AppLocalizations l10n) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(l10n.qimpIntro, key: const ValueKey('qimp-intro')),
        const SizedBox(height: 8),
        Text(l10n.qimpLimits(questionImportMaxRows), style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        Text(l10n.qimpFormats, key: const ValueKey('qimp-formats'), style: theme.textTheme.bodySmall),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            UButton.secondary(
              key: const ValueKey('qimp-template-xlsx'),
              onPressed: _busy ? null : () => _template('xlsx'),
              icon: AppIcons.download,
              label: Text(l10n.qimpTemplateXlsx),
            ),
            UButton.quiet(
              key: const ValueKey('qimp-template-csv'),
              onPressed: _busy ? null : () => _template('csv'),
              icon: AppIcons.download,
              label: Text(l10n.qimpTemplateCsv),
            ),
          ],
        ),
        const SizedBox(height: 16),
        ErrorBanner(error: _error),
        const SizedBox(height: 16),
        Align(
          child: _busy
              ? Column(children: [const USpinner(), const SizedBox(height: 8), Text(l10n.qimpParsing)])
              : UButton(key: const ValueKey('qimp-pick'), onPressed: _pick, icon: AppIcons.fileUp, label: Text(l10n.qimpPick)),
        ),
      ],
    );
  }

  String _fieldLabel(AppLocalizations l10n, String field) => switch (field) {
    'type' => l10n.qimpFieldType,
    'prompt' => l10n.qimpFieldPrompt,
    'options' => l10n.qimpFieldOptions,
    'correct' => l10n.qimpFieldCorrect,
    'other' => l10n.qimpFieldOther,
    'folder' => l10n.qimpFieldFolder,
    'tags' => l10n.qimpFieldTags,
    'misconception' => l10n.qimpFieldMisconception,
    _ => field,
  };

  /// The same two rules as the editor (SDD §22.41.2). Heads-ups only: they never stop the import.
  List<QualityWarning> _warnings(ImportedQuestion q) =>
      checkOptions([for (final o in q.options) (label: o.label, correct: o.isCorrect, hasImage: false)]);

  Widget _rowTile(AppLocalizations l10n, ImportedQuestion q) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // The letter and the option text, so a key typed as numbers that were meant as option texts shows up here.
    final key = [
      for (var i = 0; i < q.options.length; i++)
        if (q.options[i].isCorrect) '${optionLetter(i)}（${q.options[i].label}）',
    ];
    final misconceptions = [
      for (var i = 0; i < q.options.length; i++)
        if (q.options[i].misconception != null) '${optionLetter(i)}（${q.options[i].misconception}）',
    ];
    final details = [
      if (q.type != null) actTypeLabel(l10n, q.type!),
      if (q.options.isNotEmpty) q.options.map((o) => o.label).join(' / '),
      if (key.isNotEmpty) l10n.qimpKey(key.join(', ')),
      if (q.allowOther) l10n.actAllowOther,
      if (q.folder != null) q.folder!,
      if (q.tags.isNotEmpty) q.tags.map((t) => '#$t').join(' '),
      if (misconceptions.isNotEmpty) l10n.qimpMisconceptions(misconceptions.join(', ')),
    ].join(' · ');
    final warnings = _warnings(q);
    final row = URow(
      key: ValueKey('qimp-row-${q.row}'),
      threeLine: q.isError || warnings.isNotEmpty,
      leading: Text(l10n.qimpRow(q.row), style: theme.textTheme.labelLarge),
      title: MathText(q.prompt.isEmpty ? '–' : q.prompt, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (details.isNotEmpty) Text(details),
          if (warnings.isNotEmpty) QualityHints(key: ValueKey('qimp-warnings-${q.row}'), warnings: warnings),
          for (final e in q.errors)
            Text(
              '${_fieldLabel(l10n, e.field)}：${ErrorCodeMapper.field(l10n, e.message)}',
              key: ValueKey('qimp-error-${q.row}-${e.field}'),
              style: TextStyle(color: scheme.error),
            ),
        ],
      ),
    );
    return q.isError ? ColoredBox(color: scheme.errorContainer.withValues(alpha: 0.5), child: row) : row;
  }

  Widget _previewStep(AppLocalizations l10n, QuestionImportPreview p) {
    final theme = Theme.of(context);
    final warned = {
      for (final q in p.rows)
        if (_warnings(q).isNotEmpty) q.row,
    };
    // Errors first, then rows worth a second look, then the rest; each in file order.
    int rank(ImportedQuestion q) => q.isError ? 0 : (warned.contains(q.row) ? 1 : 2);
    final rows = [...p.rows]..sort((a, b) => rank(a) == rank(b) ? a.row - b.row : rank(a) - rank(b));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_file != null) Text(_file!.name, style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Wrap(
                key: const ValueKey('qimp-summary'),
                spacing: 8,
                runSpacing: 8,
                children: [
                  PaperTag(l10n.qimpTotal(p.total)),
                  PaperTag(l10n.qimpValid(p.validCount)),
                  PaperTag(l10n.qimpErrors(p.errorCount), variant: p.errorCount > 0 ? PaperTagVariant.brick : PaperTagVariant.normal),
                  if (warned.isNotEmpty) PaperTag(l10n.qimpWarned(warned.length), key: const ValueKey('qimp-warned')),
                ],
              ),
              if (p.newFolders.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(l10n.qimpNewFolders(p.newFolders.join('、')), key: const ValueKey('qimp-new-folders')),
              ],
              if (p.errorCount > 0) ...[
                const SizedBox(height: 8),
                Text(
                  l10n.qimpFixErrors,
                  key: const ValueKey('qimp-fix-errors'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(itemCount: rows.length, itemBuilder: (context, i) => _rowTile(l10n, rows[i])),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ErrorBanner(error: _error),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (p.errorCount == 0)
                    SizedBox(
                      width: 240,
                      child: USelect<String>(
                        key: const ValueKey('qimp-status'),
                        dense: true,
                        label: l10n.qimpSaveAs,
                        value: _status,
                        options: [USelectOption('ready', l10n.qimpStatusReady), USelectOption('draft', l10n.qimpStatusDraft)],
                        onChanged: _busy ? null : (v) => setState(() => _status = v),
                      ),
                    ),
                  UButton.quiet(
                    key: const ValueKey('qimp-choose-another'),
                    onPressed: _busy ? null : _restart,
                    label: Text(l10n.importChooseAnother),
                  ),
                  SubmitButton(
                    key: const ValueKey('qimp-commit'),
                    label: l10n.qimpConfirm(p.validCount),
                    busy: _busy,
                    onPressed: p.errorCount > 0 || p.validCount == 0 ? null : _commit,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _doneStep(AppLocalizations l10n, QuestionImportResult r) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      const Icon(AppIcons.circleCheck, size: 48),
      const SizedBox(height: 12),
      Text(l10n.qimpDone(r.created), key: const ValueKey('qimp-done'), textAlign: TextAlign.center),
      if (r.foldersCreated > 0) Text(l10n.qimpDoneFolders(r.foldersCreated), textAlign: TextAlign.center),
      const SizedBox(height: 16),
      Align(
        child: UButton(key: const ValueKey('qimp-back'), onPressed: () => context.pop(true), label: Text(l10n.qimpBack)),
      ),
    ],
  );
}
