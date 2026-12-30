import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart' show StatefulNavigationShell;
import 'package:material_ui/material_ui.dart';

class _InertSelectionRegistrar implements SelectionRegistrar {
  const _InertSelectionRegistrar();

  @override
  void add(Selectable selectable) {}

  @override
  void remove(Selectable selectable) {}
}

const _inertRegistrar = _InertSelectionRegistrar();

bool _isLaidOutAndOnstage(RenderObject? ro, {RenderObject? stopAt}) {
  if (ro == null || !ro.attached) return false;
  var cur = ro;
  while (true) {
    if (cur is RenderOffstage && cur.offstage) return false;
    if (cur is RenderBox && !cur.hasSize) return false;
    if (cur == stopAt) break;
    final parent = cur.parent;
    if (parent is! RenderObject) break;
    cur = parent;
  }
  return true;
}

/// A [StaticSelectionContainerDelegate] that keeps one constant `SelectionRegistrarScope` in the
/// widget tree while holding back child registrations whenever [enabled] is false or before
/// layout finishes.
///
/// Swapping `SelectionContainer` for `SelectionContainer.disabled` changes the inherited
/// `SelectionRegistrarScope` identity, forcing `_SelectionKeepAlive` descendants inside lazy
/// slivers to re-register outside sliver layout and trip `sliver.dart` / `hasSize` assertions.
/// Meanwhile, passing an inert parent [registrar] on `SelectionContainer` while inactive keeps
/// unlaid-out transitioning routes (`SlideTransition`) out of the root `SelectionArea` without
/// changing `SelectionRegistrarScope` for any child.
class _GatedSelectionDelegate extends StaticSelectionContainerDelegate {
  _GatedSelectionDelegate(this._enabled, this._contextOf);

  final BuildContext? Function() _contextOf;
  bool _enabled;
  bool _disposed = false;
  bool _flushScheduled = false;
  final Set<Selectable> _held = <Selectable>{};
  final Set<Selectable> _forwarded = <Selectable>{};

  bool get enabled => _enabled;

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    if (!value) {
      for (final s in _forwarded.toList(growable: false)) {
        if (!_isSelectableDropped(s) && s.value.hasSelection) {
          s.dispatchSelectionEvent(const ClearSelectionEvent());
        }
        _forwarded.remove(s);
        _held.add(s);
        super.remove(s);
      }
      return;
    }
    _scheduleFlush();
  }

  /// Called by [_SelectionLayoutSpy] after a real layout pass finishes so selectables parked
  /// during warm-up frames or deferred layouts register without spinning idle frame callbacks.
  void onLayout() => _scheduleFlush();

  @override
  void add(Selectable selectable) {
    if (_disposed) return;
    if (_forwarded.contains(selectable) || !_held.add(selectable)) return;
    if (_enabled) _scheduleFlush();
  }

  @override
  Comparator<Selectable> get compareOrder => (a, b) {
    final origin = _contextOf()?.findRenderObject();
    if (!_isLaidOutAndOnstage(origin)) return 0;
    final ra = _renderObjectOf(a);
    final rb = _renderObjectOf(b);
    if ((ra != null && !_isLaidOutAndOnstage(ra, stopAt: origin)) || (rb != null && !_isLaidOutAndOnstage(rb, stopAt: origin))) {
      return 0;
    }
    final rectA = MatrixUtils.transformRect(a.getTransformTo(origin), a.boundingBoxes.first);
    final rectB = MatrixUtils.transformRect(b.getTransformTo(origin), b.boundingBoxes.first);
    final dy = rectA.top.compareTo(rectB.top);
    return dy != 0 ? dy : rectA.left.compareTo(rectB.left);
  };

  @override
  void remove(Selectable selectable) {
    if (_held.remove(selectable)) return;
    if (_forwarded.remove(selectable)) super.remove(selectable);
  }

  void _scheduleFlush() {
    if (_disposed || !_enabled || _held.isEmpty || _flushScheduled) return;
    _flushScheduled = true;
    // Schedule during transientCallbacks (before layout) so StaticSelectionContainerDelegate sees a
    // non-postFrameCallbacks phase and runs _updateSelectables after that frame's layout (never in a microtask).
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _flushScheduled = false;
      _flush();
    });
  }

  static RenderObject? _renderObjectOf(Selectable s) {
    if (s case final RenderObject ro) return ro;
    if (s case final State st) return st.mounted ? st.context.findRenderObject() : null;
    return null;
  }

  static bool _isSelectableDropped(Selectable s) {
    if (s case final RenderObject ro) return !ro.attached;
    if (s case final State st) return !st.mounted;
    return false;
  }

  void _flush() {
    if (_disposed || !_enabled || _held.isEmpty) return;
    final containerRo = _contextOf()?.findRenderObject();
    if (!_isLaidOutAndOnstage(containerRo)) return;
    final candidates = _held.toList(growable: false);
    for (final s in candidates) {
      if (_isSelectableDropped(s)) {
        _held.remove(s);
        continue;
      }
      final ro = _renderObjectOf(s);
      if (ro != null && !_isLaidOutAndOnstage(ro, stopAt: containerRo)) {
        // Leave unlaid-out / offstage selectables parked until onLayout or enabled flips again.
        continue;
      }
      _held.remove(s);
      if (_forwarded.add(s)) super.add(s);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _held.clear();
    _forwarded.clear();
    super.dispose();
  }
}

