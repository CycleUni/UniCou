import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/courses/courses_repository.dart' show courseProvider;

/// A page of something the path names (a course, an activity…). go_router keeps one Page per path pattern, so going
/// from one course's page to the same page of another would keep the first one's State: what it loaded, what was
/// typed. Keyed by the path itself, the page starts over; a change of the query alone does not.
/// Built only once it is on top (see [BuiltOnTop]).
class KeyedRoute extends GoRoute {
  KeyedRoute({required super.path, required GoRouterWidgetBuilder builder, super.parentNavigatorKey, super.redirect, super.routes})
    : super(
        builder: (context, state) => BuiltOnTop(
          key: ValueKey(state.matchedLocation),
          location: state.matchedLocation,
          courseId: state.pathParameters['cid'],
          builder: (context) => builder(context, state),
        ),
      );
}

/// A page that waits to be seen before it is built. An address opens the whole stack of pages it names (the grading page, under it
/// the activity, under that the question bank, the course list): each of them would read what it shows although only the top one
/// is on screen. Such a page is built when the ones above it close, or when a back swipe starts to uncover it; once built it stays.
class BuiltOnTop extends ConsumerStatefulWidget {
  const BuiltOnTop({super.key, required this.location, required this.builder, this.courseId});

  /// The page's own `GoRouterState.matchedLocation`.
  final String location;
  final WidgetBuilder builder;

  /// The course the page belongs to. A page opened with the course frame under it starts the frame's read of the course at once:
  /// it brings the socket's ticket, which the page's live channel would otherwise ask for on its own.
  final String? courseId;

  @override
  ConsumerState<BuiltOnTop> createState() => _BuiltOnTopState();
}

class _BuiltOnTopState extends ConsumerState<BuiltOnTop> {
  GoRouterDelegate? _router;
  bool _shown = false;

  bool get _onTop {
    final config = _router!.currentConfiguration;
    return config.isEmpty || config.isError || config.last.matchedLocation == widget.location;
  }

  /// The page above may be on this page's navigator or on the root one.
  bool get _swiping => Navigator.of(context).userGestureInProgress || Navigator.of(context, rootNavigator: true).userGestureInProgress;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_shown) return;
    if (_router == null) {
      _router = GoRouter.maybeOf(context)?.routerDelegate;
      _router?.addListener(_onRoute);
    }
    // Covered by an opaque page: tickers are off. They also go on as pages come and leave, so only a back swipe counts.
    final uncovered = TickerMode.valuesOf(context).enabled && _swiping;
    if (_router == null || _onTop || uncovered) _show();
  }

  void _show() {
    _shown = true;
    _router?.removeListener(_onRoute);
    final cid = widget.courseId;
    if (cid == null || _router == null) return;
    // Only over the course frame, which reads the course anyway: an exam page has none, nor may a page pushed over another.
    final frame = _router!.currentConfiguration.matches.any(
      (m) => m is ShellRouteMatch && m.matches.any((x) => x.matchedLocation.startsWith('/courses/$cid/')),
    );
    if (!frame || _router!.currentConfiguration.matches.any((m) => m is ImperativeRouteMatch)) return;
    ref.read(courseProvider(cid));
  }

  void _onRoute() {
    if (!mounted || _shown || !_onTop) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onRoute());
      return;
    }
    setState(_show);
  }

  @override
  void dispose() {
    _router?.removeListener(_onRoute);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _shown ? widget.builder(context) : ColoredBox(color: Theme.of(context).scaffoldBackgroundColor, child: const SizedBox.expand());
}
