import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/platform/file_saver.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/math/math_text.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/file_drop_area.dart';
import '../questions/question_set_models.dart';
import '../questions/question_sets_repository.dart';
import 'activity_editor.dart' show teacherNoteMaxChars;
import 'activity_labels.dart';
import 'quality_hints.dart';
import 'question_import.dart';
import 'question_quality.dart';

enum _Step { pick, preview, done }

/// Most questions per file (POLICY.QUESTION_IMPORT_MAX_ROWS).
const questionImportMaxRows = 200;

/// Largest upload of several files together (POLICY.QTI_IMPORT_BODY_MAX).
const questionBundleMaxBytes = 20 * 1024 * 1024;

/// T-QST-14 wizard (`/courses/{cid}/activities/import`): download a template, choose an .xlsx / .csv or a QTI
/// package → server preview, every row checked with its reasons → import as draft or ready (a spreadsheet: all rows
/// or none; QTI: what cannot be imported is skipped, as the preview says).
/// Pops `true` when something was imported so the question bank reloads.
/// Without a course (`/questions/import`) the file becomes one of the person's own question sets (SDD §22.74).
class QuestionImportPage extends ConsumerStatefulWidget {
  const QuestionImportPage({super.key, this.courseId});
  final String? courseId;

  @override
  ConsumerState<QuestionImportPage> createState() => _QuestionImportPageState();
}

class _QuestionImportPageState extends ConsumerState<QuestionImportPage> {
  _Step _step = _Step.pick;
  bool _busy = false;
  Object? _error;
  String? _pickProblem;
  PickedSheet? _file;
  QuestionImportPreview? _preview;
  QuestionImportResult? _result;
  String _status = 'ready';

  /// Idempotency-Key per status (or set name) for the file picked (SDD §22.27): a new file starts afresh.
  Map<String, String> _commitKeys = {};

  /// Own set: its name (the file's, until changed) and, once imported, its id.
  final _title = TextEditingController();
  bool _titleMissing = false;
  String? _setId;

  bool get _own => widget.courseId == null;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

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

  Future<void> _pick() => _load(ref.read(questionFilePickerProvider));

  Future<void> _load(Future<List<PickedSheet>> Function() read) => _guard(() async {
    final l10n = AppLocalizations.of(context);
    if (_pickProblem != null) setState(() => _pickProblem = null);
    final files = await read();
    if (!mounted || files.isEmpty) return;
    final PickedSheet file;
    if (files.length == 1) {
      file = files.single;
    } else {
      if (files.length > questionImportMaxRows) {
        setState(() => _pickProblem = l10n.qimpTooManyFiles(questionImportMaxRows));
        return;
      }
      final hasNonSheet = files.any((f) {
        final ext = f.name.toLowerCase().split('.').last;
        return ext == 'zip' || ext == 'xml';
      });
      if (hasNonSheet) {
        setState(() => _pickProblem = l10n.qimpMixedFiles);
        return;
      }
      if (files.fold(0, (n, f) => n + f.bytes.length) > questionBundleMaxBytes) {
        setState(() => _pickProblem = l10n.qimpFilesTooLarge);
        return;
      }
      file = PickedSheet.bundle(files);
    }
    final preview = await _repo.preview(widget.courseId, file);
    if (!mounted) return;
    final name = file.fileCount > 1 ? l10n.qimpBundleSetTitle : file.name.replaceFirst(RegExp(r'\.[^.]*$'), '').trim();
    _title.text = String.fromCharCodes(name.runes.take(questionSetTitleMax));
    setState(() {
      _file = file;
      _commitKeys = {};
      _preview = preview;
      _step = _Step.preview;
    });
  });

  /// Whether the preview can be imported: a spreadsheet needs every row right, QTI or a bundle at least one.
  bool _canImport(QuestionImportPreview p) => p.validCount > 0 && (p.errorCount == 0 || p.canSkip);

