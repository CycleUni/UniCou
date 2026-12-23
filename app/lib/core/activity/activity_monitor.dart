import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Connectivity changes (connectivity_plus); tests override with a stream they drive.
final connectivityChangesProvider = Provider<Stream<List<ConnectivityResult>>>((ref) {
  try {
    return Connectivity().onConnectivityChanged;
  } on Object {
    return const Stream.empty();
  }
});

/// Whether someone is using the app right now, by UniBooks' rule for its chat sockets
/// (`isActive() && !isIdle()`): the app is shown (resumed, or a shown but unfocused window — not a
/// background browser tab or app), the device is online, and there was pointer or key input within
/// [idleAfter]. Things that cost requests — redialing a dropped socket, polling — hold back while
/// [active] is false and pick up what they owe when it turns true again.
class ActivityMonitor {
  ActivityMonitor({
    Stream<List<ConnectivityResult>>? connectivity,
    this.idleAfter = defaultIdleAfter,
    this.tick = const Duration(minutes: 1),
  }) {
    final lifecycle = SchedulerBinding.instance.lifecycleState;
    _shown = lifecycle == null || _isShown(lifecycle);
    _lifecycle = AppLifecycleListener(onStateChange: (s) => _update(shown: _isShown(s)));
    _net = connectivity?.listen((r) => _update(online: !r.contains(ConnectivityResult.none)));
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
    active.value = _compute();
    _syncTicker();
    current = this;
  }

  /// The app's monitor, for code without a `ref` (the retry policy); null until something uses it.
  static ActivityMonitor? current;

  /// UniBooks `MessageService.IDLE_MS`.
  static const defaultIdleAfter = Duration(minutes: 10);

  final Duration idleAfter;

  /// Idle is checked this often (so it starts within one [tick] after [idleAfter]).
  final Duration tick;

  final active = ValueNotifier<bool>(true);

  late final AppLifecycleListener _lifecycle;
  StreamSubscription<List<ConnectivityResult>>? _net;
  Timer? _ticker;
  bool _shown = true;
  bool _online = true;
  bool _idle = false;
  bool _input = false;
  Duration _quiet = Duration.zero;

  bool get idle => _idle;

  /// `inactive` is a window that is shown but not focused (a blurred browser window, a system dialog).
  static bool _isShown(AppLifecycleState s) => s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;

  bool _compute() => _shown && _online && !_idle;

  void _onPointer(PointerEvent _) => _touch();

  bool _onKey(KeyEvent _) {
    _touch();
    return false; // only watching; the key goes on to whoever handles it
  }

  /// Runs for every pointer move too, so it only flips a flag unless the app was idle.
  void _touch() {
    _input = true;
    if (_idle) _update(idle: false);
  }

  void _update({bool? shown, bool? online, bool? idle}) {
    if (shown != null && shown != _shown) {
      _shown = shown;
      // Coming back to the app is the visitor being here.
      if (shown) _idle = false;
    }
    if (online != null) _online = online;
    if (idle != null) _idle = idle;
    if (!_idle) _quiet = Duration.zero;
    _syncTicker();
    active.value = _compute();
  }

  /// The idle clock only runs while the app is shown and not already idle.
  void _syncTicker() {
    final want = _shown && !_idle;
    if (!want) {
      _ticker?.cancel();
      _ticker = null;
    } else {
      _ticker ??= Timer.periodic(tick, (_) => _onTick());
    }
  }

  void _onTick() {
    if (_input) {
      _input = false;
      _quiet = Duration.zero;
      return;
    }
    _quiet += tick;
    if (_quiet >= idleAfter) _update(idle: true);
  }

  void dispose() {
    if (identical(current, this)) current = null;
    _ticker?.cancel();
    unawaited(_net?.cancel());
    _lifecycle.dispose();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    HardwareKeyboard.instance.removeHandler(_onKey);
    active.dispose();
  }
}

final activityMonitorProvider = Provider<ActivityMonitor>((ref) {
  final m = ActivityMonitor(connectivity: ref.watch(connectivityChangesProvider));
  ref.onDispose(m.dispose);
  return m;
});
