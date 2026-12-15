import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/theme.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/theme/typography.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/projector/projector_qr.dart';
import '../../shared/projector/projector_shell.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/projected_code.dart';
import '../../shared/widgets/projector_chrome.dart';
import '../friends/site_base.dart';
import 'attendance_repository.dart';

/// Projector page for the rotating attendance code (A-04, SDD §10.11). One REST fetch brings the current code and
/// the next five with the server clock; the page switches to each at its start by itself and fetches again only
/// when the batch runs low, so network delay never leaves an old code on the wall and the server's Durable Object
/// is not woken for any rotation. The socket still switches to `projector` view for the shell's own pushes.
class AttendanceCodePage extends ConsumerStatefulWidget {
  const AttendanceCodePage({super.key, required this.courseId, required this.attendanceId});
  final String courseId;
  final String attendanceId;

  @override
  ConsumerState<AttendanceCodePage> createState() => _AttendanceCodePageState();
}

/// Ticks this often: a switch lands within this much of the slot's start (the server takes a code 1 s early).
const _tickEvery = Duration(milliseconds: 250);

/// After a failed fetch, wait this long before the next try (the batch still on screen keeps working).
const _retryAfterMs = 3000;

class _AttendanceCodePageState extends ConsumerState<AttendanceCodePage> {
  AttendanceCodeBatch? _batch;
  Timer? _tick;
  LiveController? _live;
  ProjectorSync _sync = const ProjectorSync();
  bool _fetching = false;
  int _nextTryAt = 0; // device ms
  String? _shownCode;
  int _shownSecond = -1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final live = ref.read(liveProvider(widget.courseId).notifier);
      _live = live;
      live.setView('projector');
      _fetch();
    });
    _tick = Timer.periodic(_tickEvery, (_) => _onTick());
  }

  @override
  void dispose() {
    _tick?.cancel();
    // Back to the console view (no projector-only pushes while nobody projects).
    _live?.setView('console');
    super.dispose();
  }

  int get _deviceNow => DateTime.now().millisecondsSinceEpoch;
  int get _serverNow => _deviceNow + (_batch?.offsetMs ?? 0);

  void _onTick() {
    if (!mounted) return;
    final b = _batch;
    if (b != null && _serverNow >= b.refreshAt) _fetch();
    // Rebuild only when what is on screen changes: the code, or the countdown's second.
    final slot = b?.at(_serverNow);
    final second = slot == null ? -1 : ((slot.endsAt - _serverNow) / 1000).ceil();
    if (slot?.code != _shownCode || second != _shownSecond) setState(() {});
  }

  Future<void> _fetch() async {
    if (_fetching || _deviceNow < _nextTryAt) return;
    _fetching = true;
    try {
      final b = await ref.read(attendanceRepositoryProvider).code(widget.attendanceId);
      if (!mounted) return;
      setState(() {
        _batch = b;
        _sync = _sync.ok();
      });
    } on Object {
      // Keep the batch still on screen (it may have codes left) but say it may be stale; retry shortly.
      _nextTryAt = _deviceNow + _retryAfterMs;
      if (mounted) setState(() => _sync = _sync.fail());
    } finally {
      _fetching = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final now = _serverNow;
    final slot = _batch?.at(now);
    _shownCode = slot?.code;
    final leftMs = slot == null ? 0 : (slot.endsAt - now).clamp(0, 1 << 30);
    _shownSecond = slot == null ? -1 : (leftMs / 1000).ceil();
    final periodMs = slot == null ? 1 : slot.endsAt - slot.startsAt;
    final left = slot == null ? 0 : _shownSecond;
    // Projector: white on black, serif numerals on 3px underlines, a 3px line running down the refresh time.
    return ProjectorMode(
      child: Builder(
        builder: (context) {
          final c = context.appColors;
          final code = slot?.code ?? '······';
          return ProjectorShell(
            courseId: widget.courseId,
            title: l10n.attCode,
            // Out of codes (every fetch failed for a whole batch) counts as a failed refresh too.
            sync: slot == null && _batch != null ? _sync.fail() : _sync,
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
                    Text(l10n.attCodeRefreshIn(left), style: AppTypography.serifStyle(28, c.ink)),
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
