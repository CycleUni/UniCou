import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../shared/ui/ui.dart';
import '../../shared/widgets/deferred_part.dart';
// Behind the status check, fetched only when the exam asks for them (Web: their own files, docs/05-seb-api.md §7).
import 'browser_watch.dart' deferred as browser_watch;
import 'exam_protection.dart';
import 'seb_lock.dart';
import 'seb_repository.dart';
import 'seb_required_view.dart' deferred as seb_required;

/// Fetches the parts behind [SebGate] now (tests: the VM's first load of a deferred library never finishes inside a
/// widget test's fake time).
@visibleForTesting
Future<void> preloadSebGateParts() => Future.wait([browser_watch.loadLibrary(), seb_required.loadLibrary()]);

/// Puts the student on a "use Safe Exam Browser" screen when the activity requires it and this request does not
/// come from SEB; otherwise shows [child]. Inside SEB the web app's requests carry its keys (see `SebInterceptor`),
/// so the status the server answers says whether SEB is running with this exam's settings. A failed status check
/// never blocks the page: the server refuses the exam's content on its own.
class SebGate extends ConsumerStatefulWidget {
  const SebGate({super.key, required this.activityId, required this.child});
  final String activityId;
  final Widget child;

  @override
  ConsumerState<SebGate> createState() => _SebGateState();
}

class _SebGateState extends ConsumerState<SebGate> {
  SebStatus? _status;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    try {
      final s = await ref.read(sebRepositoryProvider).status(widget.activityId);
      if (!mounted) return;
      // Inside SEB or an exam-only session, an open-book exam also lets the student open the course materials.
      ref.read(sebLockProvider.notifier).examStatus(widget.activityId, openBook: s.openBook);
      ref.read(openBookExamsProvider.notifier).set(widget.activityId, openBook: s.openBook);
      setState(() => _status = s);
    } on Object {
      if (mounted) setState(() => _status = null);
    } finally {
      if (mounted) setState(() => _checked = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_checked) return const ULoading();
    final s = _status;
    if (s == null || !s.required || s.satisfied) {
      final child = ExamProtectionScope(status: s, child: widget.child);
      if (s == null || !s.browser.enabled) return child;
      return DeferredPart(
        id: 'browser-watch',
        load: browser_watch.loadLibrary,
        builder: (_) => browser_watch.BrowserWatch(
          key: const ValueKey('browser-watch'),
          activityId: widget.activityId,
          checks: s.browser,
          child: child,
        ),
      );
    }
    return DeferredPart(
      id: 'seb-required',
      load: seb_required.loadLibrary,
      builder: (_) => seb_required.SebRequiredView(
        key: const ValueKey('seb-required'),
        activityId: widget.activityId,
        seb: s.sebAvailable,
        takeATest: s.tatAvailable,
        reason: s.reason,
        onRecheck: () {
          setState(() => _checked = false);
          _check();
        },
      ),
    );
  }
}
