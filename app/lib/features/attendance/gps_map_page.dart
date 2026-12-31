import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import 'attendance_labels.dart';
import 'attendance_models.dart';
import 'attendance_repository.dart';

/// Pin color by `gps_flag` (orange = suspected out of range, SDD §16.10).
Color gpsFlagColor(BuildContext context, String flag) => gpsFlagColorOf(Theme.of(context).colorScheme, context.appColors, flag);

Color gpsFlagColorOf(ColorScheme scheme, AppColors c, String flag) => switch (flag) {
  'out_of_range' => c.caution,
  'low_accuracy' => c.info,
  'confirmed' => scheme.primary,
  _ => c.success,
};

/// The flag a pin is coloured by: one with any other sign to check (a shared device, a position set by software) is as orange as one
/// outside the circle, wherever it lies.
String pinFlag(LocationPin p) => p.reviewReasons.any((r) => r != 'low_accuracy') ? 'out_of_range' : p.gpsFlag;

/// Meters east / north of the center (equirectangular; exact enough within a few km).
Offset metresFrom(double lat0, double lng0, double lat, double lng) {
  const mPerDegLat = 110574.0;
  final mPerDegLng = 111320.0 * math.cos(lat0 * math.pi / 180);
  return Offset((lng - lng0) * mPerDegLng, (lat - lat0) * mPerDegLat);
}

/// Where the plot maps meters to pixels: the circle plus nearby pins, never zoomed out so far that the
/// circle becomes a dot (pins farther away sit on the edge, hollow).
class GpsPlotGeometry {
  GpsPlotGeometry(this.size, {required this.radiusM, required this.offsets}) {
    final far = offsets.fold<double>(0, (m, o) => math.max(m, o.distance));
    extentM = math.max(radiusM * 1.3, math.min(far * 1.1, radiusM * 4));
  }

  static const pad = 16.0;
  final Size size;
  final double radiusM;
  final List<Offset> offsets;
  late final double extentM;

  Offset get center => size.center(Offset.zero);
  double get scale => (math.min(size.width, size.height) / 2 - pad) / extentM;

  /// Pixel position of [m] meters east/north; `clamped` when it lies beyond the plot.
  ({Offset at, bool clamped}) toPixel(Offset m) {
    var v = m;
    final clamped = v.distance > extentM;
    if (clamped) v = v / v.distance * extentM;
    return (at: center + Offset(v.dx * scale, -v.dy * scale), clamped: clamped);
  }
}

/// T-ATT-08: every check-in position relative to the circle center, without map tiles (the web CSP allows
/// no external image host, SDD §7.1). Tap a pin (or a list row) to confirm the location or mark absent
/// through the same staff override as the records list.
class GpsMapPage extends ConsumerStatefulWidget {
  const GpsMapPage({super.key, required this.courseId, required this.attendanceId});
  final String courseId;
  final String attendanceId;

  @override
  ConsumerState<GpsMapPage> createState() => _GpsMapPageState();
}

class _GpsMapPageState extends ConsumerState<GpsMapPage> {
  SheetLocations? _data;
  Object? _loadError;
  Object? _actionError;
  bool _loading = false;

