import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/platform/file_saver.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/file_drop_area.dart';
import '../../shared/widgets/confirm_dialog.dart';
import 'convert/roster_converter.dart';
import 'roster_file_picker.dart';
import 'roster_match_view.dart';
import 'roster_name_edit.dart';
import 'roster_repository.dart';

enum _Step { pick, preview, done }

enum _Source { file, paste }

const _xlsxMime = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

/// T-ROS-02 wizard: choose a file (or paste rows, T-ROS-05) → server preview with per-row errors and the
/// groups named in the file (T-ROS-10) → confirm → counts. A list without e-mails is compared by student number
/// instead (SDD §22.88, [RosterMatchView]).
/// Pops `true` when something was imported so the roster reloads.
class RosterImportPage extends ConsumerStatefulWidget {
  const RosterImportPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<RosterImportPage> createState() => _RosterImportPageState();
}

class _RosterImportPageState extends ConsumerState<RosterImportPage> {
  _Step _step = _Step.pick;
  bool _busy = false;
  Object? _error;

  String? _fileName;
  ImportPreview? _preview;
  ImportResult? _result;
  MatchResult? _matched;
  _Source _source = _Source.file;
  final _paste = TextEditingController();

  @override
  void dispose() {
    _paste.dispose();
    super.dispose();
  }

  /// School files can be read here: the web App. Its demo reads none, but should not send people to the web App either.
  bool get _converts => kIsWeb || ref.watch(rosterConverterProvider) != null;

  RosterRepository get _repo => ref.read(rosterRepositoryProvider);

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

  Future<void> _template(String kind, String format) => _guard(() async {
    final lang = Localizations.localeOf(context).languageCode == 'en' ? 'en' : 'zh';
    // Read now: the page may be left while the file is on its way.
    final save = ref.read(fileSaverProvider);
    final bytes = await _repo.template(widget.courseId, format: format, kind: kind, lang: lang);
    final stem = kind == 'numbers' ? 'roster-numbers-template' : 'roster-import-template';
    final name = lang == 'en' ? '$stem-en.$format' : '$stem.$format';
    await save(name, bytes, format == 'xlsx' ? _xlsxMime : 'text/csv');
  });

  Future<void> _pick() => _load(ref.read(rosterFilePickerProvider));

  Future<void> _load(Future<PickedRoster?> Function() read) => _guard(() async {
    final file = await read();
    if (file == null) return;
    final convert = ref.read(rosterConverterProvider);
    final converted = convert == null ? null : await convert(file.bytes);
    final preview = converted == null
        ? await _repo.previewCsv(widget.courseId, file.bytes)
        : await _repo.previewConverted(widget.courseId, converted);
    if (!mounted) return;
    _fileName = file.name;
    _corrected.clear();
    _show(preview, converted: converted);
  });

  Future<void> _previewPaste() => _guard(() async {
    final preview = await _repo.previewPaste(widget.courseId, _paste.text);
    if (!mounted) return;
    _fileName = null;
    _show(preview);
  });

  /// The rows shown are the kept list (SDD §22.89): compared from it, or just kept.
  bool _kept = false;

  Future<void> _compareSaved() => _guard(() async {
    final ImportPreview preview;
    try {
      preview = await _repo.previewSaved(widget.courseId);
    } on Object {
      // Someone else deleted it, or its time is up.
      if (mounted) ref.invalidate(savedRosterProvider(widget.courseId));
      rethrow;
    }
    if (!mounted) return;
    _fileName = null;
    _show(preview, kept: true);
  });

  Future<void> _keep() => _guard(() async {
    await _repo.saveRoster(widget.courseId, _preview!);
    if (!mounted) return;
    ref.invalidate(savedRosterProvider(widget.courseId));
    setState(() => _kept = true);
  });

