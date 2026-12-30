import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoFullscreenDialogTransition, CupertinoPageTransition, CupertinoRouteTransitionMixin;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'page_transitions_common.dart';

/// Gives transition builders access to [PageRoute.controller] without suppressing analyzer warnings.
mixin _PageRouteControllerAccess<T> on PageRoute<T> {
  static AnimationController? maybeControllerOf<T>(PageRoute<T> route) => route.controller;
}

/// The native Cupertino transition, sharing selection gating, ground painting, and reduced-motion handling.
/// On iOS, [allowContentGesture] also enables full-content-area horizontal pop swipes
/// (matching iOS 26's `interactiveContentPopGestureRecognizer`).
class CupertinoAppPageTransitionsBuilder extends GatedPageTransitionsBuilder {
  const CupertinoAppPageTransitionsBuilder({this.allowContentGesture = false});

  final bool allowContentGesture;

  @override
  Duration get transitionDuration => CupertinoRouteTransitionMixin.kTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition => CupertinoPageTransition.delegatedTransition;

  @override
  Widget buildAnimatedTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final linearTransition = route.popGestureInProgress;
    if (route.fullscreenDialog) {
      return CupertinoFullscreenDialogTransition(
        primaryRouteAnimation: animation,
        secondaryRouteAnimation: secondaryAnimation,
        linearTransition: linearTransition,
        child: child,
      );
    }
    return CupertinoPageTransition(
      primaryRouteAnimation: animation,
      secondaryRouteAnimation: secondaryAnimation,
      linearTransition: linearTransition,
      child: _IosBackGestureDetector<T>(
        allowContentGesture: allowContentGesture,
        enabledCallback: () =>
            route.popGestureEnabled && route.navigator != null && _PageRouteControllerAccess.maybeControllerOf(route) != null,
        onStartPopGesture: () => _IosBackGestureController<T>(
          navigator: route.navigator!,
          controller: _PageRouteControllerAccess.maybeControllerOf(route)!,
          getIsCurrent: () => route.isCurrent,
          getIsActive: () => route.isActive,
        ),
        child: child,
      ),
    );
  }
}

/// Horizontal drag recognizer that accepts only forward (pop-direction) drags and, when
/// [requireHorizontalDominance] is set, yields early to vertical or reverse gestures.
class _ForwardPopDragGestureRecognizer extends HorizontalDragGestureRecognizer {
  _ForwardPopDragGestureRecognizer({
    required this.textDirection,
    this.requireHorizontalDominance = false,
    super.debugOwner,
    super.supportedDevices,
  }) {
    onlyAcceptDragOnThreshold = true;
    dragStartBehavior = DragStartBehavior.down;
  }

  TextDirection textDirection;
  final bool requireHorizontalDominance;

  final Map<int, Offset> _initialGlobalPositions = <int, Offset>{};
  final Set<int> _rejectedPointers = <int>{};
  double _lastVerticalDelta = 0.0;
  bool dragStarted = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _initialGlobalPositions[event.pointer] = event.position;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      if (_rejectedPointers.contains(event.pointer)) return;
      if (!dragStarted) {
        final start = _initialGlobalPositions[event.pointer];
        if (start != null) {
          final moved = event.position - start;
          final forward = textDirection == TextDirection.rtl ? -moved.dx : moved.dx;
          final vertical = moved.dy.abs();
          _lastVerticalDelta = vertical;
          final slop = computeHitSlop(event.kind, gestureSettings);
          if (forward < -slop || (vertical > slop && vertical >= forward.abs())) {
            _rejectedPointers.add(event.pointer);
            resolvePointer(event.pointer, GestureDisposition.rejected);
            return;
          }
        }
      }
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) {
    final slop = computeHitSlop(pointerDeviceKind, gestureSettings);
    final forward = textDirection == TextDirection.rtl ? -globalDistanceMoved : globalDistanceMoved;
    if (forward <= slop) return false;
    if (requireHorizontalDominance && forward <= _lastVerticalDelta * 1.5) return false;
    return true;
  }

  @override
  void rejectGesture(int pointer) {
    _initialGlobalPositions.remove(pointer);
    _rejectedPointers.remove(pointer);
    super.rejectGesture(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _initialGlobalPositions.clear();
    _rejectedPointers.clear();
    _lastVerticalDelta = 0.0;
    dragStarted = false;
    super.didStopTrackingLastPointer(pointer);
  }

  @override
  void dispose() {
    _initialGlobalPositions.clear();
    _rejectedPointers.clear();
    super.dispose();
  }
}