class _SelectionLayoutSpy extends SingleChildRenderObjectWidget {
  const _SelectionLayoutSpy({required this.onLayout, required super.child});

  final VoidCallback onLayout;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSelectionLayoutSpy(onLayout);

  @override
  void updateRenderObject(BuildContext context, _RenderSelectionLayoutSpy renderObject) {
    renderObject.onLayout = onLayout;
  }
}

class _RenderSelectionLayoutSpy extends RenderProxyBox {
  _RenderSelectionLayoutSpy(this.onLayout);

  VoidCallback onLayout;

  @override
  void performLayout() {
    super.performLayout();
    onLayout();
  }
}

/// Keeps content that is mounted while offstage or mid-transition from registering unlaid-out
/// selectables into the root `SelectionArea`, without ever changing the `SelectionRegistrarScope`
/// above [child].
class SelectionGate extends StatefulWidget {
  const SelectionGate({super.key, required this.enabled, this.offstage = false, required this.child});

  final bool enabled;
  final bool offstage;
  final Widget child;

  @override
  State<SelectionGate> createState() => _SelectionGateState();
}

class _SelectionGateState extends State<SelectionGate> {
  late final _delegate = _GatedSelectionDelegate(widget.enabled, () => mounted ? context : null);
  SelectionRegistrar? _parentRegistrar;
  bool _active = false;
  bool _everOnstage = false;
  bool _syncScheduled = false;

  void _latchOnstage() {
    if (!_everOnstage && !widget.offstage && _parentRegistrar != null) {
      _everOnstage = true;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _parentRegistrar = SelectionContainer.maybeOf(context);
    _latchOnstage();
    if (widget.enabled && _everOnstage && !_active) {
      _scheduleSync();
    }
  }

  @override
  void didUpdateWidget(SelectionGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    _latchOnstage();
    _delegate.enabled = widget.enabled;
    if (!widget.enabled) {
      _active = false;
    } else if (_everOnstage && !_active) {
      _scheduleSync();
    }
  }

  void _onLayout() {
    _delegate.onLayout();
    if (widget.enabled && _everOnstage && !_active) _scheduleSync();
  }

  void _scheduleSync() {
    if (!mounted || !widget.enabled || !_everOnstage || _active || _syncScheduled) return;
    _syncScheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted || !widget.enabled || !_everOnstage) return;
      final ready = _isLaidOutAndOnstage(context.findRenderObject());
      if (ready && !_active) {
        setState(() => _active = true);
        _delegate.onLayout();
      }
    });
  }

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _SelectionLayoutSpy(
    onLayout: _onLayout,
    child: !_everOnstage
        ? SelectionContainer.disabled(child: widget.child)
        : SelectionContainer(
            registrar: _active ? (_parentRegistrar ?? _inertRegistrar) : _inertRegistrar,
            delegate: _delegate,
            child: widget.child,
          ),
  );
}

