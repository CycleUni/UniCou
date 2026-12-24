import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/interceptors/idempotency.dart' show CreateKey;
import '../../core/platform/location.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import 'attendance_defaults.dart';
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';
import 'location_problem_text.dart';
import 'show_on_home_switch.dart';

/// T-ATT-01–04: start a sheet. Quick and GPS open at once; GPS first reads the teacher's position as
/// the circle center (D-03). Manual creates a closed sheet to mark by hand.
Future<AttendanceSheet?> showCreateAttendanceDialog(BuildContext context, {required String courseId}) => showUDialog<AttendanceSheet>(
  context: context,
  builder: (_) => _CreateAttendanceDialog(courseId: courseId),
);

class _CreateAttendanceDialog extends ConsumerStatefulWidget {
  const _CreateAttendanceDialog({required this.courseId});
  final String courseId;

  @override
  ConsumerState<_CreateAttendanceDialog> createState() => _CreateAttendanceDialogState();
}

class _CreateAttendanceDialogState extends ConsumerState<_CreateAttendanceDialog> {
  String _mode = 'quick';
  late final AppConfig _cfg = ref.read(appConfigProvider);
  late final AttendanceDefaults _defaults = initialAttendanceDefaults(ref);
  late final _onTime = TextEditingController(text: '${_defaults.onTimeMin ?? _cfg.attOnTimeMinDefault}');
  late final _late = TextEditingController(text: '${_defaults.lateMin ?? _cfg.attLateMinDefault}');
  late double _radius = _cfg.gpsRadiusDefault.toDouble();
  late bool _recordLate = _defaults.recordLate;
  late bool _codeRequired = _defaults.codeRequired;
  late bool _showOnHome = initialShowOnHome(ref);
  bool _busy = false;
  Object? _error;
  LocationProblem? _locationProblem;

  /// D30: held for the form's lifetime; a manual retry reuses it, success rotates it.
  final _createKey = CreateKey();

  /// Tried to open with a field left empty.
  bool _checked = false;

  String? _missing(TextEditingController c) =>
      _checked && int.tryParse(c.text) == null ? AppLocalizations.of(context).attMinutesRequired : null;

  @override
  void dispose() {
    _onTime.dispose();
    _late.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    // An emptied field is not the default: say so instead of opening with minutes nobody typed.
    if (_mode != 'manual' && (int.tryParse(_onTime.text) == null || int.tryParse(_late.text) == null)) {
      setState(() => _checked = true);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _locationProblem = null;
    });
    try {
      GeoPoint? center;
      if (_mode == 'gps') center = await ref.read(locationServiceProvider).current();
      final onTimeMin = int.tryParse(_onTime.text) ?? _cfg.attOnTimeMinDefault;
      final lateMin = int.tryParse(_late.text) ?? _cfg.attLateMinDefault;
      final codeRequired = _mode != 'manual' && _codeRequired;
      final sheet = await ref
          .read(attendanceRepositoryProvider)
          .create(
            widget.courseId,
            mode: _mode,
            onTimeMin: onTimeMin,
            lateMin: lateMin,
            recordLate: _recordLate,
            codeRequired: codeRequired,
            radiusM: _mode == 'gps' ? _radius.round() : null,
            center: center,
            showOnHome: _showOnHome,
            idempotencyKey: _createKey.value,
          );
      _createKey.rotate();
      rememberShowOnHome(ref, _showOnHome);
      if (_mode != 'manual') {
        rememberAttendanceDefaults(
          ref,
          AttendanceDefaults(onTimeMin: onTimeMin, lateMin: lateMin, recordLate: _recordLate, codeRequired: codeRequired),
        );
      }
      if (mounted) Navigator.of(context).pop(sheet);
    } on LocationException catch (e) {
      if (mounted) setState(() => _locationProblem = e.problem);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    String? err(String f) => ErrorCodeMapper.fieldError(l10n, _error, f);
    final timed = _mode != 'manual';
    return UDialog(
      title: Text(l10n.attStart),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              USegmented<String>(
                segments: [
                  for (final m in const ['quick', 'gps', 'manual']) USegment(value: m, label: attModeLabel(l10n, m)),
                ],
                selected: _mode,
                onChanged: _busy ? null : (m) => setState(() => _mode = m),
              ),
              const SizedBox(height: 8),
              Text(switch (_mode) {
                'gps' => l10n.attModeGpsHint,
                'manual' => l10n.attModeManualHint,
                _ => l10n.attModeQuickHint,
              }, style: Theme.of(context).textTheme.bodyMedium),
              if (timed) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: UTextField(
                        key: const ValueKey('on-time-min'),
                        controller: _onTime,
                        enabled: !_busy,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        label: l10n.attOnTimeMin,
                        suffixText: l10n.minutesUnit,
                        onChanged: _checked ? (_) => setState(() {}) : null,
                        error: _missing(_onTime) ?? err('on_time_min'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: UTextField(
                        key: const ValueKey('late-min'),
                        controller: _late,
                        enabled: !_busy,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        label: l10n.attLateMin,
                        suffixText: l10n.minutesUnit,
                        onChanged: _checked ? (_) => setState(() {}) : null,
                        error: _missing(_late) ?? err('late_min'),
                      ),
                    ),
                  ],
                ),
                USwitchRow(
                  padding: EdgeInsets.zero,
                  value: _recordLate,
                  onChanged: _busy ? null : (v) => setState(() => _recordLate = v),
                  title: Text(l10n.attRecordLate),
                ),
                USwitchRow(
                  key: const ValueKey('code-required'),
                  padding: EdgeInsets.zero,
                  value: _codeRequired,
                  onChanged: _busy ? null : (v) => setState(() => _codeRequired = v),
                  title: Text(l10n.attCodeRequired),
                  subtitle: Text(l10n.attCodeRequiredHint),
                ),
                // Manual sheets are closed on creation and never open for check-in, so they have no Home entry.
                ShowOnHomeSwitch(value: _showOnHome, onChanged: _busy ? null : (v) => setState(() => _showOnHome = v)),
              ],
              if (_mode == 'gps') ...[
                Text(l10n.attRadius(_radius.round())),
                USlider(
                  key: const ValueKey('radius'),
                  value: _radius,
                  min: _cfg.gpsRadiusMin.toDouble(),
                  max: _cfg.gpsRadiusMax.toDouble(),
                  divisions: ((_cfg.gpsRadiusMax - _cfg.gpsRadiusMin) / 10).round(),
                  label: '${_radius.round()} m',
                  onChanged: _busy ? null : (v) => setState(() => _radius = v),
                ),
              ],
              if (_locationProblem != null) LocationProblemText(problem: _locationProblem!),
              ErrorBanner(error: _error),
            ],
          ),
        ),
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        SubmitButton(
          key: const ValueKey('create-attendance'),
          label: _mode == 'manual' ? l10n.attCreateManual : l10n.attOpenNow,
          busy: _busy,
          onPressed: _create,
        ),
      ],
    );
  }
}