  Future<void> _commit() async {
    if (!_own) return _commitToCourse();
    final title = _title.text.trim();
    setState(() => _titleMissing = title.isEmpty);
    if (title.isEmpty) return;
    await _guard(() async {
      final list = ref.read(questionSetsProvider.exists) ? ref.read(questionSetsProvider.notifier) : null;
      final r = await ref
          .read(questionSetsRepositoryProvider)
          .import(
            _file!,
            title: title,
            idempotencyKey: _commitKeys[title] ??= const Uuid().v7(),
            skipInvalid: _preview!.canSkip && _preview!.errorCount > 0,
          );
      if (!mounted) return;
      list?.put(r.set);
      setState(() {
        _setId = r.set.id;
        _result = QuestionImportResult(created: r.set.itemCount, foldersCreated: 0, status: '', skipped: r.skipped);
        _step = _Step.done;
      });
    });
  }

  Future<void> _commitToCourse() => _guard(() async {
    final key = _commitKeys[_status] ??= const Uuid().v7();
    final skip = _preview!.canSkip && _preview!.errorCount > 0;
    final result = await _repo.commit(widget.courseId!, _file!, status: _status, idempotencyKey: key, skipInvalid: skip);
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
    _pickProblem = null;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UPage(
      leading: UBackButton(onPressed: () => context.pop(_step == _Step.done)),
      title: Text(l10n.qimpTitle),
      body: switch (_step) {
        _Step.pick => FileDropArea(
          extensions: questionFileExtensions,
          onFile: _busy ? null : (file, name) => _load(() async => [PickedSheet(name, await file.readAsBytes())]),
          child: _pickStep(l10n),
        ),
        _Step.preview => _previewStep(l10n, _preview!),
        _Step.done => _doneStep(l10n, _result!),
      },
    );
  }

  Widget _pickStep(AppLocalizations l10n) {
    final theme = Theme.of(context);
    return PageInsets(
      width: PageWidth.form,
      padding: const EdgeInsets.all(16).clearOfBottom(context),
      builder: (context, padding) => ListView(
        padding: padding,
        children: [
          UHelpText(l10n.qimpIntro, key: const ValueKey('qimp-intro')),
          const SizedBox(height: 12),
          Text(
            _own
                ? l10n.qsetImportLimits(questionImportMaxRows, ref.watch(appConfigProvider.select((c) => c.questionSetItemsMax)))
                : l10n.qimpLimits(questionImportMaxRows),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          UHelpText(l10n.qimpFormats, key: const ValueKey('qimp-formats'), style: theme.textTheme.bodyMedium),
          const SizedBox(height: 12),
          UHelpText(
            _own ? l10n.qsetImportQtiHint : l10n.qimpQtiHint,
            key: const ValueKey('qimp-qti-hint'),
            style: theme.textTheme.bodyMedium,
          ),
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
          if (_pickProblem != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _pickProblem!,
                  key: const ValueKey('qimp-pick-problem'),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            ),
          ErrorBanner(error: _error),
          const SizedBox(height: 16),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _busy
                ? Column(children: [const USpinner(), const SizedBox(height: 8), Text(l10n.qimpParsing)])
                : UButton(key: const ValueKey('qimp-pick'), onPressed: _pick, icon: AppIcons.fileUp, label: Text(l10n.qimpPick)),
          ),
          const FileDropHint(textAlign: TextAlign.start),
          // Below the button, so that it stays on screen on a phone.
          const SizedBox(height: 16),
          UHelpText(l10n.qimpZuvioHint, key: const ValueKey('qimp-zuvio-hint'), style: theme.textTheme.bodyMedium),
          const SizedBox(height: 12),
          // Never folded: it says what cannot be imported.
          Text(l10n.qimpWmHint, key: const ValueKey('qimp-wm-hint'), style: theme.textTheme.bodyMedium),
        ],
      ),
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
    'file' => l10n.qimpFieldFile,
    _ => field,
  };

  String _noteLabel(AppLocalizations l10n, ImportNote n) => switch (n.code) {
    'noteDropped' => l10n.qimpNoteDropped(n.detail ?? ''),
    'noteCut' => l10n.qimpNoteCut(teacherNoteMaxChars),
    'imageDropped' => l10n.qimpNoteImage(n.detail ?? ''),
    'extraImageDropped' => l10n.qimpNoteExtraImage(n.detail ?? ''),
    'optionLabelAdded' => l10n.qimpNoteOptionLabel(n.detail ?? ''),
    'feedbackDropped' => l10n.qimpNoteFeedback,
    'mediaDropped' => l10n.qimpNoteMedia,
    'titleAsPrompt' => l10n.qimpNoteTitle,
    'groupFlagDropped' => l10n.qimpNoteGroup,
    'anonymousFlagDropped' => l10n.qimpNoteAnonymous,
    'correctUnmapped' => l10n.qimpNoteCorrectUnmapped(n.detail ?? ''),
    'matchingUnclear' => l10n.qimpNoteMatching(n.detail ?? ''),
    'answersNotImported' => l10n.qimpNoteAnswers(n.detail ?? ''),
    _ => l10n.qimpNoteOther,
  };

  /// A text the question cannot hold is only here: it can be copied whole, however much of it shows.
  Widget _noteLine(AppLocalizations l10n, ImportNote n, String id, ColorScheme scheme) {
    final copied = n.code == 'noteDropped' || n.code == 'noteCut';
    final text = Text(
      _noteLabel(l10n, n),
      key: ValueKey('qimp-note-$id'),
      maxLines: copied ? 5 : null,
      overflow: copied ? TextOverflow.ellipsis : null,
      style: TextStyle(color: scheme.tertiary),
    );
    if (!copied) return text;
    return Row(
      children: [
        Expanded(child: text),
        UIconButton(
          key: ValueKey('qimp-copy-$id'),
          tooltip: l10n.copy,
          icon: AppIcons.copy,
          onPressed: () {
            Clipboard.setData(ClipboardData(text: n.detail ?? ''));
            showToast(context, l10n.copied);
          },
        ),
      ],
    );
  }

  /// Why a row cannot be imported. A file that holds no questions names its kind as `detail`: a code, not for display.
  String _errorText(AppLocalizations l10n, ImportRowError e) {
    final notQuestions = e.message == 'qimport.validation.notQuestionFile';
    if (notQuestions && e.detail == 'attendance') return l10n.qimpAttendanceFile;
    final text = l10n.qimpFieldError(_fieldLabel(l10n, e.field), ErrorCodeMapper.field(l10n, e.message));
    return notQuestions || e.detail == null ? text : '$text${l10n.qimpParenthetical(e.detail!)}';
  }

  /// SDD §22.56.3: what the server's import check found.
  String _checkLabel(AppLocalizations l10n, ImportNote n, bool canSkip) {
    // The other question, named the way its own row is.
    String other() {
      final row = int.tryParse(n.detail ?? '') ?? 0;
      return canSkip ? l10n.qimpItem(row) : l10n.qimpRow(row);
    }

    return switch (n.code) {
      'duplicateInFile' => l10n.qchkDuplicateInFile(other()),
      'duplicateInFileKeyDiffers' => l10n.qchkDuplicateInFileKey(other()),
      'duplicateInBank' => l10n.qchkDuplicateInBank(n.detail ?? ''),
      'duplicateInBankKeyDiffers' => l10n.qchkDuplicateInBankKey(n.detail ?? ''),
      'noKey' => l10n.qchkNoKey,
      'allCorrect' => l10n.qchkAllCorrect,
      'conflictingOptions' => l10n.qchkConflictingOptions(n.detail ?? ''),
      'answerInText' => l10n.qchkAnswerInText,
      'optionPrefix' => l10n.qchkOptionPrefix,
      'markdown' => l10n.qchkMarkdown,
      _ => l10n.qchkOther,
    };
  }

  /// The same two rules as the editor (SDD §22.41.2). Heads-ups only: they never stop the import.
  List<QualityWarning> _warnings(ImportedQuestion q) =>
      checkOptions([for (final o in q.options) (label: o.label, correct: o.isCorrect, hasImage: o.hasImage)]);

  Widget _rowTile(AppLocalizations l10n, ImportedQuestion q, QuestionImportPreview p) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // The letter and the option text, so a key typed as numbers that were meant as option texts shows up here.
    final key = [
      for (var i = 0; i < q.options.length; i++)
        if (q.options[i].isCorrect) '${optionLetter(i)}${l10n.qimpParenthetical(q.options[i].label)}',
    ];
    final misconceptions = [
      for (var i = 0; i < q.options.length; i++)
        if (q.options[i].misconception != null) '${optionLetter(i)}${l10n.qimpParenthetical(q.options[i].misconception!)}',
    ];
    final details = [
      if (q.type != null) actTypeLabel(l10n, q.type!),
      if (q.options.isNotEmpty) q.options.map((o) => o.label).join(' / '),
      if (key.isNotEmpty) l10n.qimpKey(key.join(', ')),
      if (q.allowOther) l10n.actAllowOther,
      if (q.hasImage || q.options.any((o) => o.hasImage)) l10n.qimpHasImage,
      if (q.folder != null) q.folder!,
      if (q.tags.isNotEmpty) q.tags.map((t) => '#$t').join(' '),
      if (misconceptions.isNotEmpty) l10n.qimpMisconceptions(misconceptions.join(', ')),
    ].join(' · ');
    final warnings = _warnings(q);
    // One preview row as a rounded object card; an error row keeps a red frame instead of a tinted ground.
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: UObjectCard(
        key: ValueKey('qimp-row-${q.row}'),
        frame: q.isError ? scheme.error : null,
        frameWidth: q.isError ? 1.5 : null,
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(p.canSkip ? l10n.qimpItem(q.row) : l10n.qimpRow(q.row), style: theme.textTheme.labelLarge),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (p.isBundle && q.source != null) ...[
                    Text(
                      q.sourceRow != null ? l10n.qimpSourceRow(q.source!, q.sourceRow!) : q.source!,
                      key: ValueKey('qimp-source-${q.row}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 2),
                  ],
                  MathText(
                    q.prompt.isEmpty ? '–' : q.prompt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge,
                  ),
                  const SizedBox(height: 4),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (details.isNotEmpty) Text(details),
                      if (warnings.isNotEmpty) QualityHints(key: ValueKey('qimp-warnings-${q.row}'), warnings: warnings),
                      if (q.teacherNote != null)
                        Text(q.teacherNote!, key: ValueKey('qimp-teacher-note-${q.row}'), maxLines: 4, overflow: TextOverflow.ellipsis),
                      for (final (i, n) in q.warnings.indexed) _noteLine(l10n, n, '${q.row}-$i', scheme),
                      for (final (i, c) in q.checks.indexed)
                        Text(
                          _checkLabel(l10n, c, p.canSkip),
                          key: ValueKey('qimp-check-${q.row}-$i'),
                          style: TextStyle(color: scheme.tertiary),
                        ),
                      for (final e in q.errors)
                        Text(
                          _errorText(l10n, e),
                          key: ValueKey('qimp-error-${q.row}-${e.field}'),
                          style: TextStyle(color: scheme.error),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _previewStep(AppLocalizations l10n, QuestionImportPreview p) {
    final theme = Theme.of(context);
    final warned = {
      for (final q in p.rows)
        if (_warnings(q).isNotEmpty || q.warnings.isNotEmpty || q.checks.isNotEmpty) q.row,
    };
    // Errors first, then rows worth a second look, then the rest; each in file order.
    int rank(ImportedQuestion q) => q.isError ? 0 : (warned.contains(q.row) ? 1 : 2);
    final rows = [...p.rows]..sort((a, b) => rank(a) == rank(b) ? a.row - b.row : rank(a) - rank(b));
    final summary = Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_file != null)
            Text(_file!.fileCount > 1 ? l10n.qimpFilesPicked(_file!.fileCount) : _file!.name, style: theme.textTheme.titleMedium),
          if (_own && _canImport(p)) ...[
            const SizedBox(height: 12),
            UTextField(
              key: const ValueKey('qimp-set-title'),
              controller: _title,
              enabled: !_busy,
              maxLength: questionSetTitleMax,
              label: l10n.qsetName,
              error: _titleMissing ? l10n.qsetNameRequired : ErrorCodeMapper.fieldError(l10n, _error, 'title'),
              onChanged: (_) {
                if (_titleMissing) setState(() => _titleMissing = false);
              },
            ),
          ],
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
            Text(l10n.qimpNewFolders(p.newFolders.join(l10n.listSeparator)), key: const ValueKey('qimp-new-folders')),
          ],
          if (p.errorCount > 0) ...[
            const SizedBox(height: 8),
            Text(
              p.canSkip ? l10n.qimpSkipNote(p.errorCount) : l10n.qimpFixErrors,
              key: const ValueKey('qimp-fix-errors'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ],
        ],
      ),
    );
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView.builder(
              itemCount: rows.length + 1,
              // The summary scrolls with the rows, so large text never pushes the list off a small screen.
              itemBuilder: (context, i) => i == 0
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        summary,
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Text(l10n.qchkNotice, key: const ValueKey('qimp-review-notice'), style: theme.textTheme.bodyMedium),
                        ),
                      ],
                    )
                  : _rowTile(l10n, rows[i - 1], p),
            ),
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
                    if (!_own && _canImport(p))
                      SizedBox(
                        width: 240,
                        child: USelect<String>(
                          key: const ValueKey('qimp-status'),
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
                      label: p.canSkip && p.errorCount > 0
                          ? l10n.qimpConfirmSkip(p.validCount, p.errorCount)
                          : l10n.qimpConfirm(p.validCount),
                      busy: _busy,
                      onPressed: _canImport(p) ? _commit : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _doneStep(AppLocalizations l10n, QuestionImportResult r) => PageInsets(
    width: PageWidth.reading,
    padding: const EdgeInsets.all(16).clearOfBottom(context),
    builder: (context, padding) => ListView(
      padding: padding,
      children: [
        const Icon(AppIcons.circleCheck, size: 48),
        const SizedBox(height: 12),
        Text(l10n.qimpDone(r.created), key: const ValueKey('qimp-done'), textAlign: TextAlign.center),
        if (r.foldersCreated > 0) Text(l10n.qimpDoneFolders(r.foldersCreated), textAlign: TextAlign.center),
        if (r.skipped > 0) Text(l10n.qimpDoneSkipped(r.skipped), key: const ValueKey('qimp-done-skipped'), textAlign: TextAlign.center),
        const SizedBox(height: 16),
        Align(
          child: _own
              ? Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    UButton(
                      key: const ValueKey('qimp-open-set'),
                      onPressed: () => context.go(Routes.questionSet(_setId!)),
                      label: Text(l10n.qsetOpen),
                    ),
                    if (ref.watch(staffCoursesProvider).isNotEmpty)
                      UButton.secondary(
                        key: const ValueKey('qimp-add-to-course'),
                        onPressed: () => context.go(Routes.questionSet(_setId!, select: true)),
                        label: Text(l10n.qsetAddToCourse),
                      ),
                  ],
                )
              : UButton(key: const ValueKey('qimp-back'), onPressed: () => context.pop(true), label: Text(l10n.qimpBack)),
        ),
      ],
    ),
  );
}
