import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import 'monitor_signals.dart';

/// SDD §22.68: what the App's runner does while a monitored exam paper can be answered (the teacher turned on the
/// exam monitor and the student accepted its notice), invisible to an honest student. Papers without the monitor get none of it.
/// Android: `FLAG_SECURE` (no screenshots or recordings of the paper, a blank card in Recents) and reports of split
/// screen (Android 7+), screenshots (Android 14+) and screen recording (Android 15+). iOS: the launch screen over
/// the paper in the app switcher and reports of screenshots and recording or mirroring; split view on an iPad is
/// noticed here, by [NativeExamGuard]. Windows: the window is left out of screenshots, recordings and screen sharing, best
/// effort; nothing is reported. Record only (D-07): every report becomes a [MonitorSignal], which only the exam monitor
/// turns into an event. macOS and the Web do nothing here (the browser's checks: `monitor_browser.dart`).
class ExamProtection {
  ExamProtection({bool? supported})
    : supported =
          supported ??
          (!kIsWeb && const {TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.windows}.contains(defaultTargetPlatform));

  static const channelName = 'com.cycleuni.unicou/exam_protection';
  static const eventsName = 'com.cycleuni.unicou/exam_protection/events';
  static const _method = MethodChannel(channelName);
  static const _events = EventChannel(eventsName);
  static const _signals = {
    'multi_window': MonitorSignal.multiWindow,
    'screenshot': MonitorSignal.screenshot,
    'recording': MonitorSignal.recording,
  };

  /// Android, iOS or Windows App.
  final bool supported;

  /// The pages that want it on: a new paper starts before the one it replaces is gone.
  final Set<Object> _pages = {};

  /// [page] shows a monitored paper that can be answered, or no longer.
  void guard(Object page, bool on) {
    on ? _pages.add(page) : _pages.remove(page);
    unawaited(setActive(_pages.isNotEmpty));
  }

  /// Nobody is signed in: no paper is open, whatever became of its page.
  void release() {
    _pages.clear();
    unawaited(setActive(false));
  }

  bool _active = false;
  StreamSubscription<Object?>? _sub;

  /// On while a paper can be answered, off otherwise. The runner answers the state it starts in (already split,
  /// already recorded), so nothing is lost before the event stream is listened to. Best effort: a build without
  /// the channel (an old runner, tests) does nothing.
  Future<void> setActive(bool on) async {
    if (!supported || on == _active) return;
    _active = on;
    if (!on) {
      unawaited(_sub?.cancel());
      _sub = null;
    }
    final Object? state;
    try {
      state = await _method.invokeMethod<Object?>('setActive', on);
    } on Object {
      return;
    }
    if (!on || !_active || _sub != null || defaultTargetPlatform == TargetPlatform.windows) return;
    if (state is Map) {
      for (final e in _signals.entries) {
        if (state[e.key] == true) report(e.value);
      }
    }
    _sub = _events.receiveBroadcastStream().listen((e) {
      final s = _signals[e];
      if (s != null && _active) report(s);
    }, onError: (Object _) {});
  }
}

/// The device side of the exam's native protections; tests override it with a fake.
final examProtectionProvider = Provider<ExamProtection>((ref) {
  final protection = ExamProtection();
  ref.listen(authStateProvider, (_, auth) {
    if (auth is SignedOut) protection.release();
  });
  return protection;
});

/// Whether a window of [window] fills [screen] (both in physical pixels; the order of the sides is ignored, as the
/// display may keep one orientation while the App turns). Not filling it means Split View, Slide Over or a Stage
/// Manager window on an iPad. 2% slack for rounding; an unknown screen size is never partial.
bool isPartialWindow(Size window, Size screen) {
  if (screen.isEmpty) return false;
  final w = [window.width, window.height]..sort();
  final s = [screen.width, screen.height]..sort();
  return w[0] < s[0] * 0.98 || w[1] < s[1] * 0.98;
}

/// Turns [ExamProtection] on while [active] (a monitored paper can be answered) and off when it is not or the page goes.
/// On an iPad it also reports, once each time, the App becoming a part of the screen. Draws nothing.
class NativeExamGuard extends ConsumerStatefulWidget {
  const NativeExamGuard({super.key, required this.active});
  final bool active;

  @override
  ConsumerState<NativeExamGuard> createState() => _NativeExamGuardState();
}

class _NativeExamGuardState extends ConsumerState<NativeExamGuard> with WidgetsBindingObserver {
  late final ExamProtection _protection;
  bool _partial = false;

  /// A window that does not fill the screen is reported only when it stays so: while a foldable is folded or opened (or a
  /// device turned) the window and the screen change their sizes one after the other, and that is not split view.
  static const _settle = Duration(seconds: 1);
  Timer? _settling;

  @override
  void initState() {
    super.initState();
    _protection = ref.read(examProtectionProvider);
    WidgetsBinding.instance.addObserver(this);
    _apply();
  }

  @override
  void didUpdateWidget(NativeExamGuard old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) _apply();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settling?.cancel();
    _protection.guard(this, false);
    super.dispose();
  }

  @override
  void didChangeMetrics() => _checkWindow();

  void _apply() {
    _protection.guard(this, widget.active);
    _partial = false;
    _settling?.cancel();
    _settling = null;
    if (widget.active) WidgetsBinding.instance.addPostFrameCallback((_) => _checkWindow());
  }

  /// iOS only: Android's runner reports split screen itself.
  void _checkWindow() {
    if (!mounted || !widget.active || kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    if (!_isPartial()) {
      _settling?.cancel();
      _settling = null;
      _partial = false;
    } else if (!_partial) {
      _settling ??= Timer(_settle, () {
        _settling = null;
        if (!mounted || !widget.active || !_isPartial()) return;
        _partial = true;
        report(MonitorSignal.multiWindow);
      });
    }
  }

  bool _isPartial() {
    final view = View.maybeOf(context);
    return view != null && isPartialWindow(view.physicalSize, view.display.size);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
