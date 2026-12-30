import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import 'period_models.dart';

/// A table to start from ("Use school default", …): replaces the rows being edited.
class PeriodTemplate {
  const PeriodTemplate({required this.id, required this.label, required this.load});

  /// Key suffix: `period-template-<id>`.
  final String id;
  final String label;
  final Future<List<ClassPeriod>> Function() load;
}

/// Saves the edited table; throws to show the error next to the rows.
typedef PeriodSave = Future<void> Function(List<ClassPeriod> periods);

/// Asked before saving a valid table (e.g. what happens to meetings); false stays in the editor.
typedef PeriodConfirm = Future<bool> Function(BuildContext context, List<ClassPeriod> periods);

/// Extra explanation for a refused save (e.g. how many courses would break), or null.
typedef PeriodErrorNote = String? Function(AppLocalizations l10n, AppError error);

/// Opens the shared period-table editor (course, personal and school tables, SDD §22.10) as a full-screen
/// dialog. Resolves to true once saved.
Future<bool> showPeriodTableEditor(
  BuildContext context, {
  required String title,
  required List<ClassPeriod> initial,
  required PeriodSave onSave,
  PeriodConfirm? confirm,
  String? note,
  List<PeriodTemplate> templates = const [],
  PeriodErrorNote? errorNote,
}) async {
  final saved = await Navigator.of(context, rootNavigator: true).push<bool>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => PeriodTableEditor(
        title: title,
        initial: initial,
        onSave: onSave,
        confirm: confirm,
        note: note,
        templates: templates,
        errorNote: errorNote,
      ),
    ),
  );
  return saved ?? false;
}

class _Row {
  _Row(String label, this.start, this.end, {this.code}) : label = TextEditingController(text: label);
  _Row.of(ClassPeriod p) : this(p.label, p.startMinute, p.endMinute, code: p.code);
  final TextEditingController label;
  int start;
  int end;
  final String? code;
  final key = UniqueKey();

  ClassPeriod toPeriod() => ClassPeriod(label: label.text.trim(), startTime: hhmmOf(start), endTime: hhmmOf(end), code: code);
}

/// The label after [label]: numbers count up, single letters go to the next letter; otherwise empty.
String nextPeriodLabel(String label) {
  final n = int.tryParse(label.trim());
  if (n != null) return '${n + 1}';
  final t = label.trim();
  if (t.length == 1) {
    final c = t.codeUnitAt(0);
    if ((c >= 65 && c < 90) || (c >= 97 && c < 122)) return String.fromCharCode(c + 1);
  }
  return '';
}

/// Rows of label / start / end (24-hour time picker), add, remove and move; checked like the backend before
/// saving, and server field errors (`periods.<i>.<field>`) shown on their rows.
class PeriodTableEditor extends ConsumerStatefulWidget {
  const PeriodTableEditor({
    super.key,
    required this.title,
    required this.initial,
    required this.onSave,
    this.confirm,
    this.note,
    this.templates = const [],
    this.errorNote,
  });

  final String title;
  final List<ClassPeriod> initial;
  final PeriodSave onSave;
  final PeriodConfirm? confirm;
  final String? note;
  final List<PeriodTemplate> templates;
  final PeriodErrorNote? errorNote;

  @override
  ConsumerState<PeriodTableEditor> createState() => _PeriodTableEditorState();
}

class _PeriodTableEditorState extends ConsumerState<PeriodTableEditor> {
  late final List<_Row> _rows = [for (final p in widget.initial) _Row.of(p)];
  bool _busy = false;
  Object? _error;
  Map<String, String> _clientFields = const {};

  @override
  void dispose() {
    for (final r in _rows) {
      r.label.dispose();
    }
    super.dispose();
  }

  void _edit(VoidCallback change) => setState(() {
    change();
    _clientFields = const {};
    _error = null;
  });

  void _add() => _edit(() {
    if (_rows.isEmpty) {
      _rows.add(_Row('1', 8 * 60 + 10, 9 * 60));
      return;
    }
    final last = _rows.last;
    final length = (last.end - last.start).clamp(10, 180);
    var start = last.end + 10;
    if (start + length > 24 * 60 - 1) start = 24 * 60 - 1 - length;
    _rows.add(_Row(nextPeriodLabel(last.label.text), start, start + length));
  });

  void _remove(int i) => _edit(() => _rows.removeAt(i).label.dispose());