  AttendanceRepository get _repo => ref.read(attendanceRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final d = await _repo.locations(widget.attendanceId);
      if (mounted) setState(() => _data = d);
    } on Object catch (e) {
      if (mounted) setState(() => _loadError = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(LocationPin p) async {
    final action = await showUSheet<_PinAction>(
      context: context,
      builder: (_) => _PinSheet(pin: p),
    );
    if (action == null || !mounted) return;
    setState(() => _actionError = null);
    try {
      final res = await _repo.patchRecord(
        widget.attendanceId,
        p.userId,
        rev: p.rev,
        status: action == _PinAction.absent ? 'absent' : null,
        confirmGps: action == _PinAction.confirm,
      );
      final d = _data;
      if (!mounted || d == null) return;
      setState(
        () => _data = SheetLocations(
          attendanceId: d.attendanceId,
          mode: d.mode,
          phase: d.phase,
          radiusM: d.radiusM,
          centerLat: d.centerLat,
          centerLng: d.centerLng,
          purged: d.purged,
          pins: [for (final x in d.pins) x.userId == p.userId ? x.merge(res) : x],
        ),
      );
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _actionError = e);
      if (e is AppError && e.code == 'common.errConflict') await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UPage(
      title: Text(l10n.gpsMap),
      actions: [
        UIconButton(
          key: const ValueKey('gps-map-reload'),
          tooltip: l10n.retry,
          icon: AppIcons.refreshCw,
          onPressed: _loading ? null : _load,
        ),
      ],
      onRefresh: _load,
      body: _body(l10n),
    );
  }

  Widget _body(AppLocalizations l10n) {
    final d = _data;
    if (d == null) {
      if (_loadError != null) return ErrorView(error: _loadError!, onRetry: _load, describe: ErrorCodeMapper.describe);
      return const ULoading();
    }
    // D22: purged positions are ended data; a missing center is an error state. Neither offers creating.
    if (d.purged) {
      return EmptyView(key: const ValueKey('gps-purged'), icon: AppIcons.mapPinOff, kind: EmptyKind.ended, message: l10n.gpsMapPurged);
    }
    if (!d.hasCenter) {
      return EmptyView(key: const ValueKey('gps-no-center'), icon: AppIcons.mapPinOff, kind: EmptyKind.error, message: l10n.gpsMapNoCenter);
    }
    final theme = Theme.of(context);
    final radius = (d.radiusM ?? 100).toDouble();
    final pins = [...d.pins]
      ..sort((a, b) {
        if (a.suspicious != b.suspicious) return a.suspicious ? -1 : 1;
        return (b.distanceM ?? 0).compareTo(a.distanceM ?? 0);
      });
    return ListView(
      key: const ValueKey('gps-map'),
      padding: const EdgeInsets.all(16).clearOfBottom(context),
      children: [
        Text(l10n.gpsMapSummary(radius.round(), d.pins.length), style: theme.textTheme.titleMedium),
        Text(l10n.gpsMapHint, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 8),
        if (_actionError != null) ErrorBanner(error: _actionError),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: AspectRatio(
              aspectRatio: 1,
              child: GpsPlot(
                key: const ValueKey('gps-plot'),
                centerLat: d.centerLat!,
                centerLng: d.centerLng!,
                radiusM: radius,
                pins: d.pins,
                onTapPin: _open,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            for (final f in const ['none', 'out_of_range', 'low_accuracy', 'confirmed'])
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(radius: 6, backgroundColor: gpsFlagColor(context, f)),
                  const SizedBox(width: 4),
                  Text(switch (f) {
                    'none' => l10n.gpsMapInside,
                    'out_of_range' => l10n.gpsMapReview,
                    'confirmed' => l10n.attReviewed,
                    _ => gpsFlagLabel(l10n, f)!,
                  }, style: theme.textTheme.bodySmall),
                ],
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (pins.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(l10n.gpsMapNoPins, key: const ValueKey('gps-no-pins'), textAlign: TextAlign.center),
          ),
        for (var i = 0; i < pins.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          UObjectRow(
            key: ValueKey('pin-${pins[i].userId}'),
            leading: CircleAvatar(radius: 8, backgroundColor: gpsFlagColor(context, pinFlag(pins[i]))),
            title: Text([?pins[i].studentNo, pins[i].displayName].join(' ')),
            subtitle: Text(
              [
                if (pins[i].distanceM != null) l10n.gpsMapDistance(pins[i].distanceM!.round()),
                if (pins[i].accuracyM != null) l10n.gpsMapAccuracy(pins[i].accuracyM!.round()),
                ...reviewTexts(l10n, gpsFlag: pins[i].gpsFlag, reasons: pins[i].reviewReasons),
              ].join(' · '),
              style: pins[i].suspicious ? TextStyle(color: suspiciousColor(context)) : null,
            ),
            trailing: PaperTag(attStatusLabel(l10n, pins[i].status), variant: statusTagVariant(pins[i].status)),
            onTap: () => _open(pins[i]),
          ),
        ],
      ],
    );
  }
}

/// The circle (radius_m around the teacher's position) and one dot per check-in, north up.
class GpsPlot extends StatelessWidget {
  const GpsPlot({
    super.key,
    required this.centerLat,
    required this.centerLng,
    required this.radiusM,
    required this.pins,
    required this.onTapPin,
  });

  final double centerLat;
  final double centerLng;
  final double radiusM;
  final List<LocationPin> pins;
  final ValueChanged<LocationPin> onTapPin;

  /// How close (logical px) a tap must land to pick a pin.
  static const hitSlop = 24.0;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final offsets = [for (final p in pins) metresFrom(centerLat, centerLng, p.lat, p.lng)];
    return LayoutBuilder(
      builder: (context, box) {
        final geo = GpsPlotGeometry(box.biggest, radiusM: radiusM, offsets: offsets);
        final plot = CustomPaint(
          size: box.biggest,
          painter: _GpsPainter(geo: geo, pins: pins, scheme: scheme, colors: context.appColors),
        );
        // The dots are a picture: the list under it (focusable rows with the same action) is the way in for a
        // keyboard or a screen reader, and the hint says so.
        return Semantics(
          image: true,
          label: l10n.gpsMapSummary(radiusM.round(), pins.length),
          hint: l10n.gpsMapHint,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              LocationPin? best;
              var bestD = hitSlop;
              for (var i = 0; i < pins.length; i++) {
                final dist = (geo.toPixel(offsets[i]).at - details.localPosition).distance;
                if (dist <= bestD) {
                  bestD = dist;
                  best = pins[i];
                }
              }
              if (best != null) onTapPin(best);
            },
            // Pins are tap targets, so the plot shows a pointer cursor while there are any; with none it is just a picture.
            child: pins.isEmpty
                ? plot
                : MouseRegion(cursor: SystemMouseCursors.click, hitTestBehavior: HitTestBehavior.opaque, child: plot),
          ),
        );
      },
    );
  }
}