  Future<void> _deleteSaved() async {
    final l10n = AppLocalizations.of(context);
    final sure = await confirm(
      context,
      title: l10n.savedRosterDelete,
      message: l10n.savedRosterDeleteConfirm,
      confirmLabel: l10n.savedRosterDelete,
      destructive: true,
    );
    if (!sure || !mounted) return;
    await _guard(() async {
      await _repo.deleteSavedRoster(widget.courseId);
      if (mounted) ref.invalidate(savedRosterProvider(widget.courseId));
    });
  }

  /// The converted file behind the preview (web App), which names can be corrected in. Null for csv text and for a
  /// pasted or kept list: the App has no rows of those to send again.
  String? _converted;

  /// Lines of [_converted] whose name was corrected: a slip in the correction can be put right as well.
  final Set<int> _corrected = {};

  /// Corrects an unreadable name and previews the file again, so that statuses and counts stay the server's. The old
  /// preview stays until the new one is here; [_busy] keeps everything else off meanwhile.
  Future<void> _editName(ImportRow row) async {
    final name = await askRosterName(context, row.name ?? '');
    if (name == null || name == row.name || !mounted || _busy) return;
    await _guard(() async {
      final file = jsonDecode(_converted!) as Map<String, dynamic>;
      // The converter numbers every row of a file differently.
      for (final r in file['rows'] as List<dynamic>) {
        if ((r as Map)['line'] == row.line) r['name'] = name;
      }
      final converted = jsonEncode(file);
      final ImportPreview preview;
      try {
        preview = await _repo.previewConverted(widget.courseId, converted);
      } on AppError catch (e) {
        // There is no field here to say a field error at: the banner says it.
        if (e.code != 'common.errValidation' || e.fields.isEmpty) rethrow;
        throw AppError(code: e.code, fields: {'_': e.fields.values.first}, requestId: e.requestId);
      }
      // A kept list has the old name, so this one is not kept yet.
      if (!mounted) return;
      _corrected.add(row.line);
      _show(preview, converted: converted);
    });
  }

  void _show(ImportPreview preview, {bool kept = false, String? converted}) => setState(() {
    _preview = preview;
    _converted = converted;
    _kept = kept;
    _step = _Step.preview;
  });

  Future<void> _commit() => _guard(() async {
    final result = await _repo.commit(_preview!.importId);
    if (!mounted) return;
    setState(() {
      _result = result;
      _step = _Step.done;
    });
  });

  Future<void> _confirmNumbers(List<String> userIds) => _guard(() async {
    final result = await _repo.confirmNumbers(_preview!.importId, userIds);
    if (!mounted) return;
    setState(() {
      _matched = result;
      _step = _Step.done;
    });
  });

  void _restart() => setState(() {
    _step = _Step.pick;
    _preview = null;
    _error = null;
  });

  /// Pasted rows not previewed yet, or a preview not confirmed yet: leaving loses them (D5/D12).
  /// Once imported (done) there is nothing left to lose, whatever is still in the paste box.
  /// A comparison can be made again from a kept list.
  bool get _dirty => (_step == _Step.preview && !_kept) || (_step == _Step.pick && _paste.text.trim().isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UnsavedGuard(
      isDirty: () => _dirty,
      listenable: _paste,
      popResult: false,
      child: UPage(
        // maybePop, not pop: the guard above holds the leave until discarding is confirmed.
        leading: UBackButton(onPressed: () => _step == _Step.done ? context.pop(true) : Navigator.of(context).maybePop()),
        title: Text(l10n.rosterImport),
        body: switch (_step) {
          _Step.pick => FileDropArea(
            extensions: ref.watch(rosterFileExtensionsProvider),
            onFile: _busy || _source != _Source.file
                ? null
                : (file, name) => _load(() async => PickedRoster(name, await file.readAsBytes())),
            child: _pickStep(l10n),
          ),
          _Step.preview when _preview!.isMatch => RosterMatchView(
            preview: _preview!,
            fileName: _fileName,
            busy: _busy,
            error: _error,
            onRestart: _restart,
            onConfirm: _confirmNumbers,
            kept: _kept,
            onKeep: _keep,
            onEditName: _converted == null ? null : _editName,
            corrected: _corrected,
          ),
          _Step.preview => _previewStep(l10n, _preview!),
          _Step.done when _matched != null => _matchDoneStep(l10n, _matched!),
          _Step.done => _doneStep(l10n, _result!),
        },
      ),
    );
  }

