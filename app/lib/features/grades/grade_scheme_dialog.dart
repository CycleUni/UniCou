import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import 'grade_models.dart';
import 'grades_repository.dart';

String gradeComponentLabel(AppLocalizations l10n, String key) => switch (key) {
  'attendance' => l10n.gradeCompAttendance,
  'answer_rate' => l10n.statsAnswerRate,
  'correct_rate' => l10n.statsCorrectRate,
  'exam' => l10n.gradeCompExam,
  'homework' => l10n.gradeCompHomework,
  'peer' => l10n.gradeCompPeer,
  _ => key,
};

/// Credit steps offered for late / leave (a saved value off the steps is kept as its own option).
const _creditSteps = [0, 25, 50, 75, 100];

/// T-GRD-08: weights (summing to 100), late / leave credit and student visibility. Returns the saved scheme.
Future<GradeScheme?> showGradeSchemeDialog(BuildContext context, {required String courseId, required GradeScheme scheme}) =>
    showUDialog<GradeScheme>(
      context: context,
      builder: (_) => _GradeSchemeDialog(courseId: courseId, initial: scheme),
    );

class _GradeSchemeDialog extends ConsumerStatefulWidget {
  const _GradeSchemeDialog({required this.courseId, required this.initial});
  final String courseId;
  final GradeScheme initial;

  @override
  ConsumerState<_GradeSchemeDialog> createState() => _GradeSchemeDialogState();
}

class _GradeSchemeDialogState extends ConsumerState<_GradeSchemeDialog> {
  late final _weights = {for (final k in gradeComponents) k: TextEditingController(text: '${widget.initial.weights[k] ?? 0}')};
  late int _late = widget.initial.lateCredit;
  late int? _leave = widget.initial.leaveCredit;
  late bool _visible = widget.initial.visibleToStudents;
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    for (final c in _weights.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, int> get _values => {for (final e in _weights.entries) e.key: int.tryParse(e.value.text) ?? 0};
  int get _total => _values.values.fold(0, (a, b) => a + b);

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await ref
          .read(gradesRepositoryProvider)
          .saveScheme(
            widget.courseId,
            GradeScheme(weights: _values, lateCredit: _late, leaveCredit: _leave, visibleToStudents: _visible, rev: widget.initial.rev),
          );
      if (!mounted) return;
      toast.show(l10n.gradeSchemeSaved);
      Navigator.of(context).pop(saved);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<USelectOption<int?>> _creditOptions(int? current, {String? noneLabel}) => [
    if (noneLabel != null) USelectOption<int?>(null, noneLabel),
    for (final v in {..._creditSteps, ?current}.toList()..sort()) USelectOption<int?>(v, '$v%'),
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final total = _total;
    return UDialog(
      title: Text(l10n.gradeSettings),
      scrollable: true,
      maxWidth: 480,
      content: UFormColumn(
        children: [
          if (ErrorBanner.shows(_error)) ErrorBanner(error: _error),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, box) {
                  final cols = box.maxWidth >= 400 ? 3 : 2;
                  final w = (box.maxWidth - 12 * (cols - 1)) / cols;
                  return Wrap(
                    spacing: 12,
                    runSpacing: AppSpacing.lg,
                    children: [
                      for (final k in gradeComponents)
                        SizedBox(
                          width: w,
                          child: UTextField(
                            key: ValueKey('grade-weight-$k'),
                            controller: _weights[k],
                            enabled: !_busy,
                            label: gradeComponentLabel(l10n, k),
                            suffixText: '%',
                            keyboardType: TextInputType.number,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: AppSpacing.sm),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Text(
                  l10n.gradeWeightTotal(total),
                  key: const ValueKey('grade-weight-total'),
                  style: theme.textTheme.labelLarge?.copyWith(color: total == 100 ? null : theme.colorScheme.error),
                ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: USelect<int?>(
                  key: const ValueKey('grade-late'),
                  label: l10n.attLate,
                  value: _late,
                  options: _creditOptions(_late),
                  onChanged: _busy ? null : (v) => setState(() => _late = v ?? 0),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: USelect<int?>(
                  key: const ValueKey('grade-leave'),
                  label: l10n.attLeave,
                  value: _leave,
                  options: _creditOptions(_leave, noneLabel: l10n.gradeLeaveExcluded),
                  onChanged: _busy ? null : (v) => setState(() => _leave = v),
                ),
              ),
            ],
          ),
          USwitchRow(
            key: const ValueKey('grade-visible'),
            title: Text(l10n.gradeVisibleToStudents),
            value: _visible,
            onChanged: _busy ? null : (v) => setState(() => _visible = v),
          ),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        SubmitButton(key: const ValueKey('grade-save'), label: l10n.save, busy: _busy, onPressed: total == 100 ? _save : null),
      ],
    );
  }
}
