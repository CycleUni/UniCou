import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/layout/theme.dart';
import '../../core/network/retry_policy.dart';
import '../../core/realtime/live_controller.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/projector/projector_qr.dart';
import '../../shared/projector/projector_shell.dart';
import '../../shared/projector/projector_window_scope.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/projected_code.dart';
import '../../shared/widgets/projector_chrome.dart';
import '../friends/site_base.dart';
import 'attendance_repository.dart';
import 'check_in_page.dart' show onlineProvider;

/// Projector page for the rotating attendance code (A-04, SDD §10.11). One REST fetch brings the current code and
/// the next five with the server clock; the page switches to each at its start by itself and fetches again only
/// when the batch runs low, so network delay never leaves an old code on the wall and the server's Durable Object
/// is not woken for any rotation. The socket still switches to `projector` view for the shell's own pushes.
///
/// When the sheet closes (the teacher stops it early, its deadline passes, or the server says it no longer takes
/// codes) the page stops and goes back to the console; opened on its own (a reload), it says the roll call ended.
class AttendanceCodePage extends ConsumerStatefulWidget {
  const AttendanceCodePage({super.key, required this.courseId, required this.attendanceId});
  final String courseId;
  final String attendanceId;

  @override
  ConsumerState<AttendanceCodePage> createState() => _AttendanceCodePageState();
}

/// Ticks this often: a switch lands within this much of the slot's start (the server takes a code 1 s early).
const _tickEvery = Duration(milliseconds: 250);

/// Waits after failed fetches in a row (the batch still on screen keeps working); after the last one the page stops
/// and the badge's button asks again. The room is waiting for a code, so the first tries come soon.
const attendanceCodeRetryDelays = [
  Duration(seconds: 3),
  Duration(seconds: 5),
  Duration(seconds: 10),
  Duration(seconds: 20),
  Duration(seconds: 30),
  Duration(seconds: 30),
  Duration(seconds: 30),
];