  Widget _pickStep(AppLocalizations l10n) => PageInsets(
    width: PageWidth.form,
    padding: const EdgeInsets.all(16).clearOfBottom(context),
    builder: (context, padding) => ListView(
      padding: padding,
      children: [
        if (ref.watch(savedRosterProvider(widget.courseId)).value case final saved?) _savedCard(l10n, saved),
        Align(
          alignment: Alignment.centerLeft,
          child: USegmented<_Source>(
            key: const ValueKey('import-source'),
            segments: [
              USegment(value: _Source.file, icon: AppIcons.fileUp, label: l10n.importModeFile),
              USegment(value: _Source.paste, icon: AppIcons.clipboardPaste, label: l10n.importModePaste),
            ],
            selected: _source,
            onChanged: _busy ? null : (v) => setState(() => _source = v),
          ),
        ),
        const SizedBox(height: 16),
        if (_source == _Source.paste) ..._pasteInput(l10n) else ..._fileInput(l10n),
      ],
    ),
  );

  Widget _savedCard(AppLocalizations l10n, SavedRoster saved) => UCard(
    key: const ValueKey('saved-roster'),
    margin: const EdgeInsets.only(bottom: 24),
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.savedRosterTitle, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(l10n.savedRosterInfo(saved.rows, MaterialLocalizations.of(context).formatMediumDate(saved.savedAt))),
        const SizedBox(height: 4),
        Text(saved.toConfirm > 0 ? l10n.savedRosterToConfirm(saved.toConfirm) : l10n.savedRosterNone),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            UButton(
              key: const ValueKey('compare-saved'),
              onPressed: _busy ? null : _compareSaved,
              icon: AppIcons.refreshCw,
              label: Text(l10n.savedRosterCompare),
            ),
            UButton.quiet(key: const ValueKey('delete-saved'), onPressed: _busy ? null : _deleteSaved, label: Text(l10n.savedRosterDelete)),
          ],
        ),
      ],
    ),
  );

  List<Widget> _pasteInput(AppLocalizations l10n) => [
    Text(l10n.importPasteIntro),
    const SizedBox(height: 8),
    Text(l10n.importMatchHint, style: Theme.of(context).textTheme.bodyMedium),
    const SizedBox(height: 16),
    UTextField(
      key: const ValueKey('paste-roster'),
      controller: _paste,
      enabled: !_busy,
      minLines: 6,
      maxLines: 14,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontFamily: 'monospace'),
      label: l10n.importPasteLabel,
      hint: l10n.rosterSamplePasted,
      error: ErrorCodeMapper.fieldError(l10n, _error, 'paste'),
      onChanged: (_) => setState(() {}),
    ),
    const SizedBox(height: 16),
    if (ErrorBanner.shows(_error)) ...[ErrorBanner(error: _error), const SizedBox(height: 16)],
    UFormActions(
      children: [
        SubmitButton(
          key: const ValueKey('preview-paste'),
          label: l10n.importPastePreview,
          busy: _busy,
          onPressed: _paste.text.trim().isEmpty ? null : _previewPaste,
        ),
      ],
    ),
  ];

  List<Widget> _fileInput(AppLocalizations l10n) {
    final theme = Theme.of(context);
    final mono = theme.textTheme.bodyMedium?.copyWith(fontFamily: 'monospace');
    return [
      UHelpText(_converts ? l10n.importIntro : l10n.importIntroCsv),
      const SizedBox(height: 8),
      UObjectCard(
        key: const ValueKey('import-sample'),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.importTemplateFullTitle, style: theme.textTheme.labelMedium),
            const SizedBox(height: 4),
            USelectableText('student_no,name,email,group\n${l10n.rosterSampleRow}', style: mono),
            const SizedBox(height: 12),
            Text(l10n.importTemplateNumbersTitle, style: theme.textTheme.labelMedium),
            const SizedBox(height: 4),
            USelectableText('student_no\nB11200001\n011200002', style: mono),
          ],
        ),
      ),
      Text(l10n.importMatchHint, key: const ValueKey('import-match-hint'), style: theme.textTheme.bodyMedium),
      const SizedBox(height: 8),
      Text(l10n.importGroupNote, style: theme.textTheme.bodyMedium),
      const SizedBox(height: 16),
      ErrorBanner(error: _error),
      // The banner leaves field errors to their fields, and a picked file has none.
      if ((ErrorCodeMapper.fieldError(l10n, _error, 'csv') ?? ErrorCodeMapper.fieldError(l10n, _error, 'rows')) case final reason?)
        Semantics(
          liveRegion: true,
          child: Text(
            reason,
            key: const ValueKey('file-error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ),
      const SizedBox(height: 16),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: _busy
            ? Column(children: [const USpinner(), const SizedBox(height: 8), Text(l10n.importParsing)])
            : UButton(key: const ValueKey('pick-roster'), onPressed: _pick, icon: AppIcons.fileUp, label: Text(l10n.importPick)),
      ),
      const FileDropHint(textAlign: TextAlign.start),
      const SizedBox(height: 16),
      // Below the button, so that it stays on a small screen.
      _templatesCard(l10n),
      const SizedBox(height: 16),
      Text(
        _converts ? l10n.importReportHint : l10n.importWebHint,
        key: const ValueKey('import-report-hint'),
        style: theme.textTheme.bodyMedium,
      ),
    ];
  }

  Widget _templatesCard(AppLocalizations l10n) {
    final theme = Theme.of(context);
    Widget buttons(String kind, String title) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            UButton.secondary(
              key: ValueKey('roster-template-$kind-xlsx'),
              onPressed: _busy ? null : () => _template(kind, 'xlsx'),
              icon: AppIcons.download,
              label: Text(l10n.importTemplateXlsx),
            ),
            UButton.quiet(
              key: ValueKey('roster-template-$kind-csv'),
              onPressed: _busy ? null : () => _template(kind, 'csv'),
              icon: AppIcons.download,
              label: Text(l10n.importTemplateCsv),
            ),
          ],
        ),
      ],
    );
    return UCard(
      key: const ValueKey('roster-templates'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.importTemplatesTitle, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(l10n.importTemplatesNote, key: const ValueKey('roster-templates-note'), style: theme.textTheme.bodyMedium),
          const SizedBox(height: 12),
          buttons('full', l10n.importTemplateFullTitle),
          const SizedBox(height: 12),
          buttons('numbers', l10n.importTemplateNumbersTitle),
        ],
      ),
    );
  }

  Widget _previewStep(AppLocalizations l10n, ImportPreview p) {
    final s = p.summary;
    final scheme = Theme.of(context).colorScheme;
    final errors = s['errors'] ?? 0;
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: UHeadBody(
              head: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Nothing is in the course yet: the preview reads like a result, so say so first (D12).
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Semantics(
                      liveRegion: true,
                      child: UCard(
                        key: const ValueKey('import-not-yet'),
                        color: context.appColors.cautionSoft,
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(AppIcons.circleAlert, size: 18, color: context.appColors.onCautionSoft),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(l10n.importNotYetBanner, style: TextStyle(color: context.appColors.onCautionSoft)),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_fileName != null) Text(_fileName!, style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 8),
                        Wrap(
                          key: const ValueKey('import-summary'),
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            PaperTag(l10n.importTotal(s['total'] ?? 0)),
                            PaperTag(l10n.importNew(s['new_accounts'] ?? 0)),
                            PaperTag(l10n.importExisting(s['existing_accounts'] ?? 0)),
                            PaperTag(l10n.importAlready(s['already_members'] ?? 0)),
                            PaperTag(l10n.importErrors(errors), variant: errors > 0 ? PaperTagVariant.brick : PaperTagVariant.normal),
                            if (p.claimConflicts > 0)
                              PaperTag(
                                l10n.importStudentNoConflicts(p.claimConflicts),
                                variant: PaperTagVariant.brick,
                                icon: AppIcons.circleAlert,
                              ),
                          ],
                        ),
                        if (p.claimConflicts > 0) ...[
                          const SizedBox(height: 8),
                          Text(l10n.importConflictsNote, key: const ValueKey('import-conflicts-note')),
                        ],
                        if (errors > 0) ...[const SizedBox(height: 8), Text(l10n.importErrorsSkipped)],
                        if (p.source == 'chihlee') ...[const SizedBox(height: 8), Text(l10n.importFromChihlee)],
                        if (p.source == 'zuvio_attendance') ...[const SizedBox(height: 8), Text(l10n.importFromZuvio)],
                        if (p.rows.where(_nameless).length case final n when n > 0) ...[
                          const SizedBox(height: 8),
                          Text(l10n.importNoNames(n), key: const ValueKey('import-no-names')),
                        ],
                        if (p.rows.any((r) => r.nameUnclear)) ...[
                          const SizedBox(height: 8),
                          Text(
                            (_converted == null ? l10n.importUnclearNames : l10n.importUnclearNamesHere)(
                              p.rows.where((r) => r.nameUnclear).length,
                            ),
                            key: const ValueKey('import-unclear-names'),
                          ),
                        ],
                        if (p.frozen) ...[const SizedBox(height: 8), Text(l10n.importFrozen, key: const ValueKey('import-frozen'))],
                        if (p.rows.any((r) => r.auditing)) ...[
                          const SizedBox(height: 8),
                          Text(l10n.importPromotes(p.rows.where((r) => r.auditing).length), key: const ValueKey('import-promotes')),
                        ],
                        if (p.missing.isNotEmpty)
                          UExpander(
                            key: const ValueKey('import-missing'),
                            title: Text(l10n.importMissing(p.missing.length)),
                            subtitle: Text(l10n.importMissingNote),
                            children: [
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxHeight: 160),
                                child: ListView(
                                  shrinkWrap: true,
                                  children: [for (final m in p.missing) URow(dense: true, title: Text(m.label))],
                                ),
                              ),
                            ],
                          ),
                        if (p.groups.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(l10n.importGroupsTitle, style: Theme.of(context).textTheme.titleSmall),
                          const SizedBox(height: 4),
                          Wrap(
                            key: const ValueKey('import-groups'),
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final g in p.groups)
                                PaperTag(
                                  [l10n.importGroupChip(g.name, g.rows), if (!g.exists) l10n.importGroupNew].join(' · '),
                                  icon: g.exists ? null : AppIcons.plus,
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              slivers: [
                SliverList.builder(
                  itemCount: p.rows.length,
                  itemBuilder: (context, i) {
                    final r = p.rows[i];
                    final row = UObjectCard(
                      key: ValueKey('import-row-${r.line}'),
                      frame: r.isError ? scheme.error : null,
                      child: UnclearNameRow(
                        row: r,
                        busy: _busy,
                        onEdit: _converted == null ? null : _editName,
                        corrected: _corrected.contains(r.line),
                        child: URow(
                          leading: Text('${r.line}'),
                          title: Text([if (r.name != null && r.name!.isNotEmpty) r.name!, r.email].join(' · ')),
                          subtitle: Text(
                            r.isError
                                ? ErrorCodeMapper.field(l10n, r.error ?? '')
                                : [
                                    _statusLabel(l10n, r.status),
                                    if (r.claimedBy != null) l10n.importClaimConflict(r.claimedBy!),
                                    if (r.nameUnclear) l10n.importNameUnclear,
                                    if (_nameless(r)) l10n.importNoName(r.email.split('@').first),
                                  ].join('\n'),
                            style: r.isError ? TextStyle(color: scheme.error) : null,
                          ),
                          trailing: r.studentNo == null && r.group == null
                              ? null
                              // Bounded, so that large text on a narrow screen wraps it instead of overflowing.
                              : ConstrainedBox(
                                  constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.25),
                                  child: Text([if (r.studentNo != null) r.studentNo!, if (r.group != null) r.group!].join(' · ')),
                                ),
                        ),
                      ),
                    );
                    return Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: row);
                  },
                ),
              ],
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
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    UButton.quiet(onPressed: _busy ? null : _restart, label: Text(l10n.importChooseAnother)),
                    SubmitButton(
                      key: const ValueKey('commit-import'),
                      label: l10n.importConfirm(p.importable),
                      busy: _busy,
                      onPressed: p.importable == 0 || p.frozen ? null : _commit,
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

  /// Gets an account named after its address: a name is missing, and nobody has one for it yet.
  static bool _nameless(ImportRow r) => r.status == 'new_account' && (r.name ?? '').isEmpty;

  String _statusLabel(AppLocalizations l10n, String status) => switch (status) {
    'new_account' => l10n.importStatusNew,
    'existing_account' => l10n.importStatusExisting,
    'already_member' => l10n.importStatusAlready,
    _ => status,
  };

  Widget _matchDoneStep(AppLocalizations l10n, MatchResult r) => PageInsets(
    width: PageWidth.reading,
    padding: const EdgeInsets.all(16).clearOfBottom(context),
    builder: (context, padding) => ListView(
      padding: padding,
      children: [
        const Icon(AppIcons.circleCheck, size: 48),
        const SizedBox(height: 12),
        Text(l10n.matchDone(r.confirmed), key: const ValueKey('match-done'), textAlign: TextAlign.center),
        if (r.changed > 0) Text(l10n.matchChanged(r.changed), key: const ValueKey('match-changed'), textAlign: TextAlign.center),
        if (r.grouped > 0) Text(l10n.importGrouped(r.grouped), key: const ValueKey('import-grouped'), textAlign: TextAlign.center),
        const SizedBox(height: 16),
        Align(
          child: UButton(onPressed: () => context.pop(true), label: Text(l10n.importBackToRoster)),
        ),
      ],
    ),
  );

  Widget _doneStep(AppLocalizations l10n, ImportResult r) => PageInsets(
    width: PageWidth.reading,
    padding: const EdgeInsets.all(16).clearOfBottom(context),
    builder: (context, padding) => ListView(
      padding: padding,
      children: [
        const Icon(AppIcons.circleCheck, size: 48),
        const SizedBox(height: 12),
        Text(l10n.importDone(r.added, r.createdAccounts), key: const ValueKey('import-done'), textAlign: TextAlign.center),
        if (r.pendingInvitations > 0)
          Text(l10n.importPendingInvitations(r.pendingInvitations), key: const ValueKey('import-invitations'), textAlign: TextAlign.center),
        if ((_preview?.claimConflicts ?? 0) > 0)
          Text(
            l10n.importConflictsDone(_preview!.claimConflicts),
            key: const ValueKey('import-conflicts-done'),
            textAlign: TextAlign.center,
          ),
        if (r.grouped > 0) Text(l10n.importGrouped(r.grouped), key: const ValueKey('import-grouped'), textAlign: TextAlign.center),
        if (r.promoted > 0) Text(l10n.importPromoted(r.promoted), key: const ValueKey('import-promoted'), textAlign: TextAlign.center),
        const SizedBox(height: 16),
        Align(
          child: UButton(onPressed: () => context.pop(true), label: Text(l10n.importBackToRoster)),
        ),
      ],
    ),
  );
}
