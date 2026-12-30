import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/platform/file_saver.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../activities/question_import.dart' show xlsxMime;
import 'gradebook_repository.dart';

/// Gradebook write-back (SDD §22.43): pick the school's xlsx → say which column holds the student numbers and which get which
/// score → read the preflight report → download the same file with those cells filled. Any change to the choices
/// throws the report away, so what is downloaded is what was read.
class GradebookPage extends ConsumerStatefulWidget {
  const GradebookPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<GradebookPage> createState() => _GradebookPageState();
}

const _issueOrder = [
  'missing_score',
  'duplicate_student_no',
  'student_no_conflict',
  'withdrawn',
  'out_of_range',
  'not_submitted',
  'formula_cell',
  'unknown_student',
  'auditor',
  'not_in_file',
];

String _issueLabel(AppLocalizations l10n, String type) => switch (type) {
  'missing_score' => l10n.gbMissingScore,
  'duplicate_student_no' => l10n.gbDuplicate,
  'student_no_conflict' => l10n.studentNoStateConflict,
  'withdrawn' => l10n.gbWithdrawn,
  'out_of_range' => l10n.gbOutOfRange,
  'not_submitted' => l10n.gbNotSubmitted,
  'formula_cell' => l10n.gbFormula,
  'unknown_student' => l10n.gbUnknown,
  'auditor' => l10n.gbAuditor,
  'not_in_file' => l10n.gbNotInFile,
  // A type a newer server reports: still counted and listed.
  _ => l10n.gbOtherIssue,
};

String _sourceLabel(AppLocalizations l10n, GradeSource s) => switch (s.kind) {
  'total' => l10n.gradeTab,
  'component' => l10n.gbSourceComponent(s.title),
  'exam' => l10n.gbSourceExam(s.title),
  'homework' => l10n.gbSourceHomework(s.title),
  _ => s.title,
};

class _Fill {
  String? column;
  String source = 'total';
}

class _GradebookPageState extends ConsumerState<GradebookPage> {
  PickedGradebook? _file;
  GradebookLook? _look;
  List<GradeSource> _sources = const [];
  int _header = 1;
  String? _idColumn;
  List<_Fill> _fills = [_Fill()];
  GradebookReport? _report;
  bool _busy = false;
  Object? _error;

  GradebookRepository get _repo => ref.read(gradebookRepositoryProvider);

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

  Future<void> _pick() => _guard(() async {
    final file = await ref.read(gradebookPickerProvider)();
    if (file == null) return;
    final look = await _repo.inspect(widget.courseId, file.bytes);
    final sources = await _repo.sources(widget.courseId);
    if (!mounted) return;
    setState(() {
      _file = file;
      _sources = sources;
      _use(look);
    });
  });

  void _use(GradebookLook look) {
    _look = look;
    _header = look.headerRow;
    _idColumn = look.idColumn;
    _fills = [_Fill()];
    _report = null;
  }

  Future<void> _sheet(String name) => _guard(() async {
    final look = await _repo.inspect(widget.courseId, _file!.bytes, sheet: name);
    if (mounted) setState(() => _use(look));
  });

  /// A choice changed: the report on screen no longer describes it.
  void _change(VoidCallback apply) => setState(() {
    apply();
    _report = null;
  });

  GradebookMapping? get _mapping {
    final id = _idColumn;
    if (id == null || _fills.any((f) => f.column == null || f.column == id)) return null;
    if (_fills.map((f) => f.column).toSet().length != _fills.length) return null;
    return GradebookMapping(
      sheet: _look!.sheet,
      headerRow: _header,
      idColumn: id,
      fills: [for (final f in _fills) (column: f.column!, source: f.source)],
    );
  }

  Future<void> _check() => _guard(() async {
    final report = await _repo.preflight(widget.courseId, _file!.bytes, _mapping!);
    if (mounted) setState(() => _report = report);
  });

