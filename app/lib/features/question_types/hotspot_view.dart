import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../activities/media_image.dart';
import 'hotspot.dart';

/// The picture of a hotspot item with what is drawn on it: the student's tap, the class's taps, the correct regions.
/// With [onTap] a tap reports where on the picture it landed, and the picture's height ÷ width.
///
/// The picture comes through the same authorised download as any question image (so the exam browser rules cover it).
class HotspotImage extends ConsumerWidget {
  const HotspotImage({
    super.key,
    required this.fileId,
    this.regions = const [],
    this.tolerance = 0,
    this.mine,
    this.points = const [],
    this.onTap,
    this.maxHeight = 420,
  });

  final String fileId;
  final List<HotspotRegion> regions;
  final double tolerance;
  final TapPoint? mine;

  /// The class's taps (no names).
  final List<TapPoint> points;
  final void Function(TapPoint point, double aspect)? onTap;
  final double maxHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final bytes = ref.watch(mediaBytesProvider((fileId: fileId, url: null)));
    final data = bytes.value;
    final c = context.appColors;
    if (data == null || data.isEmpty) {
      return SizedBox(
        height: 160,
        child: Center(child: bytes.isLoading ? const USpinner(size: 20, strokeWidth: 2) : Icon(AppIcons.imageOff, color: c.muted)),
      );
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Semantics(
          image: true,
          label: l10n.hotspotImageLabel,
          // The Stack takes the picture's own size, so fractions of the Stack are fractions of the picture.
          child: Stack(
            children: [
              Image.memory(data, fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox(height: 160)),
              Positioned.fill(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final size = box.biggest;
                    return GestureDetector(
                      key: const ValueKey('hotspot-surface'),
                      behavior: HitTestBehavior.opaque,
                      onTapUp: onTap == null || size.isEmpty
                          ? null
                          : (d) => onTap!(
                              tapPoint(d.localPosition.dx / size.width, d.localPosition.dy / size.height),
                              size.height / size.width,
                            ),
                      child: CustomPaint(
                        painter: _HotspotPainter(
                          regions: regions,
                          tolerance: tolerance,
                          mine: mine,
                          points: points,
                          region: c.success,
                          dot: c.accent,
                          halo: c.paper,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HotspotPainter extends CustomPainter {
  const _HotspotPainter({
    required this.regions,
    required this.tolerance,
    required this.mine,
    required this.points,
    required this.region,
    required this.dot,
    required this.halo,
  });

  final List<HotspotRegion> regions;
  final double tolerance;
  final TapPoint? mine;
  final List<TapPoint> points;
  final Color region;
  final Color dot;
  final Color halo;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = region.withValues(alpha: 0.22);
    // A light ring under every line keeps it visible on dark and light pictures alike.
    final under = Paint()
      ..color = halo
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5;
    final line = Paint()
      ..color = region
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    for (final r in regions) {
      final path = Path();
      if (r.isCircle) {
        path.addOval(Rect.fromCircle(center: Offset(r.x * size.width, r.y * size.height), radius: r.r * size.width));
      } else {
        path.addRect(Rect.fromLTWH(r.x * size.width, r.y * size.height, r.w * size.width, r.h * size.height));
      }
      canvas
        ..drawPath(path, fill)
        ..drawPath(path, under)
        ..drawPath(path, line);
    }
    for (final p in points) {
      final at = Offset(p.x * size.width, p.y * size.height);
      canvas
        ..drawCircle(at, 6, Paint()..color = halo.withValues(alpha: 0.8))
        ..drawCircle(at, 4, Paint()..color = dot.withValues(alpha: 0.75));
    }
    final m = mine;
    if (m != null) {
      // A cross in a ring: told apart from the class's dots by shape, not only by colour.
      final at = Offset(m.x * size.width, m.y * size.height);
      for (final paint in [
        under,
        Paint()
          ..color = dot
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      ]) {
        canvas
          ..drawCircle(at, 12, paint)
          ..drawLine(at - const Offset(7, 0), at + const Offset(7, 0), paint)
          ..drawLine(at - const Offset(0, 7), at + const Offset(0, 7), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_HotspotPainter old) =>
      old.regions != regions || old.mine != mine || old.points != points || old.region != region || old.dot != dot;
}
