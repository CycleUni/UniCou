import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'monitor_browser.dart';
import 'monitor_device.dart';
import 'monitor_signals.dart';

/// A window without the focus for less than this is not covered, so a passing change does not flash.
const examBlurDelay = Duration(milliseconds: 300);

/// The cover stays this long after the focus is back: a browser may tell of it just before the click that brought it.
const examBlurSettle = Duration(milliseconds: 200);

/// A press on the cover keeps it no longer than this once the focus is back: a browser can lose the end of one.
const examBlurHold = Duration(seconds: 3);

/// Makes the control of one paper; whoever asks for it disposes of it. Tests give one of their own.
final examFocusProvider = Provider<ExamFocusControl Function()>(
  (ref) =>
      () => ExamFocusControl(windowed: kIsWeb || monitorDesktopApp(monitorDeviceType())),
);

/// Whether the paper is covered because its window is not in use. Only covers: the exam monitor records the same loss by
/// itself.
class ExamFocusControl extends ChangeNotifier {
  ExamFocusControl({required this.windowed, this.focused = browserPageFocused, this.browser = kIsWeb, bool listen = true}) {
    if (!windowed) return;
    ownPickerExcuses.addListener(_onPicker);
    if (!listen) return;
    _lifecycle = AppLifecycleListener(onStateChange: onLifecycle);
    _stopFocus = listenBrowserFocus(onFocus);
    // The paper may open in a window that is not in use.
    onLifecycle(WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed);
  }

  /// `inactive` is a window that lost the focus (Web, macOS and Windows Apps); on a phone it is a system sheet.
  final bool windowed;

  /// Whether the page has the focus (always, without a browser).
  final bool Function() focused;

  /// There is a browser to ask, so that [focused] says something of the window itself.
  final bool browser;

  AppLifecycleListener? _lifecycle;
  void Function()? _stopFocus;

  /// The exam asks for the cover and the paper can be answered now. Set while building, so it tells nobody.
  bool asked = false;

  /// The window is not in use now, and whether that has covered the paper: this one ends later ([examBlurSettle]).
  bool _away = false;
  bool _lost = false;
  Timer? _delay;
  Timer? _settle;
  Timer? _limit;

  /// The pointer last put down on the cover, until it is up. Only that one: an older one's end may have been lost.
  int? _down;

  bool get covered => asked && _lost && !ownPickerExcuses.value;

  void onLifecycle(AppLifecycleState s) {
    if (!windowed) return;
    if (s == AppLifecycleState.resumed && focused()) return onFocus();
    _away = true;
    _stay();
    if (s != AppLifecycleState.resumed) _down = null;
    // Back in view without the focus is still not in use.
    s == AppLifecycleState.inactive || s == AppLifecycleState.resumed ? _wait() : _set(true);
  }

  /// The window has the focus. The App is not told when the page was in view already.
  void onFocus() {
    _away = false;
    _delay?.cancel();
    if (!covered) return _set(false);
    _settle ??= Timer(examBlurSettle, () {
      _settle = null;
      _end();
    });
    _limit ??= Timer(examBlurHold, () => _set(false));
  }

  /// A key, or in a browser a press, reached the App; whether the page has the focus. Then it is back, also where nobody
  /// told of it: nobody is locked out. A key goes only to the window that has the keyboard, also without a browser.
  bool onInput() {
    if (!focused()) return false;
    onFocus();
    return true;
  }

  /// A pointer went down on the cover: it stays until [release], at most for [examBlurHold], so the press never reaches
  /// the paper. Without a browser it says nothing of the focus: macOS passes a press on to a window that stays inactive.
  void hold(int pointer) {
    _down = pointer;
    if (browser) onInput();
  }

  void release(int pointer) {
    if (pointer != _down) return;
    _down = null;
    _end();
  }

  void _end() {
    if (!_away && _settle == null && _down == null) _set(false);
  }

  /// No end of the cover is under way any more.
  void _stay() {
    _settle?.cancel();
    _limit?.cancel();
    _settle = _limit = null;
  }

  void _wait() {
    if (!_lost && !(_delay?.isActive ?? false)) _delay = Timer(examBlurDelay, () => _set(true));
  }

  void _set(bool lost) {
    if (!lost) {
      _stay();
      _down = null;
    }
    if (lost == _lost) return;
    _lost = lost;
    if (asked) notifyListeners();
  }

  /// UniCou's own picker opened, or closed: then the focus has [examBlurDelay] to come back.
  void _onPicker() {
    if (!ownPickerExcuses.value && _away) {
      _lost = false;
      _delay?.cancel();
      _wait();
    }
    if (asked) notifyListeners();
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _stopFocus?.call();
    _delay?.cancel();
    _stay();
    ownPickerExcuses.removeListener(_onPicker);
    // A pointer may still come up: nobody is told any more.
    _lost = false;
    super.dispose();
  }
}