class _GpsPainter extends CustomPainter {
  _GpsPainter({required this.geo, required this.pins, required this.scheme, required this.colors});
  final GpsPlotGeometry geo;
  final List<LocationPin> pins;
  final ColorScheme scheme;
  final AppColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final c = geo.center;
    final bg = Paint()..color = scheme.surfaceContainerHighest.withValues(alpha: 0.5);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(12)), bg);

    // Plot edge and cross hairs.
    final grid = Paint()
      ..color = scheme.outlineVariant
      ..style = PaintingStyle.stroke;
    final half = geo.extentM * geo.scale;
    canvas.drawCircle(c, half, grid);
    canvas.drawLine(c - Offset(half, 0), c + Offset(half, 0), grid);
    canvas.drawLine(c - Offset(0, half), c + Offset(0, half), grid);

    // The allowed circle.
    final r = geo.radiusM * geo.scale;
    canvas.drawCircle(c, r, Paint()..color = scheme.primary.withValues(alpha: 0.10));
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..color = scheme.primary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.drawCircle(c, 4, Paint()..color = scheme.primary);

    // North marker.
    final tp = TextPainter(
      text: TextSpan(
        text: 'N',
        style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12, fontWeight: FontWeight.bold),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(c.dx - tp.width / 2, c.dy - half - tp.height - 1 < 0 ? 0 : c.dy - half - tp.height - 1));

    for (var i = 0; i < pins.length; i++) {
      final p = pins[i];
      final pos = geo.toPixel(geo.offsets[i]);
      final color = gpsFlagColorOf(scheme, colors, pinFlag(p));
      final acc = (p.accuracyM ?? 0) * geo.scale;
      if (!pos.clamped && acc > 6 && acc < half) {
        canvas.drawCircle(pos.at, acc, Paint()..color = color.withValues(alpha: 0.12));
      }
      if (pos.clamped) {
        canvas.drawCircle(
          pos.at,
          7,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3,
        );
      } else {
        canvas.drawCircle(pos.at, 7, Paint()..color = color);
        canvas.drawCircle(
          pos.at,
          7,
          Paint()
            ..color = scheme.surface
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_GpsPainter old) => old.pins != pins || old.geo.size != geo.size || old.scheme != scheme || old.colors != colors;
}

enum _PinAction { confirm, absent }

class _PinSheet extends StatelessWidget {
  const _PinSheet({required this.pin});
  final LocationPin pin;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final p = pin;
    return SafeArea(
      child: SingleChildScrollView(
        key: const ValueKey('pin-sheet'),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text([?p.studentNo, p.displayName].join(' '), style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              [
                attStatusLabel(l10n, p.status),
                if (p.checkedInAt != null) clockTime(p.checkedInAt!),
                if (p.distanceM != null) l10n.gpsMapDistance(p.distanceM!.round()),
                if (p.accuracyM != null) l10n.gpsMapAccuracy(p.accuracyM!.round()),
              ].join(' · '),
            ),
            for (final text in reviewTexts(l10n, gpsFlag: p.gpsFlag, reasons: p.reviewReasons))
              Text(text, style: TextStyle(color: p.suspicious ? suspiciousColor(context) : gpsFlagColor(context, p.gpsFlag))),
            if (p.suspicious) Text(l10n.attReviewNote, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (p.suspicious)
                  UButton(
                    key: const ValueKey('confirm-gps'),
                    icon: AppIcons.mapPinCheck,
                    label: Text(reviewConfirmLabel(l10n, p.reviewReasons)),
                    onPressed: () => Navigator.of(context).pop(_PinAction.confirm),
                  ),
                if (p.status != 'absent')
                  UButton.secondary(
                    key: const ValueKey('mark-absent'),
                    icon: AppIcons.userX,
                    label: Text(l10n.gpsMapMarkAbsent),
                    onPressed: () => Navigator.of(context).pop(_PinAction.absent),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
