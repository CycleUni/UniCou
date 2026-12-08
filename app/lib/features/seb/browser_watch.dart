import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'browser_events_stub.dart' if (dart.library.js_interop) 'browser_events_web.dart';
import 'seb_repository.dart';

/// While the exam page is open, tells the API about the browser events the teacher asked to be told about
/// (docs/05-seb-api.md §9). It reports and nothing more: the student is never interrupted or blocked.
class BrowserWatch extends ConsumerStatefulWidget {
  const BrowserWatch({super.key, required this.activityId, required this.checks, required this.child});
  final String activityId;
  final BrowserChecks checks;
  final Widget child;

  @override
  ConsumerState<BrowserWatch> createState() => _BrowserWatchState();
}

class _BrowserWatchState extends ConsumerState<BrowserWatch> with WidgetsBindingObserver {
  void Function()? _stop;

  void _report(String kind) {
    if (!mounted) return;
    ref.read(sebRepositoryProvider).browserEvent(widget.activityId, kind);
  }

  @override
  void initState() {
    super.initState();
    if (!widget.checks.enabled) return;
    WidgetsBinding.instance.addObserver(this);
    _stop = listenBrowserEvents(widget.checks, _report);
  }

  /// The app going to the background (a phone, or the tab being hidden on the web) is a tab switch.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.checks.tabSwitch && (state == AppLifecycleState.hidden || state == AppLifecycleState.paused)) _report('tab_switch');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
