import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Keeps the screen on while anyone holds it: a projector page, a question or an attendance sheet being run, a paper
/// being written. One owner, because the runner knows only on and off (`FLAG_KEEP_SCREEN_ON` / `isIdleTimerDisabled`):
/// a projector page that closes must not let the screen under it go dark.
class KeepAwake {
  KeepAwake._();

  static final instance = KeepAwake._();
  static const _channel = MethodChannel('com.cycleuni.unicou/projector');

  final _holders = <Object>{};

  Future<void> hold(Object holder) async {
    if (_holders.add(holder) && _holders.length == 1) await _set(true);
  }

  Future<void> release(Object holder) async {
    if (_holders.remove(holder) && _holders.isEmpty) await _set(false);
  }

  @visibleForTesting
  void reset() => _holders.clear();

  Future<void> _set(bool on) async {
    try {
      await _channel.invokeMethod<void>('keepAwake', on);
    } on Object {
      // No runner support (tests, an old build): the screen may sleep, nothing else.
    }
  }
}

/// The screen of a phone or tablet stays on while [on] and this widget's page is the one shown. Nothing on the web.
class KeepAwakeWhile extends StatefulWidget {
  const KeepAwakeWhile({super.key, required this.on, required this.child});

  final bool on;
  final Widget child;

  @override
  State<KeepAwakeWhile> createState() => _KeepAwakeWhileState();
}

class _KeepAwakeWhileState extends State<KeepAwakeWhile> {
  static bool get _supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  void _apply() {
    if (!_supported) return;
    // A tab that is not shown, or a page under another one.
    final on = widget.on && TickerMode.valuesOf(context).enabled;
    unawaited(on ? KeepAwake.instance.hold(this) : KeepAwake.instance.release(this));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _apply();
  }

  @override
  void didUpdateWidget(KeepAwakeWhile old) {
    super.didUpdateWidget(old);
    _apply();
  }

  @override
  void dispose() {
    unawaited(KeepAwake.instance.release(this));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
