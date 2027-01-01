import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/decode_size.dart';
import '../activities/media_image.dart';
import '../activities/media_viewer.dart';
import '../activities/paper_watermark.dart';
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
    this.zoomable = true,
  });

  final String fileId;
  final List<HotspotRegion> regions;
  final double tolerance;
  final TapPoint? mine;

  /// The class's taps (no names).
  final List<TapPoint> points;
  final void Function(TapPoint point, double aspect)? onTap;
  final double maxHeight;

  /// A button below that opens the picture over the whole window. The picture itself is not that button: a tap on it answers.
  final bool zoomable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final bytes = ref.watch(mediaBytesProvider(fileId));
    if (MediaReload.offeredFor(bytes)) {
      return Center(
        child: MediaReload(fileId: fileId, label: l10n.hotspotImageLabel, onTap: () => ref.invalidate(mediaBytesProvider(fileId))),
      );
    }
    final data = bytes.value;
    final c = context.appColors;
    if (data == null || data.isEmpty) {
      return SizedBox(
        height: 160,
        child: Center(child: bytes.isLoading ? const USpinner(size: 20, strokeWidth: 2) : Icon(AppIcons.imageOff, color: c.muted)),
      );
    }
    CustomPainter marks({TapPoint? cursor, bool focused = false}) => _HotspotPainter(
      regions: regions,
      tolerance: tolerance,
      mine: mine,
      points: points,
      cursor: cursor,
      focused: focused,
      region: c.success,
      dot: c.accent,
      halo: c.paper,
    );
    final picture = Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Semantics(
          image: true,
          // Answerable: the surface below carries the label, value and actions (one node for a screen reader).
          label: onTap == null ? l10n.hotspotImageLabel : null,
          // The Stack takes the picture's own size, so fractions of the Stack are fractions of the picture.
          child: Stack(
            children: [
              MarkedPicture(
                child: Image.memory(
                  data,
                  cacheWidth: decodePixels(context, MediaQuery.sizeOf(context).width),
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => const SizedBox(height: 160),
                ),
              ),
              Positioned.fill(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final size = box.biggest;
                    return _HotspotSurface(
                      size: size,
                      mine: mine,
                      onTap: onTap,
                      painter: (cursor, focused) => marks(cursor: cursor, focused: focused),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!zoomable) return picture;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        picture,
        Zoomable(
          data: data,
          label: l10n.hotspotImageLabel,
          overlay: (_) => CustomPaint(painter: marks()),
          builder: (_, open) => UButton.quiet(
            key: const ValueKey('hotspot-zoom'),
            compact: true,
            icon: AppIcons.maximize,
            onPressed: open,
            label: Text(l10n.mediaZoom),
          ),
        ),
      ],
    );
  }
}

/// The picture's answer layer. Besides tapping, it takes the keyboard (arrow keys move a cursor, Enter or Space places
/// the answer there; Shift moves in big steps) and a screen reader (a tap action, and where the answer is said as
/// percentages of the picture), so the question can be answered without a pointer.
class _HotspotSurface extends StatefulWidget {
  const _HotspotSurface({required this.size, required this.mine, required this.onTap, required this.painter});

  final Size size;
  final TapPoint? mine;
  final void Function(TapPoint point, double aspect)? onTap;
  final CustomPainter Function(TapPoint? cursor, bool focused) painter;

  @override
  State<_HotspotSurface> createState() => _HotspotSurfaceState();
}

class _HotspotSurfaceState extends State<_HotspotSurface> {
  static const _step = 0.02;
  static const _bigStep = 0.1;
  final FocusNode _focus = FocusNode(debugLabel: 'hotspot');
  TapPoint? _cursor;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  bool get _interactive => widget.onTap != null && !widget.size.isEmpty;

  void _place(TapPoint p) => widget.onTap?.call(p, widget.size.height / widget.size.width);

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!_interactive || event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final step = HardwareKeyboard.instance.isShiftPressed ? _bigStep : _step;
    final at = _cursor ?? widget.mine ?? tapPoint(0.5, 0.5);
    TapPoint? next;
    if (key == LogicalKeyboardKey.arrowLeft) {
      next = tapPoint(at.x - step, at.y);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      next = tapPoint(at.x + step, at.y);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      next = tapPoint(at.x, at.y - step);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      next = tapPoint(at.x, at.y + step);
    } else if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter || key == LogicalKeyboardKey.space) {
      _place(at);
      return KeyEventResult.handled;
    }
    if (next == null) return KeyEventResult.ignored;
    setState(() => _cursor = next);
    return KeyEventResult.handled;
  }

  static String _percent(double v) => '${(v * 100).round()}%';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final size = widget.size;
    final shown = _cursor ?? widget.mine ?? tapPoint(0.5, 0.5);
    final mine = widget.mine;
    final description = [
      if (mine != null) l10n.hotspotAnswerAt(_percent(mine.x), _percent(mine.y)) else l10n.hotspotNoAnswer,
      if (_cursor != null) l10n.hotspotCursorAt(_percent(_cursor!.x), _percent(_cursor!.y)),
    ].join(' ');
    final paint = ListenableBuilder(
      listenable: _focus,
      builder: (context, _) => CustomPaint(painter: widget.painter(_focus.hasFocus ? shown : null, _focus.hasFocus)),
    );
    return Focus(
      focusNode: _focus,
      canRequestFocus: _interactive,
      onKeyEvent: _onKey,
      child: Semantics(
        container: true,
        focusable: _interactive,
        focused: _focus.hasFocus,
        label: l10n.hotspotImageLabel,
        value: description,
        hint: _interactive ? l10n.hotspotKeyboardHint : null,
        onTap: _interactive ? () => _place(_cursor ?? mine ?? tapPoint(0.5, 0.5)) : null,
        child: GestureDetector(
          key: const ValueKey('hotspot-surface'),
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true, // the Semantics above carries the tap action
          onTapUp: !_interactive
              ? null
              : (d) {
                  _focus.requestFocus();
                  final p = tapPoint(d.localPosition.dx / size.width, d.localPosition.dy / size.height);
                  setState(() => _cursor = null);
                  _place(p);
                },
          // Answerable, the picture is a tap target and shows a pointer cursor; read-only, it is just a picture.
          child: _interactive
              ? MouseRegion(cursor: SystemMouseCursors.click, hitTestBehavior: HitTestBehavior.opaque, child: paint)
              : paint,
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
    required this.cursor,
    required this.focused,
    required this.region,
    required this.dot,
    required this.halo,
  });

  final List<HotspotRegion> regions;
  final double tolerance;
  final TapPoint? mine;
  final List<TapPoint> points;

  /// Where Enter would place the answer (keyboard); drawn only while the picture has focus.
  final TapPoint? cursor;
  final bool focused;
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
    final k = cursor;
    if (focused && k != null) {
      // A square corner frame: the focus cursor differs from the answer's ring by shape as well as by position.
      final at = Offset(k.x * size.width, k.y * size.height);
      final rect = Rect.fromCenter(center: at, width: 20, height: 20);
      for (final paint in [
        under,
        Paint()
          ..color = dot
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      ]) {
        canvas.drawRect(rect, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_HotspotPainter old) =>
      old.regions != regions ||
      old.mine != mine ||
      old.points != points ||
      old.cursor != cursor ||
      old.focused != focused ||
      old.region != region ||
      old.dot != dot;
}