const double _kBackGestureWidth = 20.0;
const double _kMinFlingVelocity = 1.0; // Screen widths per second.
const Duration _kDroppedSwipePageAnimationDuration = Duration(milliseconds: 350);
const Set<PointerDeviceKind> _kContentPopDevices = <PointerDeviceKind>{
  PointerDeviceKind.touch,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
};

class _IosBackGestureDetector<T> extends StatefulWidget {
  const _IosBackGestureDetector({
    required this.allowContentGesture,
    required this.enabledCallback,
    required this.onStartPopGesture,
    required this.child,
  });

  final bool allowContentGesture;
  final ValueGetter<bool> enabledCallback;
  final ValueGetter<_IosBackGestureController<T>> onStartPopGesture;
  final Widget child;

  @override
  State<_IosBackGestureDetector<T>> createState() => _IosBackGestureDetectorState<T>();
}

class _IosBackGestureDetectorState<T> extends State<_IosBackGestureDetector<T>> {
  _IosBackGestureController<T>? _backGestureController;
  _ForwardPopDragGestureRecognizer? _activeRecognizer;
  final Set<int> _edgePointers = <int>{};

  late final _ForwardPopDragGestureRecognizer _edgeRecognizer;
  _ForwardPopDragGestureRecognizer? _contentRecognizer;

  _ForwardPopDragGestureRecognizer _createRecognizer({bool requireHorizontalDominance = false, Set<PointerDeviceKind>? supportedDevices}) {
    late final _ForwardPopDragGestureRecognizer recognizer;
    recognizer =
        _ForwardPopDragGestureRecognizer(
            textDirection: TextDirection.ltr,
            requireHorizontalDominance: requireHorizontalDominance,
            supportedDevices: supportedDevices,
            debugOwner: this,
          )
          ..onStart = ((details) => _handleDragStart(recognizer, details))
          ..onUpdate = ((details) => _handleDragUpdate(recognizer, details))
          ..onEnd = ((details) => _handleDragEnd(recognizer, details))
          ..onCancel = () => _handleDragCancel(recognizer);
    return recognizer;
  }

  @override
  void initState() {
    super.initState();
    _edgeRecognizer = _createRecognizer();
    if (widget.allowContentGesture) {
      _contentRecognizer = _createRecognizer(requireHorizontalDominance: true, supportedDevices: _kContentPopDevices);
    }
  }

