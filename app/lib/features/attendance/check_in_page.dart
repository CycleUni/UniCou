import 'dart:async';
import 'dart:math' as math;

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
import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/paper/paper.dart';
import '../../shared/widgets/countdown.dart';
import '../../shared/widgets/empty_view.dart';
import '../courses/courses_repository.dart';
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
    final history = TextButton.icon(
      key: const ValueKey('my-attendance'),
      onPressed: () => context.push('/courses/$courseId/attendance/mine'),
      icon: const Icon(Icons.history),
      label: Text(l10n.myAttendance),
    );
    // White paper page: the course shows as text, not as a colour wash.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LiveBanner(state: live),
        Expanded(
          child: ColoredBox(
            color: context.appColors.card,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                    child: Center(child: history),
                  ),
              ],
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
    final c = context.appColors;
    final s = widget.sheet;
    final online = ref.watch(onlineProvider).value ?? true;
    final mine = _result == null
        ? s.mine
        : MyCheckIn(status: _result!.status, checkedInAt: _result!.checkedInAt, gpsFlag: _result!.gpsFlag);
    final done = mine?.checkedIn ?? false;
    final codeOk = !s.codeRequired || RegExp(r'^\d{6}$').hasMatch(_code.text);
    final open = s.isOpen;
    final fieldError = ErrorCodeMapper.fieldError(l10n, _error, 'code');
    final courseTitle = ref.watch(courseProvider(widget.courseId)).value?.title;
    final sheetTitle = s.title.isEmpty ? attModeLabel(l10n, s.mode) : s.title;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (courseTitle != null && courseTitle.isNotEmpty)
                Text(courseTitle, style: theme.textTheme.labelLarge?.copyWith(color: c.muted, letterSpacing: 0.5)),
              const SizedBox(height: 2),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(l10n.attCheckIn, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        sheetTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(color: c.muted),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (done)
                _Result(mine: mine!)
              else if (!open)
                _Panel(
                  child: Row(
                    children: [
                      Icon(Icons.lock_clock_outlined, color: c.muted),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          l10n.err_attendance_errClosed,
                          key: const ValueKey('attendance-closed'),
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
                    ],
                  ),
                )
              else ...[
                _StatusPanel(sheet: s, offsetMs: widget.offsetMs),
                const SizedBox(height: 20),
                if (s.codeRequired) ...[
                  Text(l10n.attCode, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(l10n.attCodeEnterHint, style: theme.textTheme.bodySmall?.copyWith(color: c.muted)),
                  const SizedBox(height: 4),
                  _CodeBoxes(controller: _code, enabled: !_busy, onChanged: () => setState(() {})),
                  if (fieldError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline, size: 18, color: c.danger),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(fieldError, style: TextStyle(color: c.danger)),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 20),
                ],
                if (s.mode == 'gps')
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        Icon(Icons.location_on_outlined, size: 18, color: c.info),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(l10n.attGpsNotice, style: theme.textTheme.bodySmall?.copyWith(color: c.inkSoft)),
                        ),
                      ],
                    ),
                  ),
                if (_locationProblem != null) LocationProblemText(problem: _locationProblem!),
                ErrorBanner(error: _error),
                if (!online)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      l10n.offlineNotice,
                      key: const ValueKey('offline'),
                      style: TextStyle(color: c.danger),
                    ),
                  ),
                const SizedBox(height: 4),
                SizedBox(
                  height: 52,
                  child: SubmitButton(
                    key: const ValueKey('check-in'),
                    label: _locating ? l10n.attLocating : l10n.attCheckIn,
                    busy: _busy,
                    onPressed: online && codeOk ? _submit : null,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Rounded paper surface the page's blocks sit on.
class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.paper,
        border: Border.all(color: c.line),
        borderRadius: BorderRadius.circular(AppRadius.dialog),
      ),
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    );
  }
}

/// The open sheet at a glance: live tag and on-time deadline, a large countdown, and the time-left bar
/// (green while still on time, amber once only "late" is left).
class _StatusPanel extends StatelessWidget {
  const _StatusPanel({required this.sheet, required this.offsetMs});
  final LiveAttendance sheet;
  final int offsetMs;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _LiveTag(endsAt: sheet.closesAt, offsetMs: offsetMs),
              const Spacer(),
              Icon(Icons.schedule, size: 16, color: c.muted),
              const SizedBox(width: 4),
              Text(l10n.attOnTimeUntil(clockTime(sheet.onTimeUntil)), style: theme.textTheme.bodySmall?.copyWith(color: c.inkSoft)),
            ],
          ),
          const SizedBox(height: 12),
          Center(
            child: Countdown(endsAt: sheet.closesAt, offsetMs: offsetMs, style: AppTypography.serifStyle(52, c.ink, height: 1.1)),
          ),
          Center(
            child: Text(l10n.attTimeLeft, style: theme.textTheme.bodySmall?.copyWith(color: c.muted)),
          ),
          const SizedBox(height: 12),
          _RemainingLine(openedAt: sheet.openedAt, closesAt: sheet.closesAt, onTimeUntil: sheet.onTimeUntil, offsetMs: offsetMs),
        ],
      ),
    );
  }
}