  void _move(int i, int by) => _edit(() {
    final r = _rows.removeAt(i);
    _rows.insert(i + by, r);
  });

  Future<void> _pickTime(int i, {required bool start}) async {
    final r = _rows[i];
    final m = start ? r.start : r.end;
    final picked = await showUTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
    );
    if (picked == null || !mounted) return;
    _edit(() {
      final v = picked.hour * 60 + picked.minute;
      if (start) {
        r.start = v;
      } else {
        r.end = v;
      }
    });
  }

  Future<void> _useTemplate(PeriodTemplate t) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final periods = await t.load();
      if (!mounted) return;
      _edit(() {
        for (final r in _rows) {
          r.label.dispose();
        }
        _rows
          ..clear()
          ..addAll([for (final p in periods) _Row.of(p)]);
      });
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final config = ref.read(appConfigProvider);
    final periods = [for (final r in _rows) r.toPeriod()];
    final problems = validatePeriods(periods, max: config.periodsMax, labelMax: config.periodLabelMax);
    if (problems.isNotEmpty) {
      setState(() => _clientFields = problems);
      return;
    }
    final confirm = widget.confirm;
    if (confirm != null && !await confirm(context, periods)) return;
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSave(periods);
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, String> get _fields {
    if (_clientFields.isNotEmpty) return _clientFields;
    final e = _error;
    return e is AppError ? e.fields : const {};
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final config = ref.watch(appConfigProvider);
    final fields = _fields;
    final errorStyle = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error);
    final e = _error;
    final extra = e is AppError ? widget.errorNote?.call(l10n, e) : null;
    final top = fields['periods'];
    return UPage(
      leading: UIconButton(
        key: const ValueKey('period-editor-close'),
        tooltip: l10n.cancel,
        icon: AppIcons.x,
        onPressed: () => Navigator.of(context).pop(false),
      ),
      title: Text(widget.title),
      actions: [UButton.quiet(key: const ValueKey('period-editor-save'), onPressed: _busy ? null : _save, label: Text(l10n.save))],
      body: PageInsets(
        width: PageWidth.form,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32).clearOfBottom(context),
        builder: (context, padding) => ListView(
          key: const ValueKey('period-editor'),
          padding: padding,
          children: [
            if (_busy) const UProgressBar(),
            if (widget.note != null) ...[Text(widget.note!, style: theme.textTheme.bodyMedium), const SizedBox(height: 8)],
            Text(l10n.periodEditorHint(config.periodLabelMax), style: theme.textTheme.bodyMedium),
            if (widget.templates.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final t in widget.templates)
                    UChip(
                      key: ValueKey('period-template-${t.id}'),
                      icon: AppIcons.copy,
                      label: t.label,
                      showCheck: false,
                      onSelected: _busy ? null : (_) => _useTemplate(t),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            for (var i = 0; i < _rows.length; i++)
              _PeriodRow(
                key: _rows[i].key,
                index: i,
                row: _rows[i],
                count: _rows.length,
                enabled: !_busy,
                fields: fields,
                errorStyle: errorStyle,
                onLabel: () => _edit(() {}),
                onPickStart: () => _pickTime(i, start: true),
                onPickEnd: () => _pickTime(i, start: false),
                onMove: (by) => _move(i, by),
                onRemove: () => _remove(i),
              ),
            if (top != null || extra != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  [if (top != null) ErrorCodeMapper.field(l10n, top), ?extra].join('\n'),
                  key: const ValueKey('period-editor-error'),
                  style: errorStyle,
                ),
              ),
            Row(
              children: [
                UButton.quiet(
                  key: const ValueKey('period-add'),
                  icon: AppIcons.plus,
                  label: Text(l10n.periodAdd),
                  onPressed: _busy || _rows.length >= config.periodsMax ? null : _add,
                ),
                if (_rows.length >= config.periodsMax)
                  Text(l10n.periodsMax(config.periodsMax), key: const ValueKey('periods-max'), style: theme.textTheme.bodyMedium),
              ],
            ),
            const SizedBox(height: 8),
            ErrorBanner(error: _error),
          ],
        ),
      ),
    );
  }
}

class _PeriodRow extends StatelessWidget {
  const _PeriodRow({
    super.key,
    required this.index,
    required this.row,
    required this.count,
    required this.enabled,
    required this.fields,
    required this.errorStyle,
    required this.onLabel,
    required this.onPickStart,
    required this.onPickEnd,
    required this.onMove,
    required this.onRemove,
  });