class _AttendanceCodePageState extends ConsumerState<AttendanceCodePage> {
  AttendanceCodeBatch? _batch;
  Timer? _tick;
  LiveController? _live;
  ProjectorSync _sync = const ProjectorSync();
  bool _fetching = false;
  int _nextTryAt = 0; // device ms
  int _failures = 0;
  String? _shownCode;
  int _shownSecond = -1;
  bool _seenOpen = false;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final live = ref.read(liveProvider(widget.courseId).notifier);
      _live = live;
      live.enterProjector();
      _fetch();
    });
    _tick = Timer.periodic(_tickEvery, (_) => _onTick());
  }

  @override
  void dispose() {
    _tick?.cancel();
    // Back to the console view (no projector-only pushes while nobody projects).
    _live?.leaveProjector();
    super.dispose();
  }

  int get _deviceNow => DateTime.now().millisecondsSinceEpoch;
  int get _serverNow => _deviceNow + (_batch?.offsetMs ?? 0);

  /// Stops the codes for good and leaves the page: back to the console when there is a route under
  /// this one, else to the attendance tab, so a reloaded projector page never sits on the ended
  /// screen with a dead close button. The shell's own way out covers the manual paths the same way.
  void _close() {
    if (_closed || !mounted) return;
    _closed = true;
    _tick?.cancel();
    if (inProjectorWindow(context, ref)) {
      // A window of its own: gone with the sheet; should the browser keep it, it says that the sheet ended.
      setState(() {});
      ref.read(projectorWindowProvider).close();
      return;
    }
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      // Direct pop: the shell's PopScope would hold a maybePop and route it to its own leave,
      // which is the same exit, but this page is already closing and must not wait on it.
      navigator.pop();
    } else {
      setState(() {});
      try {
        context.go('/courses/${widget.courseId}/attendance');
      } on Object {
        // No router above (a test): the ended screen stays, with the shell's close as the way out.
      }
    }
  }

  void _onTick() {
    if (!mounted || _closed) return;
    final b = _batch;
    // The deadline passed (by the server clock the batch brought): closed even before `attendance.closed` arrives.
    final closesAt = ref.read(liveProvider(widget.courseId)).attendance[widget.attendanceId]?.closesAt ?? 0;
    if (b != null && closesAt > 0 && _serverNow >= closesAt) {
      _close();
      return;
    }
    if (b == null ? _failures > 0 : _serverNow >= b.refreshAt) _fetch();
    // Rebuild only when what is on screen changes: the code, or the countdown's second.
    final slot = b?.at(_serverNow);
    final second = slot == null ? -1 : ((slot.endsAt - _serverNow) / 1000).ceil();
    if (slot?.code != _shownCode || second != _shownSecond) setState(() {});
  }

  bool get _online => ref.read(onlineProvider).value ?? true;

  void _retry() {
    _failures = 0;
    _nextTryAt = 0;
    _fetch();
  }

  Future<void> _fetch() async {
    // Offline: no attempt is spent; the next tick after the connection is back asks at once.
    if (!_online) return;
    if (_closed || _fetching || _failures > attendanceCodeRetryDelays.length || _deviceNow < _nextTryAt) return;
    _fetching = true;
    try {
      final b = await ref.read(attendanceRepositoryProvider).code(widget.attendanceId);
      if (!mounted) return;
      _failures = 0;
      // Batches get short as the sheet nears its end: never ask faster than after a failure.
      _nextTryAt = _deviceNow + attendanceCodeRetryDelays.first.inMilliseconds;
      setState(() {
        _batch = b;
        _sync = _sync.ok();
      });
    } on Object catch (e) {
      // The sheet closed (or stopped taking codes): nothing more to show.
      if (e is AppError && (e.code == 'attendance.errCodeNotEnabled' || e.code == 'attendance.errClosed')) {
        _close();
        return;
      }
      // Keep the batch still on screen (it may have codes left) but say it may be stale; retry shortly.
      if (_failures < attendanceCodeRetryDelays.length) {
        _nextTryAt = _deviceNow + withJitter(attendanceCodeRetryDelays[_failures]).inMilliseconds;
      }
      _failures++;
      if (mounted) setState(() => _sync = _sync.fail(retry: _retry));
    } finally {
      _fetching = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // Seen open, then closing or gone (settled): the teacher stopped it.
    ref.listen(liveProvider(widget.courseId).select((s) => s.attendance[widget.attendanceId]?.phase), (_, phase) {
      if (phase == 'open') {
        _seenOpen = true;
      } else if (_seenOpen) {
        _close();
      }
    });
    if (ref.read(liveProvider(widget.courseId)).attendance[widget.attendanceId]?.phase == 'open') _seenOpen = true;
    if (_closed) {
      return ProjectorMode(
        child: ProjectorShell(
          courseId: widget.courseId,
          title: l10n.attCode,
          fallbackLocation: '/courses/${widget.courseId}/attendance',
          child: Center(
            child: Builder(
              builder: (context) => Text(
                l10n.attProjectorClosed,
                key: const ValueKey('projector-attendance-closed'),
                style: AppTypography.serifStyle(40, context.appColors.ink),
              ),
            ),
          ),
        ),
      );
    }
    final now = _serverNow;
    final slot = _batch?.at(now);
    _shownCode = slot?.code;
    final leftMs = slot == null ? 0 : (slot.endsAt - now).clamp(0, 1 << 30);
    _shownSecond = slot == null ? -1 : (leftMs / 1000).ceil();
    final periodMs = slot == null ? 1 : slot.endsAt - slot.startsAt;
    final left = slot == null ? 0 : _shownSecond;
    // Everyone sees themselves come in; the code and its QR keep the rest of the wall.
    final counts = ref.watch(liveProvider(widget.courseId).select((s) => s.attendance[widget.attendanceId]?.counts)) ?? const {};
    final present = (counts['on_time'] ?? 0) + (counts['late'] ?? 0) + (counts['leave'] ?? 0);
    final roster = counts['roster'] ?? 0;
    // Projector: white on ink, large numerals on underlines, a 3px line running down the refresh time.
    return ProjectorMode(
      child: Builder(
        builder: (context) {
          final c = context.appColors;
          final code = slot?.code ?? '······';
          final screen = MediaQuery.sizeOf(context);
          return ProjectorShell(
            courseId: widget.courseId,
            title: l10n.attCode,
            fallbackLocation: '/courses/${widget.courseId}/attendance',
            bottom: roster == 0 || screen.width < screen.height
                ? null
                : Row(
                    children: [
                      Expanded(
                        child: ClassDots(
                          key: const ValueKey('class-dots'),
                          total: roster,
                          filled: present,
                          seed: widget.attendanceId,
                          maxDot: 28,
                          maxHeight: screen.height * 0.09,
                        ),
                      ),
                      const SizedBox(width: 32),
                      Text(
                        l10n.attInOf(present, roster),
                        key: const ValueKey('projector-present'),
                        style: AppTypography.numeralStyle(20, c.ink),
                      ),
                    ],
                  ),
            // Out of codes (every fetch failed for a whole batch) counts as a failed refresh too.
            sync: slot == null && _batch != null ? _sync.fail(retry: _retry) : _sync,
            // The QR opens the student's check-in screen with the code shown now; it changes when the code does.
            child: ProjectorCodeLayout(
              qrData: checkInLink(
                ref.watch(siteBaseProvider),
                widget.courseId,
                widget.attendanceId,
                code: slot?.code,
                expiresAt: slot == null ? null : slot.endsAt + (_batch?.graceMs ?? attCodeGraceMs),
              ).toString(),
              qrLabel: l10n.projectorQrCheckInLabel,
              caption: l10n.projectorScanToCheckIn,
              main: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ProjectedCode(code: code),
                    const SizedBox(height: 32),
                    Text(l10n.attCodeRefreshIn(left), style: AppTypography.numeralStyle(28, c.ink)),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: 360,
                      child: UProgressBar(value: (leftMs / periodMs).clamp(0.0, 1.0), height: 3, color: c.ink),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
