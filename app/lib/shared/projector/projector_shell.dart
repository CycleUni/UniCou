import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/projector_scale.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';
import '../widgets/projector_chrome.dart';
import 'projector_keys.dart';
import 'projector_platform.dart';
import 'projector_window_scope.dart';

/// The frame every projector page shares: the dark projector theme with text sized from the screen's short side
/// ([projectorFontSize]), safe margins, the top bar (close, title, connection badge, [trailing], full screen),
/// the [child] body (or [empty] while there is nothing to show), an optional [bottom] strip (progress, join
/// code and QR) and, over everything, a short shortcut hint and a cursor that hides when still.
///
/// Keys (see [projectorKeyFor]): Space, →, PageDown = [onStep] +1 (or scroll one page of [pager]); ←, PageUp =
/// the same −1; Esc = leave; F = full screen. They are read before the focus tree, so a clicker works
/// after the mouse or Tab has put the focus on a button (which is then not pressed); they are left alone while a text field has focus or a dialog is open.
/// While open the screen stays on (and the system bars hide on a phone or tablet); leaving restores both.
///
/// [courseId] is optional: a page without a course (the join code) has no live connection to show.
class ProjectorShell extends ConsumerStatefulWidget {
  const ProjectorShell({
    super.key,
    this.courseId,
    this.title,
    this.sync = const ProjectorSync(),
    this.trailing,
    required this.child,
    this.empty,
    this.bottom,
    this.onStep,
    this.pager,
    this.fallbackLocation,
  });

  final String? courseId;
  final String? title;
  final ProjectorSync sync;
  final Widget? trailing;
  final Widget child;

  /// Shown instead of [child] while there is nothing to show.
  final Widget? empty;

  /// The strip under the body.
  final Widget? bottom;

  /// Next (+1) / previous (−1) step, e.g. the item of a set.
  final ValueChanged<int>? onStep;

  /// A scrolling body: with no [onStep], next / previous page it.
  final ScrollController? pager;

  /// Where leaving goes when there is nothing to pop (the page was reloaded or deep-linked, so it is
  /// the only route): without it the close button, Esc and the system back would all do nothing and
  /// the teacher would be stuck on the projector. Defaults to the course's live tab, or Home with
  /// no course; the attendance code passes its own tab.
  final String? fallbackLocation;

  /// How long the shortcut hint stays, and how long the pointer may rest before it hides.
  static const hintDuration = Duration(seconds: 6);
  static const cursorIdle = Duration(seconds: 3);

  @override
  ConsumerState<ProjectorShell> createState() => _ProjectorShellState();
}

