import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/layout/selection_gate.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../seb/seb_lock.dart';
import 'exam_focus.dart';
import 'monitor_browser.dart';
import 'monitor_signals.dart';

/// The browser's full screen, as an exam that asks for it uses it.
abstract interface class ExamBrowser {
  /// Whether this browser has a full screen at all (Safari on an iPhone has none).
  bool get supported;
  ValueListenable<bool> get full;

  /// Asks for it, inside a tap; whether the page is in full screen then.
  Future<bool> enter();
}

class _PageBrowser implements ExamBrowser {
  const _PageBrowser();

  @override
  bool get supported => browserFullscreenSupported;

  @override
  ValueListenable<bool> get full => browserFullscreen;

  @override
  Future<bool> enter() => enterBrowserFullscreen();
}

/// Null in the native Apps, which are never asked for full screen. Tests give a browser of their own.
final examBrowserProvider = Provider<ExamBrowser?>((ref) => kIsWeb ? const _PageBrowser() : null);

/// Safe Exam Browser or a session for this exam alone (Take a Test): already locked, so full screen is not asked for.
final examOnlySessionProvider = Provider<bool>((ref) {
  final auth = ref.watch(authStateProvider);
  return ref.watch(sebLockProvider) != null || (auth is SignedIn && auth.examSession != null);
});

/// Whether the paper is covered, and whether the time runs as time outside full screen.
class ExamFullscreenControl extends ChangeNotifier {
  ExamFullscreenControl(this._browser) {
    _browser?.full.addListener(_changed);
    ownPickerExcuses.addListener(notifyListeners);
  }

  /// After this many refusals the paper opens all the same, so nobody is locked out of an exam.
  static const _mostRefusals = 2;

  /// A browser that has not answered by then has refused.
  static const _patience = Duration(seconds: 3);

  final ExamBrowser? _browser;
  int _refusals = 0;
  bool _entering = false;
  bool _disposed = false;

  /// The exam asks for full screen and the paper can be answered now. Set while building, so it tells nobody.
  bool asked = false;

  bool get entering => _entering;

  bool get _askedHere => asked && _browser != null;

  /// This browser has no full screen: the paper is not covered.
  bool get unsupported => _askedHere && !_browser!.supported;

  /// Open, but not in full screen. UniCou's own picker may have ended it: that is no exit until the picker is closed.
  bool get outside => _askedHere && _browser!.supported && !_browser.full.value && !ownPickerExcuses.value;

  bool get covered => outside && _refusals < _mostRefusals;

  /// The browser would not enter it: the paper shows all the same.
  bool get refused => outside && _refusals >= _mostRefusals;

  void _changed() {
    if (_browser!.full.value) _refusals = 0;
    notifyListeners();
  }

  /// Runs inside the tap: the browser is asked before anything else.
  Future<void> enter() async {
    final browser = _browser;
    if (browser == null || _entering) return;
    final answer = browser.enter();
    _entering = true;
    notifyListeners();
    final full = await answer.timeout(_patience, onTimeout: () => false).catchError((Object _) => false);
    if (_disposed) return;
    _entering = false;
    if (!full && !browser.full.value) _refusals++;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _browser?.full.removeListener(_changed);
    ownPickerExcuses.removeListener(notifyListeners);
    super.dispose();
  }
}

/// Closes the dialogs, sheets and menus above the page [context] is on, up to the root.
void _closeAbove(BuildContext context) {
  for (BuildContext? at = context; at != null;) {
    final page = ModalRoute.of(at);
    final navigator = Navigator.maybeOf(at);
    if (page == null || navigator == null) return;
    while (true) {
      // Looks at the route on top without popping anything.
      Route<Object?>? top;
      navigator.popUntil((route) {
        top = route;
        return true;
      });
      if (top == null || top == page || top is! PopupRoute) break;
      navigator.removeRoute(top!);
    }
    at = navigator.context;
  }
}

/// A text field with what it held.
typedef _Caret = ({FocusNode node, TextEditingController field, TextEditingValue value});

/// Hides [child] (the paper) while [control] or [focus] says it is covered: not seen, not read out, not reached with the
/// keyboard, but all its state is kept. Whatever was open above the paper is closed. The reason takes its place: outside
/// full screen that one alone, with the way in. A press or a key on the cover never reaches the paper. Once the browser has refused
/// full screen, the paper shows under a line that says so.
class ExamFullscreenCover extends StatefulWidget {
  const ExamFullscreenCover({super.key, required this.control, this.focus, this.notice, required this.child});
  final ExamFullscreenControl control;
  final ExamFocusControl? focus;

  /// Where a hand-in stands that has not arrived: said on the cover too, since the paper's own notice is hidden with it.
  final Widget? notice;
  final Widget child;

  @override
  State<ExamFullscreenCover> createState() => _ExamFullscreenCoverState();
}

class _ExamFullscreenCoverState extends State<ExamFullscreenCover> {
  final _enter = FocusNode(debugLabel: 'exam full screen');
  bool _covered = false;
  bool _outside = false;

  /// Where the student was when the cover came.
  FocusNode? _before;

  /// The last one with the focus: a window that loses it takes it from there before the cover comes.
  FocusNode? _last;