  final int index;
  final _Row row;
  final int count;
  final bool enabled;
  final Map<String, String> fields;
  final TextStyle? errorStyle;
  final VoidCallback onLabel;
  final VoidCallback onPickStart;
  final VoidCallback onPickEnd;
  final ValueChanged<int> onMove;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final i = index;
    String? f(String name) => fields['periods.$i.$name'];
    final rowErrors = [
      // `code` has no field of its own: a clash of codes shows on the row.
      for (final k in [f('label'), f('code'), f('start_time'), f('end_time'), fields['periods.$i']])
        if (k != null) ErrorCodeMapper.field(l10n, k),
    ];
    return UObjectCard(
      key: ValueKey('period-row-$i'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
      frame: rowErrors.isEmpty ? null : context.appColors.danger,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 72,
                child: UTextField(
                  key: ValueKey('period-label-$i'),
                  controller: row.label,
                  enabled: enabled,
                  onChanged: (_) => onLabel(),
                  label: l10n.periodLabel,
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: UFieldLabelRoom(
                  label: l10n.periodLabel,
                  child: Row(
                    children: [
                      UButton.quiet(
                        key: ValueKey('period-start-$i'),
                        compact: true,
                        onPressed: enabled ? onPickStart : null,
                        label: Semantics(label: l10n.periodStart, child: Text(hhmmOf(row.start))),
                      ),
                      // Chrome separator between controls: never selectable, never I-beam.
                      const SelectionContainer.disabled(child: Text('–')),
                      UButton.quiet(
                        key: ValueKey('period-end-$i'),
                        compact: true,
                        onPressed: enabled ? onPickEnd : null,
                        label: Semantics(label: l10n.periodEnd, child: Text(hhmmOf(row.end))),
                      ),
                      const Spacer(),
                      UIconButton(
                        key: ValueKey('period-up-$i'),
                        compact: true,
                        tooltip: l10n.moveUp,
                        icon: AppIcons.arrowUp,
                        onPressed: enabled && i > 0 ? () => onMove(-1) : null,
                      ),
                      UIconButton(
                        key: ValueKey('period-down-$i'),
                        compact: true,
                        tooltip: l10n.moveDown,
                        icon: AppIcons.arrowDown,
                        onPressed: enabled && i < count - 1 ? () => onMove(1) : null,
                      ),
                      UIconButton(
                        key: ValueKey('period-remove-$i'),
                        compact: true,
                        tooltip: l10n.periodRemove,
                        icon: AppIcons.trash2,
                        onPressed: enabled ? onRemove : null,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (rowErrors.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 8),
              child: Text(rowErrors.join('\n'), key: ValueKey('period-error-$i'), style: errorStyle),
            ),
        ],
      ),
    );
  }
}

/// Read-only table: one line per period, "Period 1  08:10–09:00".
class PeriodTableList extends StatelessWidget {
  const PeriodTableList({super.key, required this.periods, this.highlight});
  final List<ClassPeriod> periods;

  /// Index shown highlighted (e.g. the current period), or null.
  final int? highlight;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < periods.length; i++)
          Container(
            key: ValueKey('period-view-$i'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            color: i == highlight ? context.appColors.accentSoft : null,
            child: Row(
              children: [
                SizedBox(width: 96, child: Text(periodName(l10n, periods[i].label))),
                Text('${periods[i].startTime}–${periods[i].endTime}'),
              ],
            ),
          ),
      ],
    );
  }
}

/// "14 periods, 08:10–22:00".
String periodSummary(AppLocalizations l, List<ClassPeriod> periods) =>
    periods.isEmpty ? '' : l.periodsSummary(periods.length, periods.first.startTime, periods.last.endTime);

/// Source and size of a table, with the periods behind an expandable row.
class PeriodTableOverview extends StatelessWidget {
  const PeriodTableOverview({super.key, required this.table, this.sourceText});
  final PeriodTable table;

  /// Replaces the plain source label (e.g. "School default (not customized yet)").
  final String? sourceText;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UExpander(
      key: const ValueKey('period-overview'),
      title: Text(sourceText ?? l10n.periodsSource(periodSourceLabel(l10n, table.source)), key: const ValueKey('period-source')),
      subtitle: Text(periodSummary(l10n, table.periods)),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: PeriodTableList(periods: table.periods),
        ),
      ],
    );
  }
}
