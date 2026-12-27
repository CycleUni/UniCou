import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';
import 'countdown.dart';

/// mm:ss for the projector. In the last [urgentMs] it turns bold, takes the accent colour, gains a timer icon
/// and a bar draining under the digits (so it never relies on colour alone); in the last [largeMs] it also
/// grows 25 %. Nothing blinks or pulses. At zero it settles into one still state: a timer-off icon and
/// "Time's up" (no digits, no flashing, no sound), and the ticker stops. The grow is one short ease, off
/// when the platform asks for no animations. The layout box stays the same size, so the page does not jump.
class ProjectorCountdown extends StatefulWidget {
  const ProjectorCountdown({
    super.key,
    required this.endsAt,
    required this.offsetMs,
    required this.style,
    this.urgentMs = 10000,
    this.largeMs = 3000,
  });

  final int endsAt;
  final int offsetMs;
  final TextStyle? style;
  final int urgentMs;
  final int largeMs;

  @override
  State<ProjectorCountdown> createState() => _ProjectorCountdownState();
}

class _ProjectorCountdownState extends State<ProjectorCountdown> {
  Timer? _timer;

  int get _left => widget.endsAt - (DateTime.now().millisecondsSinceEpoch + widget.offsetMs);

  @override
  void initState() {
    super.initState();
    // Quarter-second ticks keep the draining bar smooth; the digits only change once a second.
    _timer = Timer.periodic(const Duration(milliseconds: 250), (t) {
      if (!mounted) return;
      setState(() {});
      // Time is up: this was the last repaint; nothing keeps running.
      if (_left <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final left = _left;
    if (left <= 0) return _timeUp(context);
    final urgent = left <= widget.urgentMs;
    final large = left > 0 && left <= widget.largeMs;
    final base = widget.style?.numerals;
    final style = urgent
        ? base?.copyWith(color: c.brick, fontWeight: FontWeight.w800)
        : base?.copyWith(fontWeight: base.fontWeight ?? FontWeight.w700);
    final fontSize = (base?.fontSize ?? 14) * MediaQuery.textScalerOf(context).scale(1);
    return AnimatedScale(
      scale: large ? 1.25 : 1,
      alignment: Alignment.centerRight,
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200),
      child: Column(
        key: ValueKey(urgent ? 'countdown-urgent' : 'countdown-calm'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (urgent) ...[Icon(AppIcons.timer, color: c.brick, size: fontSize), const SizedBox(width: 8)],
              Text(Countdown.format(left), key: const ValueKey('countdown'), style: style),
            ],
          ),
          const SizedBox(height: 4),
          // The slot is always there; the bar only fills it in the last seconds.
          SizedBox(
            height: 6,
            width: fontSize * 4,
            child: urgent
                ? UProgressBar(
                    key: const ValueKey('countdown-bar'),
                    value: (left / widget.urgentMs).clamp(0.0, 1.0),
                    color: c.brick,
                    height: 6,
                  )
                : null,
          ),
        ],
      ),
    );
  }

  /// Time is up: the same two-line box as the running countdown (the page does not jump), still and in words with
  /// an icon, never by colour alone.
  Widget _timeUp(BuildContext context) {
    final c = context.appColors;
    final base = widget.style;
    final fontSize = (base?.fontSize ?? 14) * MediaQuery.textScalerOf(context).scale(1);
    final label = AppLocalizations.of(context).projectorTimeUp;
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Column(
        key: const ValueKey('countdown-timeup'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.timerOff, color: c.brick, size: fontSize),
              const SizedBox(width: 8),
              Text(
                label,
                key: const ValueKey('countdown'),
                style: base?.copyWith(color: c.brick, fontWeight: FontWeight.w800),
              ),
            ],
          ),
          // The bar's slot stays, empty.
          const SizedBox(height: 10),
        ],
      ),
    );
  }
}
