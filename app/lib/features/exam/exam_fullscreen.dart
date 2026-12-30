import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/layout/selection_gate.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../seb/seb_lock.dart';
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

/// Hides [child] (the paper) while [control] says it is covered: not seen, not read out, not reached with the keyboard, but
/// all its state is kept. Whatever was open above the paper is closed. The reason and the way into full screen take its
/// place. Once the browser has refused, the paper shows under a line that says so.
class ExamFullscreenCover extends StatefulWidget {
  const ExamFullscreenCover({super.key, required this.control, this.notice, required this.child});
  final ExamFullscreenControl control;

  /// Where a hand-in stands that has not arrived: said on the cover too, since the paper's own notice is hidden with it.
  final Widget? notice;
  final Widget child;

  @override
  State<ExamFullscreenCover> createState() => _ExamFullscreenCoverState();
}

class _ExamFullscreenCoverState extends State<ExamFullscreenCover> {
  final _enter = FocusNode(debugLabel: 'exam full screen');
  bool _covered = false;

  /// Where the student was when the cover came.
  FocusNode? _before;

  @override
  void dispose() {
    _enter.dispose();
    super.dispose();
  }

  void _turn(bool covered) {
    if (covered == _covered) return;
    if (covered) _before = FocusManager.instance.primaryFocus;
    _covered = covered;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || covered != _covered) return;
      if (covered) {
        _closeAbove(context);
        // The button takes the focus.
        _enter.requestFocus();
      } else {
        final before = _before;
        _before = null;
        if ((before?.context?.mounted ?? false) && before!.canRequestFocus) before.requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.control,
    builder: (context, _) {
      final l10n = AppLocalizations.of(context);
      final c = widget.control;
      _turn(c.covered);
      final covered = c.covered;
      final button = _EnterButton(control: c, focus: covered ? _enter : null, main: covered);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (c.refused)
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
                  Center(
                    key: const ValueKey('exam-fullscreen-cover'),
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
                              l10n.examFullscreenCovered,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                          button,
                        ],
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
