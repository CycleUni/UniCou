import 'dart:async';

import 'package:flutter/foundation.dart' show SynchronousFuture, kIsWeb;
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'page_leave_stub.dart' if (dart.library.js_interop) 'page_leave_web.dart';

/// Asks before the browser itself takes the person off a form with unsaved edits: its Back and Forward buttons, which
/// change the address without going through `PopScope`, and a reload or a closed tab. Goes inside the form's `PopScope`.
///
/// [install] must run before the router exists (main): the first observer hears of a new address first.
class BrowserLeaveGuard extends StatefulWidget {
  const BrowserLeaveGuard({super.key, required this.isDirty, required this.confirm, required this.child});

  final bool Function() isDirty;

  /// Asks the person; true to leave and lose the edits.
  final Future<bool> Function() confirm;
  final Widget child;

  static void install() {
    WidgetsBinding.instance.addObserver(_BrowserBack());
    if (kIsWeb) warnBeforeUnload(() => _guards.any((g) => g.widget.isDirty()));
  }

  static final List<_BrowserLeaveGuardState> _guards = [];

  @override
  State<BrowserLeaveGuard> createState() => _BrowserLeaveGuardState();
}

class _BrowserLeaveGuardState extends State<BrowserLeaveGuard> {
  /// Where the browser wants to go while the question is up (pressing Back again only changes this).
  RouteInformation? _wanted;

  @override
  void initState() {
    super.initState();
    BrowserLeaveGuard._guards.add(this);
  }

  @override
  void dispose() {
    BrowserLeaveGuard._guards.remove(this);
    super.dispose();
  }

  /// Not under another page: leaving that one keeps this form.
  bool get _inFront {
    BuildContext? at = context;
    while (at != null) {
      final route = ModalRoute.of(at);
      if (route == null) return true;
      if (!route.isCurrent) return false;
      at = route.navigator?.context;
    }
    return true;
  }

  bool _hold(RouteInformation to) {
    if (_wanted != null) {
      _wanted = to;
      return true;
    }
    if (!widget.isDirty() || !_inFront) return false;
    final provider = GoRouter.maybeOf(context)?.routeInformationProvider;
    if (provider == null) return false;
    _wanted = to;
    unawaited(_ask(provider));
    return true;
  }

  Future<void> _ask(GoRouteInformationProvider provider) async {
    final leave = await widget.confirm();
    final to = _wanted;
    _wanted = null;
    if (leave && to != null) {
      await provider.didPushRouteInformation(to);
    } else {
      // The browser has already changed the address: put this page's back.
      final here = provider.value;
      await SystemNavigator.routeInformationUpdated(uri: here.uri, state: here.state);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _BrowserBack with WidgetsBindingObserver {
  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) =>
      SynchronousFuture(BrowserLeaveGuard._guards.reversed.toList().any((g) => g._hold(routeInformation)));
}
