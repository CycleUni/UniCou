import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/network/take_a_test.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/deferred_part.dart';
import 'exam_protection.dart';
import 'seb_lock.dart';
import 'seb_repository.dart';
// Behind the status check, fetched only when the exam asks for it (Web: its own file, docs/05-seb-api.md §7).
import 'seb_required_view.dart' deferred as seb_required;

/// Fetches the parts behind [SebGate] now (tests: the VM's first load of a deferred library never finishes inside a
/// widget test's fake time).
@visibleForTesting
Future<void> preloadSebGateParts() => seb_required.loadLibrary();

/// Puts the student on a "use Safe Exam Browser" screen when the activity requires it and this request does not
/// come from SEB; otherwise shows [child]. Inside SEB the web app's requests carry its keys (see `SebInterceptor`),
/// so the status the server answers says whether SEB is running with this exam's settings. A failed status check
/// never blocks the page: the server refuses the exam's content on its own. Inside a Take a Test that has not locked the
/// PC there is nothing to open, so that has a screen of its own.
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
      return ExamProtectionScope(status: s, child: widget.child);
    }
    // With both ways on, the server names SEB's reason first, so the page itself says where it is.
    if (s.tatAvailable && s.reason != 'seb.network' && ref.watch(inTakeATestProvider)) {
      return DeferredPart(
        id: 'seb-required',
        load: seb_required.loadLibrary,
        // Stays while it checks: a refusal must not start its wait again.
        builder: (_) => seb_required.TakeATestUnlockedView(key: const ValueKey('tat-unlocked'), seb: s.sebAvailable, onRecheck: _check),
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
