import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../activities/activities_repository.dart';
import 'numeric.dart';

/// POLICY.NUMERIC_VARIABLES_MAX.
const _maxVariables = 8;

class NumericVariableDraft {
  NumericVariableDraft({String name = '', num min = 1, num max = 10, num step = 1, num decimals = 0})
    : name = TextEditingController(text: name),
      min = TextEditingController(text: formatNumber(min)),
      max = TextEditingController(text: formatNumber(max)),
      step = TextEditingController(text: formatNumber(step)),
      decimals = TextEditingController(text: formatNumber(decimals));

  final TextEditingController name, min, max, step, decimals;
  final Key key = UniqueKey();

  List<TextEditingController> get all => [name, min, max, step, decimals];

  /// Text that is not a number goes as it is: the server says which field is wrong.
  Map<String, Object> toJson() {
    Object read(TextEditingController c) => parseNumber(c.text) ?? c.text;
    return {
      'name': name.text.trim(),
      'min': read(min),
      'max': read(max),
      'step': read(step),
      'decimals': int.tryParse(decimals.text.trim()) ?? decimals.text,
    };
  }
}

/// The definition being edited: variables, answer formula and tolerance.
class NumericDraft {
  NumericDraft([Map<String, dynamic>? json]) {
    for (final v in (json?['variables'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>()) {
      variables.add(
        NumericVariableDraft(
          name: v['name'] as String? ?? '',
          min: v['min'] as num? ?? 0,
          max: v['max'] as num? ?? 0,
          step: v['step'] as num? ?? 1,
          decimals: v['decimals'] as num? ?? 0,
        ),
      );
    }
    if (json == null) variables.add(NumericVariableDraft(name: 'a'));
    formula.text = json?['formula'] as String? ?? '';
    final t = json?['tolerance'] as Map<String, dynamic>?;
    relative = t?['mode'] == 'rel';
    final value = t?['value'] as num? ?? 0;
    // A relative tolerance is typed in percent.
    tolerance.text = formatNumber(relative ? double.parse((value * 100).toStringAsPrecision(12)) : value);
  }

  final List<NumericVariableDraft> variables = [];
  final TextEditingController formula = TextEditingController();
  final TextEditingController tolerance = TextEditingController();
  bool relative = false;

  Map<String, dynamic> toJson() {
    final t = parseNumber(tolerance.text);
    return {
      'variables': [for (final v in variables) v.toJson()],
      'formula': formula.text.trim(),
      'tolerance': {'mode': relative ? 'rel' : 'abs', 'value': t == null ? tolerance.text : (relative ? t / 100 : t)},
    };
  }

  void dispose() {
    formula.dispose();
    tolerance.dispose();
    for (final v in variables) {
      for (final c in v.all) {
        c.dispose();
      }
    }
  }
}

/// The first of the server's field errors under `prefix` (formula, tolerance or any variable).
String? numericError(AppLocalizations l10n, Object? error, String prefix) {
  final keys = [
    prefix,
    '$prefix.formula',
    '$prefix.tolerance',
    '$prefix.tolerance.value',
    '$prefix.variables',
    for (var i = 0; i < _maxVariables; i++) ...[
      '$prefix.variables.$i',
      for (final f in ['name', 'min', 'max', 'step', 'decimals']) '$prefix.variables.$i.$f',
    ],
  ];
  for (final k in keys) {
    if (ErrorCodeMapper.fieldError(l10n, error, k) case final e?) return e;
  }
  return null;
}

class NumericEditor extends ConsumerStatefulWidget {
  const NumericEditor({
    super.key,
    required this.courseId,
    required this.draft,
    required this.prompt,
    required this.onChanged,
    this.enabled = true,
    this.error,
  });

  final String courseId;
  final NumericDraft draft;
  final TextEditingController prompt;
  final VoidCallback onChanged;
  final bool enabled;
  final String? error;

  @override
  ConsumerState<NumericEditor> createState() => _NumericEditorState();
}

class _NumericEditorState extends ConsumerState<NumericEditor> {
  List<NumericSample>? _samples;
  Object? _previewError;
  bool _busy = false;

  Future<void> _preview() async {
    setState(() {
      _busy = true;
      _previewError = null;
    });
    try {
      final s = await ref.read(activitiesRepositoryProvider).numericPreview(widget.courseId, widget.prompt.text, widget.draft.toJson());
      if (mounted) setState(() => _samples = s);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _samples = null;
          _previewError = e;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _changed() {
    // The samples on screen belong to the definition before this change.
    setState(() => _samples = null);
    widget.onChanged();
  }

  Widget _field(String key, TextEditingController c, String label, {double width = 88}) => SizedBox(
    width: width,
    child: UTextField(key: ValueKey(key), controller: c, enabled: widget.enabled, dense: true, label: label, onChanged: (_) => _changed()),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final d = widget.draft;
    final previewError = _previewError == null
        ? null
        : numericError(l10n, _previewError, 'numeric') ?? ErrorCodeMapper.describe(context, _previewError!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.numericEditorHint('{{a}}'), style: theme.textTheme.bodyMedium),
        for (final (i, v) in d.variables.indexed)
          UObjectCard(
            key: v.key,
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                _field('numeric-name-$i', v.name, l10n.numericName),
                _field('numeric-min-$i', v.min, l10n.numericMin),
                _field('numeric-max-$i', v.max, l10n.numericMax),
                _field('numeric-step-$i', v.step, l10n.numericStep),
                _field('numeric-decimals-$i', v.decimals, l10n.numericDecimals),
                UIconButton(
                  key: ValueKey('numeric-remove-$i'),
                  tooltip: l10n.numericRemoveVariable,
                  icon: AppIcons.trash2,
                  onPressed: widget.enabled
                      ? () {
                          d.variables.removeAt(i);
                          _changed();
                        }
                      : null,
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: UButton.quiet(
            key: const ValueKey('numeric-add'),
            icon: AppIcons.plus,
            onPressed: widget.enabled && d.variables.length < _maxVariables
                ? () {
                    final used = {for (final v in d.variables) v.name.text};
                    d.variables.add(
                      NumericVariableDraft(name: 'abcdfghk'.split('').firstWhere((n) => !used.contains(n), orElse: () => '')),
                    );
                    _changed();
                  }
                : null,
            label: Text(l10n.numericAddVariable),
          ),
        ),
        const SizedBox(height: 8),
        UTextField(
          key: const ValueKey('numeric-formula'),
          controller: d.formula,
          enabled: widget.enabled,
          boxed: true,
          label: l10n.numericFormula,
          helper: l10n.numericFormulaHint('+ - * / ^ ( ) sqrt abs ln log exp sin cos tan round floor ceil min max pi e'),
          onChanged: (_) => _changed(),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            _field('numeric-tolerance', d.tolerance, l10n.numericTolerance, width: 140),
            USegmented<bool>(
              key: const ValueKey('numeric-mode'),
              segments: [
                USegment(value: false, label: l10n.numericAbsolute),
                USegment(value: true, label: l10n.numericPercent),
              ],
              selected: d.relative,
              showIcons: false,
              onChanged: widget.enabled
                  ? (v) {
                      d.relative = v;
                      _changed();
                    }
                  : null,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: UButton.secondary(
            key: const ValueKey('numeric-preview'),
            icon: AppIcons.searchCheck,
            onPressed: _busy ? null : _preview,
            label: Text(l10n.numericPreview),
          ),
        ),
        if (_samples case final samples?)
          for (final (i, s) in samples.indexed)
            UObjectCard(
              key: ValueKey('numeric-sample-$i'),
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.prompt),
                  Text(l10n.numericExpected(formatNumber(s.answer)), style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
        if (previewError ?? widget.error case final e?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              e,
              key: const ValueKey('numeric-error'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }
}
