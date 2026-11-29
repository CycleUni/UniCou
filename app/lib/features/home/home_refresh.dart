import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// When the home page fetches `GET /me/home` again (each one is a billed Worker request that also fans
/// out to CourseLive). As in UniBooks' message service, nobody looking means no requests:
///  - a fetch is due [freshFor] after the last one started, and is only made while the page is
///    *active*: shown in the UI ([setVisible]), the app neither hidden nor paused (a background browser
///    tab included), online ([setOnline]) and not idle;
///  - idle = no pointer or key input for one to two [idleCheck] periods: an open tab nobody touches
///    stops polling, and the first input afterwards picks it up again;
///  - becoming active again (tab shown, app resumed, back online, input after idle) fetches only when
///    the data is already due — a window focus or a quick tab switch on fresh data costs nothing.
class HomeRefreshScheduler {
  HomeRefreshScheduler({required this.onDue, required this.freshFor, required this.idleCheck}) {
    final lifecycle = SchedulerBinding.instance.lifecycleState;
    _appShown = lifecycle == null || _isShown(lifecycle);
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
    _armIdleCheck();
  }

  /// Fetch now. The page reports the fetch back through [fetchStarted].
  final VoidCallback onDue;
  final Duration freshFor;
  final Duration idleCheck;

  late final AppLifecycleListener _lifecycle;
  Timer? _freshTimer;
  Timer? _idleTimer;
  bool _due = false;
  bool _visible = false;
  bool _appShown = true;
  bool _online = true;
  bool _idle = false;
  bool _input = false;
  bool _disposed = false;

  bool get active => _visible && _appShown && _online && !_idle;

  /// A `/me/home` fetch began (ours, pull to refresh, or another page invalidating it): the data counts
  /// as fresh for [freshFor] from now.
  void fetchStarted() {
    if (_disposed) return;
    _due = false;
    _freshTimer?.cancel();
    _freshTimer = Timer(freshFor, () {
      _freshTimer = null;
      _due = true;
      if (active) onDue();
    });
  }

  void setVisible(bool visible) => _set(() => _visible = visible);

  void setOnline(bool online) => _set(() => _online = online);

  void _onLifecycle(AppLifecycleState s) => _set(() => _appShown = _isShown(s));

  /// `inactive` is a window that is shown but not focused (a blurred browser window, a system dialog).
  static bool _isShown(AppLifecycleState s) => s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;

  void _onPointer(PointerEvent _) => _touch();

  bool _onKey(KeyEvent _) {
    _touch();
    return false; // only watching; the key goes on to whoever handles it
  }

  /// Called for every pointer move too, so it only flips a flag; the idle timer reads it.
  void _touch() {
    _input = true;
    if (_idle) {
      _set(() => _idle = false);
      _armIdleCheck();
    }
  }

  void _armIdleCheck() {
    _idleTimer?.cancel();
    _input = false;
    _idleTimer = Timer(idleCheck, () {
      if (_input) return _armIdleCheck();
      _idleTimer = null;
      _set(() => _idle = true);
    });
  }

  void _set(void Function() change) {
    if (_disposed) return;
    final was = active;
    change();
    if (!was && active && _due) onDue();
  }

  void dispose() {
    _disposed = true;
    _freshTimer?.cancel();
    _idleTimer?.cancel();
    _lifecycle.dispose();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    HardwareKeyboard.instance.removeHandler(_onKey);
  }
}
