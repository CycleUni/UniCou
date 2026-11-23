import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/platform/device_id.dart';
import '../../core/platform/location.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/empty_view.dart';
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';
import 'live_banner.dart';
import 'location_problem_text.dart';

/// Online unless connectivity_plus says otherwise (no offline check-in, SDD §16.8).
final onlineProvider = StreamProvider<bool>((ref) async* {
  yield true;
  yield* ref.watch(connectivityChangesProvider).map((r) => !r.contains(ConnectivityResult.none));
});

/// Retry delays for network / 5xx failures, same Idempotency-Key every time (SDD §16.8).
const checkInRetryDelays = [Duration(seconds: 1), Duration(seconds: 2), Duration(seconds: 4)];

/// S-ATT-01/02: the open sheet, location (GPS mode), the code (when required), and the result.
class CheckInPage extends ConsumerWidget {
  const CheckInPage({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final live = ref.watch(liveProvider(courseId));
    final sheet = live.openAttendance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LiveBanner(state: live),
        Expanded(
          child: sheet == null
              ? (live.synced
                    ? EmptyView(
                        key: const ValueKey('no-open-attendance'),
                        icon: Icons.event_available_outlined,
                        message: l10n.attNoneOpen,
                        // S-ATT-03: nothing to sign — the history is the useful thing here.
                        action: FilledButton.tonalIcon(
                          key: const ValueKey('my-attendance'),
                          onPressed: () => context.push('/courses/$courseId/attendance/mine'),
                          icon: const Icon(Icons.history),
                          label: Text(l10n.myAttendance),
                        ),
                      )
                    : const Center(child: CircularProgressIndicator()))
              : _CheckInCard(key: ValueKey('checkin-${sheet.id}'), courseId: courseId, sheet: sheet, offsetMs: live.offsetMs),
        ),
        if (sheet != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Center(
              child: TextButton.icon(
                key: const ValueKey('my-attendance'),
                onPressed: () => context.push('/courses/$courseId/attendance/mine'),
                icon: const Icon(Icons.history),
                label: Text(l10n.myAttendance),
              ),
            ),
          ),
      ],
    );
  }
}

class _CheckInCard extends ConsumerStatefulWidget {
  const _CheckInCard({super.key, required this.courseId, required this.sheet, required this.offsetMs});
  final String courseId;
  final LiveAttendance sheet;
  final int offsetMs;

  @override
  ConsumerState<_CheckInCard> createState() => _CheckInCardState();
}

class _CheckInCardState extends ConsumerState<_CheckInCard> {
  final _code = TextEditingController();
  CheckInResult? _result;
  Object? _error;
  LocationProblem? _locationProblem;
  bool _busy = false;
  bool _locating = false;

  /// One key (and the position it was sent with) per check-in attempt, reused on every retry so a resend
  /// can never record twice or mismatch its body hash.
  String? _key;
  GeoPoint? _position;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  bool get _pastDeadline => DateTime.now().millisecondsSinceEpoch + widget.offsetMs > widget.sheet.closesAt;

  Future<void> _submit() async {
    final s = widget.sheet;
    setState(() {
      _busy = true;
      _error = null;
      _locationProblem = null;
    });
    try {
      if (s.mode == 'gps' && _position == null) {
        setState(() => _locating = true);
        try {
          _position = await ref.read(locationServiceProvider).current();
        } finally {
          if (mounted) setState(() => _locating = false);
        }
      }
      final key = _key ??= const Uuid().v7();
      final repo = ref.read(attendanceRepositoryProvider);
      final deviceId = ref.read(deviceIdProvider);
      for (var attempt = 0; ; attempt++) {
        try {
          final r = await repo.checkIn(
            s.id,
            idempotencyKey: key,
            deviceId: deviceId,
            position: _position,
            code: s.codeRequired ? _code.text.trim() : null,
          );
          if (!mounted) return;
          setState(() {
            _result = r;
            _key = null;
            _position = null;
          });
          ref
              .read(liveProvider(widget.courseId).notifier)
              .recordMyCheckIn(s.id, MyCheckIn(status: r.status, checkedInAt: r.checkedInAt, gpsFlag: r.gpsFlag));
          return;
        } on AppError catch (e) {
          final transient = e.isUnavailable || (e.status ?? 0) >= 500;
          if (!transient || attempt >= checkInRetryDelays.length || _pastDeadline) rethrow;
          await Future<void>.delayed(checkInRetryDelays[attempt]);
          if (!mounted) return;
        }
      }
    } on LocationException catch (e) {
      if (mounted) setState(() => _locationProblem = e.problem);
    } on Object catch (e) {
      if (mounted) {
        setState(() => _error = e is AppError && e.isUnavailable && _pastDeadline ? const AppError(code: 'live.errTimeUp') : e);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = widget.sheet;
    final online = ref.watch(onlineProvider).value ?? true;
    final mine = _result == null
        ? s.mine
        : MyCheckIn(status: _result!.status, checkedInAt: _result!.checkedInAt, gpsFlag: _result!.gpsFlag);
    final done = mine?.checkedIn ?? false;
    final codeOk = !s.codeRequired || RegExp(r'^\d{6}$').hasMatch(_code.text);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(s.title.isEmpty ? attModeLabel(l10n, s.mode) : s.title, textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              if (s.isOpen && !done)
                Column(
                  children: [
                    Countdown(endsAt: s.closesAt, offsetMs: widget.offsetMs, style: theme.textTheme.displaySmall),
                    Text(l10n.attOnTimeUntil(clockTime(s.onTimeUntil))),
                  ],
                ),
              const SizedBox(height: 16),
              if (done)
                _Result(mine: mine!)
              else if (!s.isOpen)
                Text(l10n.err_attendance_errClosed, key: const ValueKey('attendance-closed'), textAlign: TextAlign.center)
              else ...[
                if (s.codeRequired)
                  TextField(
                    key: const ValueKey('attend-code'),
                    controller: _code,
                    enabled: !_busy,
                    textAlign: TextAlign.center,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: theme.textTheme.headlineSmall?.copyWith(letterSpacing: 8),
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(labelText: l10n.attCode, errorText: ErrorCodeMapper.fieldError(l10n, _error, 'code')),
                  ),
                if (s.mode == 'gps') Text(l10n.attGpsNotice, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
                if (_locationProblem != null) LocationProblemText(problem: _locationProblem!),
                ErrorBanner(error: _error),
                const SizedBox(height: 12),
                if (!online) Text(l10n.offlineNotice, key: const ValueKey('offline'), textAlign: TextAlign.center),
                SubmitButton(
                  key: const ValueKey('check-in'),
                  label: _locating ? l10n.attLocating : l10n.attCheckIn,
                  busy: _busy,
                  onPressed: online && codeOk ? _submit : null,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Result extends StatelessWidget {
  const _Result({required this.mine});
  final MyCheckIn mine;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final suspicious = mine.gpsFlag == 'out_of_range' || mine.gpsFlag == 'low_accuracy';
    return Column(
      key: const ValueKey('check-in-result'),
      children: [
        Icon(Icons.check_circle, size: 64, color: statusColor(theme.colorScheme, mine.status)),
        const SizedBox(height: 8),
        Text(attStatusLabel(l10n, mine.status), style: theme.textTheme.headlineMedium),
        if (mine.checkedInAt != null) Text(l10n.attCheckedInAt(clockTime(mine.checkedInAt!))),
        if (suspicious) ...[
          const SizedBox(height: 8),
          Text(
            l10n.attSubmittedTeacherWillCheck,
            key: const ValueKey('gps-pending'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: suspiciousColor),
          ),
        ],
      ],
    );
  }
}
