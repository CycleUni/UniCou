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

/// Projector page for the rotating attendance code (A-04). The socket switches to `projector` view so
/// the DO pushes `attendance.code`; REST fetches cover the first code and any missed rotation.
class AttendanceCodePage extends ConsumerStatefulWidget {
  const AttendanceCodePage({super.key, required this.courseId, required this.attendanceId});
  final String courseId;
  final String attendanceId;

  @override
  ConsumerState<AttendanceCodePage> createState() => _AttendanceCodePageState();
}

class _AttendanceCodePageState extends ConsumerState<AttendanceCodePage> {
  String? _code;
  int _expiresAt = 0;
  Timer? _tick;
  LiveController? _live;
  ProjectorSync _sync = const ProjectorSync();
  int _periodMs = 15000; // longest code lifetime seen: the line's full width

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
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      final now = DateTime.now().millisecondsSinceEpoch + ref.read(liveProvider(widget.courseId)).offsetMs;
      if (_expiresAt > 0 && now > _expiresAt + 1000) _fetch();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    // Back to the console view (no projector-only pushes while nobody projects).
    _live?.setView('console');
    super.dispose();
  }

  Future<void> _fetch() async {
    try {
      final c = await ref.read(attendanceRepositoryProvider).code(widget.attendanceId);
      if (!mounted) return;
      final now = DateTime.now().millisecondsSinceEpoch + ref.read(liveProvider(widget.courseId)).offsetMs;
      setState(() {
        _code = c.code;
        _expiresAt = now + c.expiresInMs;
        _sync = _sync.ok();
      });
    } on Object {
      // Keep the last code (the next tick retries) but say it may be stale.
      if (mounted) setState(() => _sync = _sync.fail());
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final live = ref.watch(liveProvider(widget.courseId));
    final pushed = live.attendance[widget.attendanceId];
    if (pushed?.code != null && (pushed!.codeExpiresAt ?? 0) >= _expiresAt) {
      _code = pushed.code;
      _expiresAt = pushed.codeExpiresAt!;
    }
    final left = ((_expiresAt - live.serverNow()) / 1000).ceil().clamp(0, 999);
    // Projector: white on black, serif numerals on 3px underlines, a 3px line running down the refresh time.
    return ProjectorMode(
      child: Builder(
        builder: (context) {
          final c = context.appColors;
          final leftMs = (_expiresAt - live.serverNow()).clamp(0, 1 << 30);
          _periodMs = leftMs > _periodMs ? leftMs : _periodMs;
          final code = _code ?? '······';
          return ProjectorShell(
            courseId: widget.courseId,
            title: l10n.attCode,
            sync: _sync,
            // The QR opens the student's check-in screen with the code shown now; it changes when the code does.
            child: ProjectorCodeLayout(
              qrData: checkInLink(
                ref.watch(siteBaseProvider),
                widget.courseId,
                widget.attendanceId,
                code: _code,
                expiresAt: _expiresAt + attCodeGraceMs,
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
                      child: UProgressBar(value: (leftMs / _periodMs).clamp(0.0, 1.0), height: 3, color: c.ink),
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