/// "● 點名中": a small brick pill with a dot.
class _LiveTag extends StatelessWidget {
  const _LiveTag({required this.endsAt, required this.offsetMs});
  final int endsAt;
  final int offsetMs;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final l10n = AppLocalizations.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(color: c.brick.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(999)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(color: c.brick, shape: BoxShape.circle),
              child: const SizedBox(width: 8, height: 8),
            ),
            const SizedBox(width: 6),
            Text(
              l10n.attLiveTag,
              style: TextStyle(color: c.brick, fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}

/// Six underlined digit cells (serif numerals, 2px underline: accent on the cell being typed, ink on the
/// rest) over an invisible text field that does the real input.
class _CodeBoxes extends StatelessWidget {
  const _CodeBoxes({required this.controller, required this.enabled, required this.onChanged});
  final TextEditingController controller;
  final bool enabled;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final text = controller.text;
    final style = AppTypography.serifStyle(40, c.ink, height: 1.2);
    return Stack(
      children: [
        Row(
          children: [
            for (var i = 0; i < 6; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 64,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: i == text.length ? c.accent : c.ink, width: 2)),
                    ),
                    child: Center(child: Text(i < text.length ? text[i] : '', style: style)),
                  ),
                ),
              ),
            ],
          ],
        ),
        Positioned.fill(
          child: TextField(
            key: const ValueKey('attend-code'),
            controller: controller,
            enabled: enabled,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
            style: const TextStyle(color: Colors.transparent),
            cursorColor: Colors.transparent,
            showCursor: false,
            enableInteractiveSelection: false,
            // The theme's underline borders would otherwise draw a stray line above the cells.
            decoration: const InputDecoration(
              isCollapsed: true,
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              errorBorder: InputBorder.none,
              focusedErrorBorder: InputBorder.none,
            ),
            onChanged: (_) => onChanged(),
          ),
        ),
      ],
    );
  }
}

/// Rounded bar of the time left until the sheet closes.
class _RemainingLine extends StatefulWidget {
  const _RemainingLine({required this.openedAt, required this.closesAt, required this.onTimeUntil, required this.offsetMs});
  final int openedAt;
  final int closesAt;
  final int onTimeUntil;
  final int offsetMs;

  @override
  State<_RemainingLine> createState() => _RemainingLineState();
}

class _RemainingLineState extends State<_RemainingLine> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.closesAt - widget.openedAt;
    final now = DateTime.now().millisecondsSinceEpoch + widget.offsetMs;
    final left = widget.closesAt - now;
    final c = context.appColors;
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: LinearProgressIndicator(
        key: const ValueKey('remaining-line'),
        value: total > 0 ? (left / total).clamp(0.0, 1.0) : 0,
        minHeight: 6,
        color: now <= widget.onTimeUntil ? c.success : c.caution,
        backgroundColor: c.line,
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
    final c = context.appColors;
    final suspicious = mine.gpsFlag == 'out_of_range' || mine.gpsFlag == 'low_accuracy';
    // The stamp animates itself (200ms, skipped when the system disables animations).
    return CustomPaint(
      key: const ValueKey('check-in-result'),
      foregroundPainter: _DashedBorderPainter(color: c.lineStrong, strokeWidth: context.ruleWidth),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                StampMark(l10n.attStampChar, size: 92, subtitle: mine.checkedInAt == null ? null : clockTime(mine.checkedInAt!)),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        attStatusLabel(l10n, mine.status),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: switch (mine.status) {
                            'on_time' => c.success,
                            'late' => c.caution,
                            'absent' => c.danger,
                            _ => c.ink,
                          },
                        ),
                      ),
                      if (mine.checkedInAt != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          l10n.attCheckedInAt(clockTime(mine.checkedInAt!)),
                          style: theme.textTheme.bodyMedium?.copyWith(color: c.inkSoft),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (suspicious) ...[
              const SizedBox(height: 14),
              Row(
                key: const ValueKey('gps-pending'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline, size: 18, color: c.caution),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(l10n.attSubmittedTeacherWillCheck, style: TextStyle(color: c.onCautionContainer)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A 1px dashed rectangle (4 on, 3 off), the "stamp here" frame.
class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({required this.color, required this.strokeWidth});
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;
    final rect = Rect.fromLTWH(strokeWidth / 2, strokeWidth / 2, size.width - strokeWidth, size.height - strokeWidth);
    final path = Path()..addRect(rect);
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, math.min(d + 4, m.length)), paint);
        d += 7;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) => old.color != color || old.strokeWidth != strokeWidth;
}