class _ProjectorShellState extends ConsumerState<ProjectorShell> {
  final _hint = ValueNotifier<bool>(true);
  final _cursorHidden = ValueNotifier<bool>(false);
  Timer? _hintTimer;
  Timer? _cursorTimer;
  late final ProjectorPlatform _platform = ref.read(projectorPlatformProvider);

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    _hintTimer = Timer(ProjectorShell.hintDuration, () => _hint.value = false);
    _cursorTimer = Timer(ProjectorShell.cursorIdle, () => _cursorHidden.value = true);
    unawaited(_platform.enter());
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    _hintTimer?.cancel();
    _cursorTimer?.cancel();
    _windowTimer?.cancel();
    _hint.dispose();
    _cursorHidden.dispose();
    unawaited(_platform.exit());
    super.dispose();
  }

  bool get _canStep => !_windowStays && (widget.onStep != null || widget.pager != null);

  /// Leaving is already under way: a second close tap, Esc or system back in the same moment must
  /// not pop a second route under the projector (the console, then the course list).
  bool _leaving = false;

  /// The browser did not let this page close its window ([_closeWindow]): only the words that say so are shown.
  bool _windowStays = false;
  Timer? _windowTimer;

  /// The projector in a window of its own: leaving closes it, and never uncovers the console under the page.
  void _closeWindow() {
    ref.read(projectorWindowProvider).close();
    _windowTimer = Timer(const Duration(milliseconds: 500), () {
      _leaving = false;
      setState(() => _windowStays = true);
    });
  }

  /// The one way out, shared by the close button, Esc and the system back (through the [PopScope]
  /// in [build]): pop when there is a route under this one, else go to [ProjectorShell.fallbackLocation]
  /// so a reloaded or deep-linked projector page is never a dead end. A direct `pop` is deliberate:
  /// `maybePop` would ask this page's own [PopScope] and loop back here.
  void _leave() {
    if (_leaving || !mounted) return;
    _leaving = true;
    if (inProjectorWindow(context, ref)) return _closeWindow();
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    final fallback = widget.fallbackLocation ?? (widget.courseId == null ? '/home' : '/courses/${widget.courseId}/live');
    try {
      context.go(fallback);
    } on Object {
      // No router above this page (a test, an imperative route): nothing to fall back to, and the
      // page stays rather than throwing in the teacher's face.
      _leaving = false;
    }
  }

  void _pointerMoved() {
    _cursorHidden.value = false;
    _cursorTimer?.cancel();
    _cursorTimer = Timer(ProjectorShell.cursorIdle, () => _cursorHidden.value = true);
  }

  /// A text field has focus: its keys are its own.
  bool get _typing => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;

  /// Keys whose press this page took: their repeats and release are ours too, so a focused button never sees half of
  /// a Space.
  final _taken = <LogicalKeyboardKey>{};

  /// Runs before the focus tree (an early handler), so Space steps even when a button has the focus, and the button
  /// is not pressed as well.
  KeyEventResult _onKey(KeyEvent event) {
    if (!mounted) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) {
      if (_taken.contains(event.logicalKey)) {
        if (event is KeyUpEvent) _taken.remove(event.logicalKey);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    // Another route (a dialog, a sheet) is on top: not ours.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return KeyEventResult.ignored;
    final kb = HardwareKeyboard.instance;
    final action = projectorKeyFor(event.logicalKey, control: kb.isControlPressed, alt: kb.isAltPressed, meta: kb.isMetaPressed);
    if (action == null || _typing) return KeyEventResult.ignored;
    switch (action) {
      case ProjectorKey.next:
      case ProjectorKey.previous:
        if (!_canStep) return KeyEventResult.ignored;
        _step(action == ProjectorKey.next ? 1 : -1);
      case ProjectorKey.exit:
        _leave();
      case ProjectorKey.fullscreen:
        if (!_platform.canFullscreen) return KeyEventResult.ignored;
        unawaited(_platform.toggleFullscreen());
    }
    _taken.add(event.logicalKey);
    _hint.value = false;
    return KeyEventResult.handled;
  }

  void _step(int delta) {
    final onStep = widget.onStep;
    if (onStep != null) return onStep(delta);
    final c = widget.pager;
    if (c == null || !c.hasClients) return;
    final p = c.position;
    final to = (p.pixels + delta * p.viewportDimension * 0.9).clamp(p.minScrollExtent, p.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      c.jumpTo(to);
    } else {
      unawaited(c.animateTo(to, duration: const Duration(milliseconds: 250), curve: Curves.easeOut));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final insets = projectorSafeInsets(size);
    // An upright page is full to the bottom edge (the QR code's text): there the hint gets room of its own.
    final upright = size.height > size.width;
    final hint = ValueListenableBuilder<bool>(
      valueListenable: _hint,
      builder: (context, show, _) => show
          ? _ShortcutHint(
              canStep: _canStep,
              scrolls: widget.onStep == null,
              canFullscreen: _platform.canFullscreen,
              mobile: _platform.isMobile,
            )
          : const SizedBox.shrink(),
    );
    final content = UPage(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: Stack(
        children: [
          SafeArea(
            child: Padding(
              padding: insets,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ProjectorTopBar(
                    courseId: widget.courseId,
                    title: _windowStays ? null : widget.title,
                    sync: widget.sync,
                    trailing: _windowStays ? null : widget.trailing,
                    onClose: _leave,
                    onFullscreen: _platform.canFullscreen ? () => unawaited(_platform.toggleFullscreen()) : null,
                  ),
                  Expanded(
                    child: _windowStays
                        ? ProjectorEmpty(icon: AppIcons.check, text: AppLocalizations.of(context).accountWindowDone)
                        : widget.empty ?? widget.child,
                  ),
                  if (widget.bottom != null && !_windowStays) Padding(padding: const EdgeInsets.only(top: 12), child: widget.bottom),
                  if (upright) Padding(padding: const EdgeInsets.only(top: 8), child: hint),
                ],
              ),
            ),
          ),
          if (!upright) Positioned(left: insets.left, right: insets.right, bottom: 4, child: hint),
        ],
      ),
    );
    // The system back takes the same way out as the close button and Esc ([_leave]): held here so
    // it also works when there is nothing to pop, instead of leaving the app or doing nothing.
    // A dialog above this page is its own route and still pops first.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: ValueListenableBuilder<bool>(
        valueListenable: _cursorHidden,
        child: content,
        builder: (context, hidden, child) =>
            MouseRegion(cursor: hidden ? SystemMouseCursors.none : MouseCursor.defer, onHover: (_) => _pointerMoved(), child: child),
      ),
    );
  }
}

/// The keys that work, as a small pill at the bottom edge that ignores the pointer (over the page; below it on an upright screen).
class _ShortcutHint extends StatelessWidget {
  const _ShortcutHint({required this.canStep, required this.scrolls, required this.canFullscreen, required this.mobile});

  final bool canStep;
  final bool scrolls;
  final bool canFullscreen;
  final bool mobile;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    final parts = [
      if (canStep) scrolls ? l10n.projectorHintScroll : l10n.projectorHintStep,
      if (canFullscreen && !mobile) l10n.projectorHintFullscreen,
      if (!mobile) l10n.projectorHintExit,
      if (mobile && portrait) l10n.projectorHintLandscape,
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    final text = parts.join('  ·  ');
    // Chrome hint pill: never selectable, never I-beam.
    return SelectionContainer.disabled(
      child: IgnorePointer(
        child: Semantics(
          label: text,
          excludeSemantics: true,
          child: Center(
            heightFactor: 1,
            child: DecoratedBox(
              key: const ValueKey('projector-hint'),
              decoration: BoxDecoration(
                color: c.card,
                border: Border.all(color: c.rule),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: c.muted),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A projector page with nothing to show yet: a large [text], an optional [hint] under it, centred. Never an
/// empty black screen.
class ProjectorEmpty extends StatelessWidget {
  const ProjectorEmpty({super.key, required this.text, this.hint, this.icon = AppIcons.hourglass});

  final String text;
  final String? hint;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: c.muted),
            const SizedBox(height: 16),
            Semantics(
              header: true,
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            if (hint != null) ...[
              const SizedBox(height: 12),
              Text(
                hint!,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(color: c.muted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Content of a natural size (a column of rows) that scales down, all of it together, to fit [maxHeight] and the
/// width (it is laid out at least [minWidth] wide, so a narrow screen shrinks it instead of overflowing). It never
/// grows; only the room for it is the page's to give.
class ProjectorFit extends StatelessWidget {
  const ProjectorFit({super.key, required this.child, this.maxHeight = double.infinity, this.minWidth = 0});

  final Widget child;
  final double maxHeight;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.topStart,
          child: SizedBox(width: math.max(box.maxWidth, minWidth), child: child),
        ),
      ),
    );
  }
}
