import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';

/// A brick-red square stamp (3px frame, big serif text, tilted -6 degrees) with an optional time line.
///
/// With [animate] it "lands" on first build: scale 1.15 -> 1.0 and fade in over 200 ms. The animation is
/// skipped when `MediaQuery.disableAnimations` is on.
class StampMark extends StatefulWidget {
  const StampMark(this.text, {super.key, this.size = 88, this.subtitle, this.color, this.animate = true});

  final String text;

  /// Edge length of the stamp.
  final double size;

  /// Small line under the text, e.g. the time.
  final String? subtitle;

  /// Brick unless set.
  final Color? color;
  final bool animate;

  static const duration = Duration(milliseconds: 200);
  static const tilt = -6 * math.pi / 180;
  static const frameWidth = 3.0;

  @override
  State<StampMark> createState() => _StampMarkState();
}

class _StampMarkState extends State<StampMark> with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(vsync: this, duration: StampMark.duration);
  late final Animation<double> _curve = CurvedAnimation(parent: _ctl, curve: Curves.easeOut);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!widget.animate || MediaQuery.disableAnimationsOf(context)) {
      _ctl.value = 1;
    } else {
      _ctl.forward();
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final s = widget.size;
    final ink = widget.color ?? c.brick;
    final label = AppTypography.serifStyle(s * 0.36, ink, height: 1.1);
    final sub = Theme.of(context).textTheme.labelSmall!.copyWith(color: ink, fontSize: math.max(9, s * 0.12), fontWeight: FontWeight.w700);
    final stamp = Transform.rotate(
      angle: StampMark.tilt,
      child: SizedBox(
        width: s,
        height: s,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: ink, width: StampMark.frameWidth),
            borderRadius: BorderRadius.circular(AppRadius.tag),
          ),
          child: Padding(
            padding: EdgeInsets.all(s * 0.08),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(widget.text, style: label, maxLines: 1),
                  ),
                ),
                if (widget.subtitle != null) ...[
                  SizedBox(height: s * 0.04),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(widget.subtitle!, style: sub, maxLines: 1),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return Semantics(
      label: [widget.text, if (widget.subtitle != null) widget.subtitle!].join(' '),
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _curve,
          builder: (context, child) => Opacity(
            opacity: _curve.value,
            child: Transform.scale(scale: 1.15 - 0.15 * _curve.value, child: child),
          ),
          child: stamp,
        ),
      ),
    );
  }
}
