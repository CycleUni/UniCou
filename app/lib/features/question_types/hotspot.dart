/// Image hotspot (P1-5, SDD §22.53.2). Coordinates are fractions of the image: x, w and r of its width; y and h of
/// its height. The server does the marking; this is only what the screens draw.
library;

double _num(Object? v, [double f = 0]) => v is num ? v.toDouble() : f;

/// A place on the image.
typedef TapPoint = ({double x, double y});

/// A tap as the server stores it (four decimals, inside the picture): the outbox compares what it sent with what the
/// server holds, so both must be written the same way.
TapPoint tapPoint(double x, double y) {
  double r4(double v) => (v.clamp(0.0, 1.0) * 10000).round() / 10000;
  return (x: r4(x), y: r4(y));
}

class HotspotRegion {
  const HotspotRegion.circle({required this.x, required this.y, required this.r}) : w = 0, h = 0;
  const HotspotRegion.rect({required this.x, required this.y, required this.w, required this.h}) : r = 0;

  factory HotspotRegion.fromJson(Map<String, dynamic> j) => j['shape'] == 'rect'
      ? HotspotRegion.rect(x: _num(j['x']), y: _num(j['y']), w: _num(j['w']), h: _num(j['h']))
      : HotspotRegion.circle(x: _num(j['x']), y: _num(j['y']), r: _num(j['r']));

  /// A circle: its centre. A rectangle: its top left corner.
  final double x;
  final double y;
  final double w;
  final double h;
  final double r;

  bool get isCircle => r > 0;

  Map<String, Object> toJson() =>
      isCircle ? {'shape': 'circle', 'x': x, 'y': y, 'r': r} : {'shape': 'rect', 'x': x, 'y': y, 'w': w, 'h': h};

  /// A region of half-size [size] (of the image width) around a tap; a rectangle is kept inside the image.
  static HotspotRegion around(TapPoint p, {required bool circle, required double size, required double aspect}) {
    double r4(double v) => (v * 10000).round() / 10000;
    if (circle) return HotspotRegion.circle(x: r4(p.x), y: r4(p.y), r: size);
    final w = (size * 2).clamp(0.005, 1.0);
    final h = (size * 2 / aspect).clamp(0.005, 1.0);
    return HotspotRegion.rect(x: r4((p.x - w / 2).clamp(0.0, 1 - w)), y: r4((p.y - h / 2).clamp(0.0, 1 - h)), w: r4(w), h: r4(h));
  }
}

class HotspotSpec {
  const HotspotSpec({this.aspect = 1, this.tolerance = 0.02, this.regions = const []});

  static HotspotSpec? fromJson(Object? v) {
    if (v is! Map) return null;
    return HotspotSpec(
      aspect: _num(v['aspect'], 1),
      tolerance: _num(v['tolerance']),
      regions: [
        for (final r in (v['regions'] is List ? v['regions'] as List<dynamic> : const <dynamic>[]))
          if (r is Map) HotspotRegion.fromJson(Map<String, dynamic>.from(r)),
      ],
    );
  }

  /// Image height ÷ width.
  final double aspect;

  /// How far outside a region still counts, as a fraction of the width.
  final double tolerance;
  final List<HotspotRegion> regions;

  Map<String, Object> toJson() => {
    'aspect': (aspect * 10000).round() / 10000,
    'tolerance': tolerance,
    'regions': [for (final r in regions) r.toJson()],
  };
}