  /// The field [_before] is, with the caret as the student left it, and the same of [_last] while its window has not the
  /// focus, or got it back in this frame: a one-line field selects all it holds when it gains the focus, and the next key
  /// would replace the answer.
  _Caret? _caret;
  _Caret? _left;

  /// The keys that went down on the cover, until they are up.
  final Set<PhysicalKeyboardKey> _keys = {};

  @override
  void initState() {
    super.initState();
    FocusManager.instance
      ..addListener(_onFocusMoved)
      ..addEarlyKeyEventHandler(_onKey);
    _onFocusMoved();
  }

  @override
  void dispose() {
    FocusManager.instance
      ..removeListener(_onFocusMoved)
      ..removeEarlyKeyEventHandler(_onKey);
    _enter.dispose();
    super.dispose();
  }

  void _onFocusMoved() {
    final now = FocusManager.instance.primaryFocus;
    if (now == FocusManager.instance.rootScope) {
      _left ??= _caretOf(_last);
      return;
    }
    _last = now;
    if (_left case final left?) {
      // A window that was hidden draws the cover only now, with the focus already back in the field.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (identical(left, _left) && FocusManager.instance.primaryFocus != FocusManager.instance.rootScope) _left = null;
      });
    }
  }

  static _Caret? _caretOf(FocusNode? node) {
    final field = (node?.context?.mounted ?? false) ? node!.context!.findAncestorStateOfType<EditableTextState>() : null;
    return field == null ? null : (node: node!, field: field.widget.controller, value: field.widget.controller.value);
  }

  /// A key tells that the window is in use, and never types into the paper or presses something on it, also not once the cover is
  /// gone and it is still down. The button for full screen takes keys.
  KeyEventResult _onKey(KeyEvent event) {
    final key = event.physicalKey;
    // The engine brings its key states up to date, also from a mouse that moves over a window not in use: nobody pressed
    // anything, and a press it says is over is over here too.
    if (event.synthesized) {
      _keys.remove(key);
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      _keys.remove(key);
      if (!_covered) return KeyEventResult.ignored;
      _keys.add(key);
      final back = widget.focus?.onInput() ?? false;
      return back && !_outside ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    final here = event is KeyUpEvent ? _keys.remove(key) : _keys.contains(key);
    return here && !_outside ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  /// [outside]: covered for full screen, whether or not the window is in use.
  void _turn(bool covered, bool outside) {
    if (covered == _covered && outside == _outside) return;
    if (covered && !_covered) {
      _before = _last;
      _caret = _left?.node == _last ? _left : _caretOf(_last);
    }
    _covered = covered;
    _outside = outside;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || covered != _covered || outside != _outside) return;
      if (covered) {
        _closeAbove(context);
        // The button takes the focus.
        if (outside) _enter.requestFocus();
      } else {
        final before = _before, caret = _caret;
        _before = _caret = null;
        if (!(before?.context?.mounted ?? false) || !before!.canRequestFocus) return;
        before.requestFocus();
        final now = _caretOf(before);
        if (caret == null || now?.field != caret.field || now!.value.text != caret.value.text || !caret.value.selection.isValid) return;
        // The field reacts to the focus now, not after this.
        FocusManager.instance.applyFocusChangesIfNeeded();
        caret.field.selection = caret.value.selection;
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.control, widget.focus]),
    builder: (context, _) {
      final l10n = AppLocalizations.of(context);
      final c = widget.control;
      final focus = widget.focus;
      final outside = c.covered;
      final covered = outside || (focus?.covered ?? false);
      _turn(covered, outside);
      final button = _EnterButton(control: c, focus: outside ? _enter : null, main: outside);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (c.refused && !covered)
            Padding(
              key: const ValueKey('exam-fullscreen-refused'),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Semantics(liveRegion: true, child: Text(l10n.examFullscreenRefused)),
                  button,
                ],
              ),
            ),
          Flexible(
            key: const ValueKey('exam-fullscreen-paper'),
            child: Stack(
              alignment: Alignment.topCenter,
              children: [
                Visibility(
                  visible: !covered,
                  maintainState: true,
                  child: SelectionGate(enabled: !covered, offstage: covered, child: widget.child),
                ),
                if (covered)
                  Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) => focus?.hold(e.pointer),
                    onPointerUp: (e) => focus?.release(e.pointer),
                    onPointerCancel: (e) => focus?.release(e.pointer),
                    child: Center(
                      key: ValueKey(outside ? 'exam-fullscreen-cover' : 'exam-focus-cover'),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 16,
                          children: [
                            if (widget.notice case final notice?)
                              ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: notice),
                            Semantics(
                              container: true,
                              liveRegion: true,
                              child: Text(
                                outside ? l10n.examFullscreenCovered : l10n.examFocusCovered,
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            if (outside) button,
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

class _EnterButton extends StatelessWidget {
  const _EnterButton({required this.control, this.focus, this.main = false});
  final ExamFullscreenControl control;
  final FocusNode? focus;

  /// The one thing to do here.
  final bool main;

  @override
  Widget build(BuildContext context) => UButton(
    key: const ValueKey('exam-fullscreen-enter'),
    focusNode: focus,
    variant: main ? UButtonVariant.primary : UButtonVariant.secondary,
    busy: control.entering,
    onPressed: () => unawaited(control.enter()),
    icon: AppIcons.maximize,
    label: Text(AppLocalizations.of(context).examFullscreenEnter),
  );
}