  Future<void> _download() => _guard(() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final Uint8List bytes;
    try {
      bytes = await _repo.fill(widget.courseId, _file!.bytes, _mapping!, _report!.digest);
    } on AppError catch (e) {
      // The report on screen no longer matches the grades: it has to be run again before anything downloads.
      if (e.code == 'grades.errReportStale' && mounted) setState(() => _report = null);
      rethrow;
    }
    await ref.read(fileSaverProvider)(_file!.name, bytes, xlsxMime);
    if (mounted) toast.show(l10n.exportDownloaded);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final look = _look;
    return UPage(
      title: Text(l10n.gbTitle),
      body: PageInsets(
        width: PageWidth.table,
        padding: const EdgeInsets.all(16).clearOfBottom(context),
        builder: (context, padding) => ListView(
          padding: padding,
          children: [
            UHelpText(l10n.gbIntro),
            const SizedBox(height: 12),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: UButton.secondary(
                key: const ValueKey('gb-pick'),
                onPressed: _busy ? null : _pick,
                icon: AppIcons.fileUp,
                label: Text(_file?.name ?? l10n.gbPick),
              ),
            ),
            if (look != null) ..._mappingInputs(l10n, look),
            if (_error != null) ...[const SizedBox(height: 12), ErrorBanner(error: _error)],
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: USpinner()),
              ),
            if (_report != null) ..._reportView(l10n, _report!),
          ],
        ),
      ),
    );
  }

  List<Widget> _mappingInputs(AppLocalizations l10n, GradebookLook look) {
    final columns = [for (final c in look.columns) USelectOption(c, look.columnLabel(l10n, c, _header))];
    return [
      const SizedBox(height: 16),
      UFormColumn(
        children: [
          if (look.sheets.length > 1)
            USelect<String>(
              key: const ValueKey('gb-sheet'),
              label: l10n.gbSheet,
              options: [for (final s in look.sheets) USelectOption(s, s)],
              value: look.sheet,
              onChanged: _busy ? null : _sheet,
            ),
          USelect<int>(
            key: const ValueKey('gb-header'),
            label: l10n.gbHeaderRow,
            options: [
              USelectOption(0, l10n.gbNoHeader),
              for (var i = 1; i <= look.rows.length; i++)
                USelectOption(i, l10n.gbRowOption(i, look.rows[i - 1].where((c) => c.isNotEmpty).take(4).join(' / '))),
            ],
            value: _header,
            onChanged: _busy ? null : (v) => _change(() => _header = v),
          ),
          USelect<String>(
            key: const ValueKey('gb-id-column'),
            label: l10n.gbIdColumn,
            options: columns,
            value: _idColumn,
            onChanged: _busy ? null : (v) => _change(() => _idColumn = v),
          ),
          UFormGroup(
            title: l10n.gbFills,
            children: [
              for (var i = 0; i < _fills.length; i++)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: USelect<String>(
                        key: ValueKey('gb-source-$i'),
                        label: l10n.gbScore,
                        options: [for (final s in _sources) USelectOption(s.key, _sourceLabel(l10n, s))],
                        value: _fills[i].source,
                        onChanged: _busy ? null : (v) => _change(() => _fills[i].source = v),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: USelect<String>(
                        key: ValueKey('gb-column-$i'),
                        label: l10n.gbIntoColumn,
                        options: columns,
                        value: _fills[i].column,
                        onChanged: _busy ? null : (v) => _change(() => _fills[i].column = v),
                      ),
                    ),
                    if (_fills.length > 1)
                      UFieldLabelRoom(
                        label: l10n.gbIntoColumn,
                        child: UIconButton(
                          key: ValueKey('gb-remove-$i'),
                          tooltip: l10n.gbRemoveFill,
                          icon: AppIcons.x,
                          onPressed: _busy ? null : () => _change(() => _fills.removeAt(i)),
                        ),
                      ),
                  ],
                ),
            ],
          ),
          UFormActions(
            children: [
              UButton.quiet(
                key: const ValueKey('gb-add'),
                onPressed: _busy || _fills.length >= 20 ? null : () => _change(() => _fills.add(_Fill())),
                icon: AppIcons.plus,
                label: Text(l10n.gbAddFill),
              ),
              UButton(key: const ValueKey('gb-check'), onPressed: _busy || _mapping == null ? null : _check, label: Text(l10n.gbCheck)),
            ],
          ),
        ],
      ),
    ];
  }

  List<Widget> _reportView(AppLocalizations l10n, GradebookReport r) {
    final theme = Theme.of(context);
    String who(String? no, String? name) => [?no, ?name].join(' · ');
    return [
      const SizedBox(height: 24),
      Text(l10n.gbReport, style: theme.textTheme.titleMedium),
      Text(l10n.gbSummary(r.studentsInFile, r.changes.length, r.issues.length), key: const ValueKey('gb-summary')),
      for (final type in {..._issueOrder, for (final i in r.issues) i.type})
        if (r.issues.any((i) => i.type == type))
          UObjectCard(
            margin: const EdgeInsets.only(bottom: 12),
            child: UExpander(
              key: ValueKey('gb-issue-$type'),
              leading: const Icon(AppIcons.circleAlert),
              title: Text(l10n.labelWithNote(_issueLabel(l10n, type), '${r.issues.where((i) => i.type == type).length}')),
              children: [
                if (type == 'student_no_conflict')
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: UHelpText(l10n.gbConflictHelp, key: const ValueKey('gb-conflict-help')),
                  ),
                for (final i in r.issues.where((i) => i.type == type))
                  URow(
                    dense: true,
                    title: Text(who(i.studentNo, i.name)),
                    subtitle: Text(
                      [
                        if (i.row != null) i.column == null ? l10n.gbRow(i.row!) : l10n.gbCellAt('${i.column}${i.row}'),
                        if (i.value != null) '${i.value}',
                        if (i.items.isNotEmpty) i.items.join(l10n.listSeparator),
                      ].join(' · '),
                    ),
                  ),
              ],
            ),
          ),
      if (r.changes.isNotEmpty)
        UObjectCard(
          margin: const EdgeInsets.only(bottom: 12),
          child: UExpander(
            key: const ValueKey('gb-changes'),
            title: Text(l10n.gbChanges(r.changes.length)),
            children: [
              for (final c in r.changes)
                URow(
                  dense: true,
                  title: Text(who(c.studentNo, c.name)),
                  subtitle: Text(l10n.labelColon('${c.column}${c.row}', '${c.before.isEmpty ? l10n.gbEmptyCell : c.before} → ${c.after}')),
                ),
            ],
          ),
        ),
      const SizedBox(height: 12),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: UButton(
          key: const ValueKey('gb-download'),
          onPressed: _busy || r.changes.isEmpty ? null : _download,
          icon: AppIcons.download,
          label: Text(l10n.gbDownload),
        ),
      ),
    ];
  }
}
