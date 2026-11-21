import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/theme.dart';
import '../../core/realtime/live_controller.dart';
import '../../l10n/gen/app_localizations.dart';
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(liveProvider(widget.courseId).notifier).setView('projector');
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
      });
    } on Object {
      // Keep the last code; the next tick retries.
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
    return ProjectorMode(
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).maybePop()),
          title: Text(l10n.attCode),
        ),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FittedBox(
                child: Text(
                  _code ?? '······',
                  key: const ValueKey('projected-code'),
                  style: const TextStyle(
                    fontSize: 160,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 24,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Text(l10n.attCodeRefreshIn(left)),
            ],
          ),
        ),
      ),
    );
  }
}
