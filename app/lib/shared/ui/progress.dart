import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';

/// A thin turning arc in ink-blue. With reduce-motion on it holds still.
class USpinner extends StatefulWidget {
  const USpinner({super.key, this.size = AppIconSize.xl, this.strokeWidth = 2.5, this.color, this.semanticLabel});

  final double size;
  final double strokeWidth;
  final Color? color;
  final String? semanticLabel;

  @override
  State<USpinner> createState() => _USpinnerState();
}

class _USpinnerState extends State<USpinner> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _turn.stop();
    } else if (!_turn.isAnimating) {
      _turn.repeat();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Semantics(
      label: widget.semanticLabel,
      liveRegion: widget.semanticLabel != null,
      child: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _turn,
          builder: (_, _) => CustomPaint(
            painter: _ArcPainter(turn: _turn.value, color: widget.color ?? c.accent, track: c.rule, stroke: widget.strokeWidth),
          ),
        ),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter({required this.turn, required this.color, required this.track, required this.stroke});

  final double turn;
  final Color color;
  final Color track;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, math.pi * 2, false, p..color = track);
    canvas.drawArc(rect, turn * math.pi * 2 - math.pi / 2, math.pi * 0.6, false, p..color = color);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.turn != turn || old.color != color || old.track != track || old.stroke != stroke;
}

/// A 4px ruled bar. [value] null = still working (a short segment sweeps across; still with reduce-motion).
class UProgressBar extends StatefulWidget {
  const UProgressBar({super.key, this.value, this.mark, this.color, this.height = 4, this.semanticLabel});

  final double? value;

  /// A notch at this share of the bar, where what it counts changes its meaning.
  final double? mark;
  final Color? color;
  final double height;
  final String? semanticLabel;

  @override
  State<UProgressBar> createState() => _UProgressBarState();
}

class _UProgressBarState extends State<UProgressBar> with SingleTickerProviderStateMixin {
  late final AnimationController _sweep = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  void _sync() {
    final run = widget.value == null && !MediaQuery.disableAnimationsOf(context);
    if (run && !_sweep.isAnimating) {
      _sweep.repeat();
    } else if (!run) {
      _sweep.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(UProgressBar old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final fill = widget.color ?? c.accent;
    final v = widget.value?.clamp(0.0, 1.0);
    return Semantics(
      label: widget.semanticLabel,
      value: v == null ? null : '${(v * 100).round()}%',
      child: SizedBox(
        height: widget.height,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(widget.height / 2),
          child: ColoredBox(
            color: c.rule,
            child: AnimatedBuilder(
              animation: _sweep,
              builder: (_, _) => LayoutBuilder(
                builder: (_, box) {
                  final w = box.maxWidth;
                  final (left, width) = v != null ? (0.0, w * v) : ((w * 1.3) * _sweep.value - w * 0.3, w * 0.3);
                  return Stack(
                    children: [
                      Positioned(
                        left: Directionality.of(context) == TextDirection.ltr ? left : null,
                        right: Directionality.of(context) == TextDirection.rtl ? left : null,
                        top: 0,
                        bottom: 0,
                        width: width,
                        child: ColoredBox(color: fill),
                      ),
                      if (widget.mark case final mark?)
                        PositionedDirectional(
                          start: w * mark.clamp(0.0, 1.0) - 1,
                          top: 0,
                          bottom: 0,
                          width: 2,
                          child: ColoredBox(key: const ValueKey('progress-mark'), color: c.ink),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
