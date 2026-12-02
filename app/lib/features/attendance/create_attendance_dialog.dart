import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/platform/location.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';
import 'location_problem_text.dart';
import 'show_on_home_switch.dart';

/// T-ATT-01～04: start a sheet. Quick and GPS open at once; GPS first reads the teacher's position as
/// the circle centre (D-03). Manual creates a closed sheet to mark by hand.
Future<AttendanceSheet?> showCreateAttendanceDialog(BuildContext context, {required String courseId}) => showDialog<AttendanceSheet>(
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
  late final _onTime = TextEditingController(text: '${_cfg.attOnTimeMinDefault}');
  late final _late = TextEditingController(text: '${_cfg.attLateMinDefault}');
  late double _radius = _cfg.gpsRadiusDefault.toDouble();
  bool _recordLate = true;
  bool _codeRequired = false;
  late bool _showOnHome = initialShowOnHome(ref);
  bool _busy = false;
  Object? _error;
  LocationProblem? _locationProblem;

  @override
  void dispose() {
    _onTime.dispose();
    _late.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
      _locationProblem = null;
    });
    try {
      GeoPoint? center;
      if (_mode == 'gps') center = await ref.read(locationServiceProvider).current();
      final sheet = await ref
          .read(attendanceRepositoryProvider)
          .create(
            widget.courseId,
            mode: _mode,
            onTimeMin: int.tryParse(_onTime.text) ?? _cfg.attOnTimeMinDefault,
            lateMin: int.tryParse(_late.text) ?? _cfg.attLateMinDefault,
            recordLate: _recordLate,
            codeRequired: _mode != 'manual' && _codeRequired,
            radiusM: _mode == 'gps' ? _radius.round() : null,
            center: center,
            showOnHome: _showOnHome,
          );
      rememberShowOnHome(ref, _showOnHome);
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
    return AlertDialog(
      title: Text(l10n.attStart),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<String>(
                segments: [
                  for (final m in const ['quick', 'gps', 'manual']) ButtonSegment(value: m, label: Text(attModeLabel(l10n, m))),
                ],
                selected: {_mode},
                onSelectionChanged: _busy ? null : (s) => setState(() => _mode = s.first),
              ),
              const SizedBox(height: 8),
              Text(switch (_mode) {
                'gps' => l10n.attModeGpsHint,
                'manual' => l10n.attModeManualHint,
                _ => l10n.attModeQuickHint,
              }, style: Theme.of(context).textTheme.bodySmall),
              if (timed) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('on-time-min'),
                        controller: _onTime,
                        enabled: !_busy,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: InputDecoration(
                          labelText: l10n.attOnTimeMin,
                          suffixText: l10n.minutesUnit,
                          errorText: err('on_time_min'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        key: const ValueKey('late-min'),
                        controller: _late,
                        enabled: !_busy,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: InputDecoration(labelText: l10n.attLateMin, suffixText: l10n.minutesUnit, errorText: err('late_min')),
                      ),
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _recordLate,
                  onChanged: _busy ? null : (v) => setState(() => _recordLate = v),
                  title: Text(l10n.attRecordLate),
                ),
                SwitchListTile(
                  key: const ValueKey('code-required'),
                  contentPadding: EdgeInsets.zero,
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
                Slider(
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
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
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