/// Gates a route's selectables so they only participate in the root `SelectionArea` while this
/// route is the topmost active route and its transitions have settled.
class RouteSelectionGate extends StatelessWidget {
  const RouteSelectionGate({super.key, required this.animation, required this.secondaryAnimation, required this.child});

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isCurrent = ModalRoute.isCurrentOf(context) ?? true;
    return ListenableBuilder(
      listenable: Listenable.merge([animation, secondaryAnimation]),
      builder: (context, child) {
        final settled =
            isCurrent && animation.status == AnimationStatus.completed && secondaryAnimation.status == AnimationStatus.dismissed;
        return SelectionGate(enabled: settled, offstage: secondaryAnimation.status == AnimationStatus.completed, child: child!);
      },
      child: child,
    );
  }
}

/// The branch container for a StatefulShellRoute: go_router's IndexedStack container (only the
/// current branch laid out, the rest ticker-muted), with the hidden branches — and any branch
/// whose own route is currently offstage or covered by an opaque route — selection-gated.
Widget selectionGatedBranches(BuildContext context, StatefulNavigationShell shell, List<Widget> children) =>
    _ShellBranchGate(shell: shell, children: children);

class _ShellBranchGate extends StatelessWidget {
  const _ShellBranchGate({required this.shell, required this.children});

  final StatefulNavigationShell shell;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    final listenables = <Listenable>[
      if (route?.animation != null) route!.animation!,
      if (route?.secondaryAnimation != null) route!.secondaryAnimation!,
    ];
    Widget content() {
      final routeOffstage = route?.secondaryAnimation?.status == AnimationStatus.completed;
      final routeSettled =
          route == null ||
          (route.isCurrent &&
              (route.animation?.status ?? AnimationStatus.completed) == AnimationStatus.completed &&
              (route.secondaryAnimation?.status ?? AnimationStatus.dismissed) == AnimationStatus.dismissed);
      return IndexedStack(
        index: shell.currentIndex,
        children: [
          for (var i = 0; i < children.length; i++)
            TickerMode(
              enabled: i == shell.currentIndex,
              child: SelectionGate(
                enabled: routeSettled && i == shell.currentIndex,
                offstage: routeOffstage || i != shell.currentIndex,
                child: children[i],
              ),
            ),
        ],
      );
    }

    if (listenables.isEmpty) return content();
    return ListenableBuilder(listenable: Listenable.merge(listenables), builder: (_, _) => content());
  }
}

/// Drop-in replacement for [SlideTransition] whose render object skips paint-transform math when
/// `!hasSize` instead of tripping `RenderBox.size` assertions if `SelectableRegion`'s screen-order
/// sort walks through an unlaid-out transition.
class SafeSlideTransition extends AnimatedWidget {
  const SafeSlideTransition({super.key, required Animation<Offset> position, this.transformHitTests = true, this.textDirection, this.child})
    : super(listenable: position);

  Animation<Offset> get position => listenable as Animation<Offset>;
  final TextDirection? textDirection;
  final bool transformHitTests;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    var offset = position.value;
    if (textDirection == TextDirection.rtl) offset = Offset(-offset.dx, offset.dy);
    return _SafeFractionalTranslation(translation: offset, transformHitTests: transformHitTests, child: child);
  }
}

class _SafeFractionalTranslation extends SingleChildRenderObjectWidget {
  const _SafeFractionalTranslation({required this.translation, this.transformHitTests = true, super.child});

  final Offset translation;
  final bool transformHitTests;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSafeFractionalTranslation(translation: translation, transformHitTests: transformHitTests);

  @override
  void updateRenderObject(BuildContext context, _RenderSafeFractionalTranslation renderObject) {
    renderObject
      ..translation = translation
      ..transformHitTests = transformHitTests;
  }
}

class _RenderSafeFractionalTranslation extends RenderFractionalTranslation {
  _RenderSafeFractionalTranslation({required super.translation, super.transformHitTests});

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (!hasSize) return;
    super.applyPaintTransform(child, transform);
  }
}
