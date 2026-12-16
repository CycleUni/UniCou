import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// mm:ss until [endsAt] (server ms), using the live clock offset (C-SYS-03). Shows 00:00 when past.
class Countdown extends StatefulWidget {
  const Countdown({super.key, required this.endsAt, required this.offsetMs, this.style, this.onDone, this.urgentWithin, this.urgentColor});

  final int endsAt;
  final int offsetMs;
  final TextStyle? style;
  final VoidCallback? onDone;

  /// Within this much of the end the digits take [urgentColor] (brick: "what is happening now").
  final Duration? urgentWithin;
  final Color? urgentColor;

  static String format(int ms) {
    final s = (ms / 1000).ceil().clamp(0, 359999);
    final m = s ~/ 60;
    return '${m.toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  State<Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<Countdown> {
  Timer? _timer;
  bool _done = false;

  int get _left => widget.endsAt - (DateTime.now().millisecondsSinceEpoch + widget.offsetMs);

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      if (!_done && _left <= 0) {
        _done = true;
        widget.onDone?.call();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = _left;
    final within = widget.urgentWithin;
    final urgent = within != null && widget.urgentColor != null && left <= within.inMilliseconds;
    return Text(
      Countdown.format(left),
      key: const ValueKey('countdown'),
      style: urgent ? (widget.style ?? const TextStyle()).copyWith(color: widget.urgentColor) : widget.style,
    );
  }
}