  @override
  void didUpdateWidget(_IosBackGestureDetector<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.allowContentGesture && _contentRecognizer == null) {
      _contentRecognizer = _createRecognizer(requireHorizontalDominance: true, supportedDevices: _kContentPopDevices);
    } else if (!widget.allowContentGesture && _contentRecognizer != null) {
      if (_activeRecognizer == _contentRecognizer) {
        _handleDragCancel(_contentRecognizer!);
      }
      _contentRecognizer!.dispose();
      _contentRecognizer = null;
    }
  }

  @override
  void dispose() {
    _edgeRecognizer.dispose();
    _contentRecognizer?.dispose();
    _contentRecognizer = null;
    _edgePointers.clear();
    if (_backGestureController != null) {
      final controller = _backGestureController!;
      _backGestureController = null;
      _activeRecognizer = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (controller.navigator.mounted) {
          controller.navigator.didStopUserGesture();
        }
      });
    }
    super.dispose();
  }

  void _handleDragStart(_ForwardPopDragGestureRecognizer recognizer, DragStartDetails details) {
    assert(mounted);
    if (_backGestureController != null) return;
    _activeRecognizer = recognizer;
    recognizer.dragStarted = true;
    _backGestureController = widget.onStartPopGesture();
  }

  void _handleDragUpdate(_ForwardPopDragGestureRecognizer recognizer, DragUpdateDetails details) {
    assert(mounted);
    if (_activeRecognizer != recognizer || _backGestureController == null) return;
    final width = context.size?.width ?? 0;
    if (width <= 0) return;
    _backGestureController!.dragUpdate(_convertToLogical(details.primaryDelta! / width));
  }

  void _handleDragEnd(_ForwardPopDragGestureRecognizer recognizer, DragEndDetails details) {
    assert(mounted);
    if (_activeRecognizer != recognizer || _backGestureController == null) return;
    final width = context.size?.width ?? 0;
    final velocity = width > 0 ? _convertToLogical(details.velocity.pixelsPerSecond.dx / width) : 0.0;
    _backGestureController!.dragEnd(velocity);
    _backGestureController = null;
    _activeRecognizer = null;
  }

  void _handleDragCancel(_ForwardPopDragGestureRecognizer recognizer) {
    assert(mounted);
    if (_activeRecognizer != recognizer) return;
    _backGestureController?.dragEnd(0.0);
    _backGestureController = null;
    _activeRecognizer = null;
  }

  void _handleEdgePointerDown(PointerDownEvent event) {
    if (widget.enabledCallback() && _backGestureController == null) {
      _edgePointers.add(event.pointer);
      _edgeRecognizer.addPointer(event);
    }
  }

  void _handleContentPointerDown(PointerDownEvent event) {
    if (_edgePointers.remove(event.pointer)) return;
    final contentRecognizer = _contentRecognizer;
    if (contentRecognizer != null && widget.enabledCallback() && _backGestureController == null) {
      contentRecognizer.addPointer(event);
    }
  }

  double _convertToLogical(double value) => switch (Directionality.of(context)) {
    TextDirection.rtl => -value,
    TextDirection.ltr => value,
  };

  @override
  Widget build(BuildContext context) {
    assert(debugCheckHasDirectionality(context));
    final textDirection = Directionality.of(context);
    _edgeRecognizer.textDirection = textDirection;
    _contentRecognizer?.textDirection = textDirection;
    final leadingPadding = switch (textDirection) {
      TextDirection.rtl => MediaQuery.paddingOf(context).right,
      TextDirection.ltr => MediaQuery.paddingOf(context).left,
    };
    final content = Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        PositionedDirectional(
          start: 0.0,
          width: math.max(leadingPadding, _kBackGestureWidth),
          top: 0.0,
          bottom: 0.0,
          child: Listener(onPointerDown: _handleEdgePointerDown, behavior: HitTestBehavior.translucent),
        ),
      ],
    );
    if (!widget.allowContentGesture) return content;
    return Listener(onPointerDown: _handleContentPointerDown, behavior: HitTestBehavior.translucent, child: content);
  }
}

class _IosBackGestureController<T> {
  _IosBackGestureController({required this.navigator, required this.controller, required this.getIsActive, required this.getIsCurrent}) {
    navigator.didStartUserGesture();
  }

  final AnimationController controller;
  final NavigatorState navigator;
  final ValueGetter<bool> getIsActive;
  final ValueGetter<bool> getIsCurrent;

  void dragUpdate(double delta) {
    controller.value -= delta;
  }

  void dragEnd(double velocity) {
    const animationCurve = Curves.fastEaseInToSlowEaseOut;
    final isCurrent = getIsCurrent();
    final bool animateForward;
    if (!isCurrent) {
      animateForward = getIsActive();
    } else if (velocity.abs() >= _kMinFlingVelocity) {
      animateForward = velocity <= 0;
    } else {
      animateForward = controller.value > 0.5;
    }

    if (animateForward) {
      unawaited(controller.animateTo(1.0, duration: _kDroppedSwipePageAnimationDuration, curve: animationCurve));
    } else {
      if (isCurrent) {
        navigator.pop();
      }
      if (controller.isAnimating) {
        unawaited(controller.animateBack(0.0, duration: _kDroppedSwipePageAnimationDuration, curve: animationCurve));
      }
    }

    if (controller.isAnimating) {
      late final AnimationStatusListener animationStatusCallback;
      animationStatusCallback = (AnimationStatus status) {
        navigator.didStopUserGesture();
        controller.removeStatusListener(animationStatusCallback);
      };
      controller.addStatusListener(animationStatusCallback);
    } else {
      navigator.didStopUserGesture();
    }
  }
}
