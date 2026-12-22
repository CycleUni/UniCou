import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import 'alert_models.dart';
import 'alerts_repository.dart';

String alertRuleLabel(AppLocalizations l10n, String rule) => switch (rule) {
  'consecutive_absence' => l10n.alertRuleConsecutiveAbsence,
  'absence_rate' => l10n.alertRuleAbsenceRate,
  'answer_rate' => l10n.alertRuleAnswerRate,
  'grade' => l10n.alertRuleGrade,
  'overdue_homework' => l10n.alertRuleOverdueHomework,
  _ => rule,
};

String _fieldLabel(AppLocalizations l10n, String rule, String field) => switch ((rule, field)) {
  ('consecutive_absence', _) => l10n.alertFieldConsecutiveCount,
  ('absence_rate', 'percent') => l10n.alertFieldAbsencePercent,
  ('absence_rate', _) => l10n.alertFieldMinSheets,
  ('answer_rate', 'recent') => l10n.alertFieldRecent,
  ('answer_rate', _) => l10n.alertFieldAnswerPercent,
  ('grade', _) => l10n.alertFieldGradeBelow,
  _ => l10n.alertFieldOverdueCount,
};

/// T-ALT-01: course switch, each rule's switch and thresholds, the course's department. Returns the saved settings.
Future<AlertSettings?> showAlertSettingsDialog(BuildContext context, {required String courseId, required AlertSettings settings}) =>
    showUDialog<AlertSettings>(
      context: context,
      builder: (_) => _AlertSettingsDialog(courseId: courseId, initial: settings),
    );

class _AlertSettingsDialog extends ConsumerStatefulWidget {
  const _AlertSettingsDialog({required this.courseId, required this.initial});
  final String courseId;
  final AlertSettings initial;

  @override
  ConsumerState<_AlertSettingsDialog> createState() => _AlertSettingsDialogState();
}

class _AlertSettingsDialogState extends ConsumerState<_AlertSettingsDialog> {
  late bool _enabled = widget.initial.enabled;
  late final Map<String, bool> _on = {for (final r in alertRules) r: widget.initial.rules[r]!.enabled};
  late final Map<String, TextEditingController> _fields = {
    for (final r in alertRules)
      for (final f in alertRuleFields[r]!.keys) '$r.$f': TextEditingController(text: '${widget.initial.rules[r]!.values[f]}'),
  };
  late final _department = TextEditingController(text: widget.initial.department ?? '');
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    _department.dispose();
    super.dispose();
  }

  bool _inRange(String rule, String field) {
    final (_, min, max) = alertRuleFields[rule]![field]!;
    final v = int.tryParse(_fields['$rule.$field']!.text);
    return v != null && v >= min && v <= max;
  }

  bool get _valid => alertRules.every((r) => alertRuleFields[r]!.keys.every((f) => _inRange(r, f)));

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await ref
          .read(alertsRepositoryProvider)
          .saveSettings(
            widget.courseId,
            AlertSettings(
              enabled: _enabled,
              rules: {
                for (final r in alertRules)
                  r: AlertRuleConfig(
                    enabled: _on[r]!,
                    values: {for (final f in alertRuleFields[r]!.keys) f: int.parse(_fields['$r.$f']!.text)},
                  ),
              },
              department: _department.text.trim(),
              rev: widget.initial.rev,
            ),
          );
      if (!mounted) return;
      toast.show(l10n.alertSettingsSaved);
      Navigator.of(context).pop(saved);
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
    final c = context.appColors;
    return UDialog(
      title: Text(l10n.alertsSettings),
      scrollable: true,
      maxWidth: 520,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ErrorBanner(error: _error),
          USwitchRow(
            key: const ValueKey('alert-enabled'),
            padding: EdgeInsets.zero,
            title: Text(l10n.alertSettingsEnabled),
            subtitle: Text(l10n.alertSettingsDaily),
            value: _enabled,
            onChanged: _busy ? null : (v) => setState(() => _enabled = v),
          ),
          for (final r in alertRules) ...[
            const SizedBox(height: 12),
            USwitchRow(
              key: ValueKey('alert-rule-$r'),
              padding: EdgeInsets.zero,
              title: Text(alertRuleLabel(l10n, r)),
              value: _on[r]!,
              onChanged: _busy || !_enabled ? null : (v) => setState(() => _on[r] = v),
            ),
            Row(
              children: [
                for (final f in alertRuleFields[r]!.keys) ...[
                  if (f != alertRuleFields[r]!.keys.first) const SizedBox(width: 12),
                  Expanded(
                    child: UTextField(
                      key: ValueKey('alert-field-$r-$f'),
                      controller: _fields['$r.$f'],
                      enabled: !_busy && _enabled && _on[r]!,
                      label: _fieldLabel(l10n, r, f),
                      suffixText: f == 'percent' ? '%' : null,
                      error: _inRange(r, f) ? null : '${alertRuleFields[r]![f]!.$2}～${alertRuleFields[r]![f]!.$3}',
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ],
            ),
          ],
          const SizedBox(height: 16),
          UTextField(
            key: const ValueKey('alert-department'),
            controller: _department,
            enabled: !_busy,
            label: l10n.alertDepartment,
            maxLength: 60,
          ),
          const SizedBox(height: 8),
          Text(l10n.alertsPrivacyNote, style: theme.textTheme.bodyMedium?.copyWith(color: c.muted)),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        SubmitButton(key: const ValueKey('alert-settings-save'), label: l10n.save, busy: _busy, onPressed: _valid ? _save : null),
      ],
    );
  }
}
