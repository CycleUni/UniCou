import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/overlay_depth.dart';
import '../../shared/ui/ui.dart';
import 'paper_watermark.dart';

/// A picture that opens over the whole window. [builder] draws it in the page and gets what opens it: null while there is
/// no [data].
///
/// The enlarged picture belongs to this widget: it closes when the widget goes away (an exam that ended) or is hidden (an exam
/// that asks for full screen covers its paper), so it never shows what the page itself no longer does.
class Zoomable extends StatefulWidget {
  const Zoomable({super.key, required this.data, required this.label, required this.builder, this.overlay});

  final Uint8List? data;

  /// What the picture shows, for a screen reader.
  final String label;
  final Widget Function(BuildContext context, VoidCallback? open) builder;

  /// Drawn over the enlarged picture, exactly as large as it (the marks of a hotspot).
  final WidgetBuilder? overlay;

  @override
  State<Zoomable> createState() => _ZoomableState();
}

class _ZoomableState extends State<Zoomable> {
  Route<void>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Hidden pages do not tick; the viewer's own route leaves this page visible.
    if (!TickerMode.valuesOf(context).enabled) _close();
  }

  @override
  void dispose() {
    _close();
    super.dispose();
  }

  /// After this frame: routes cannot change while widgets are built or taken down.
  void _close() {
    final route = _route;
    _route = null;
    if (route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  void _open(Uint8List data) {
    if (_route != null) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    final themes = InheritedTheme.capture(from: context, to: navigator.context);
    final overlay = widget.overlay;
    final label = widget.label;
    // The route is outside the page, and so outside its mark.
    final mark = PaperWatermark.textOf(context);
    final route = RawDialogRoute<void>(
      // Esc closes it; there is no barrier to tap, the viewer fills the window.
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 160),
      pageBuilder: (_, _, _) => SelectionContainer.disabled(
        child: themes.wrap(
          PaperWatermark.overPicture(
            text: mark,
            child: MediaViewer(data: data, label: label, overlay: overlay),
          ),
        ),
      ),
      transitionBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
    );
    _route = route;
    unawaited(
      trackOverlay(navigator.push(route)).whenComplete(() {
        if (_route == route) _route = null;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    return widget.builder(context, data == null || data.isEmpty ? null : () => _open(data));
  }
}

/// The corner mark of a picture that a tap enlarges. Decoration only: the picture itself carries the tap and its name.
class ZoomMark extends StatelessWidget {
  const ZoomMark({super.key, this.small = false});

  /// For thumbnails.
  final bool small;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return IgnorePointer(
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.raised.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(AppRadius.tag),
            border: Border.all(color: c.line, width: context.ui.lineWidth),
          ),
          child: SizedBox.square(
            dimension: small ? 16 : 24,
            child: Icon(AppIcons.maximize, size: small ? 10 : AppIconSize.xs, color: c.ink),
          ),
        ),
      ),
    );
  }
}

/// One picture on the whole window: pinch, wheel, double tap or the buttons to look closer, drag to move about.
class MediaViewer extends StatefulWidget {
  const MediaViewer({super.key, required this.data, required this.label, this.overlay});

  final Uint8List data;
  final String label;
  final WidgetBuilder? overlay;

  static const maxScale = 8.0;

  @override
  State<MediaViewer> createState() => _MediaViewerState();
}

class _MediaViewerState extends State<MediaViewer> {
  static const _step = 1.6;
  static const _doubleTapScale = 2.5;

  /// Longest side a picture is decoded at: sharp when enlarged, without a 50 MP photo filling the memory of a phone.
  static const _maxPixels = 4096;

  final _view = TransformationController();
  Offset _tapAt = Offset.zero;

  // Decoded pictures larger than the window keep their pixels. The scale makes even a small one count as larger than the
  // window, so that every picture fills it and the overlay is still exactly as large as the picture.
  late final _image = ResizeImage(
    MemoryImage(widget.data, scale: 0.01),
    width: _maxPixels,
    height: _maxPixels,
    policy: ResizeImagePolicy.fit,
  );

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  double get _scale => _view.value.getMaxScaleOnAxis();

  /// Sets the scale; what is at [at] stays there, and the picture never leaves the window.
  void _zoom(double scale, Offset at, Size window) {
    final to = scale.clamp(1.0, MediaViewer.maxScale);
    final scene = _view.toScene(at);
    final x = (at.dx - scene.dx * to).clamp(window.width * (1 - to), 0.0);
    final y = (at.dy - scene.dy * to).clamp(window.height * (1 - to), 0.0);
    _view.value = Matrix4.identity()
      ..translateByDouble(x, y, 0, 1)
      ..scaleByDouble(to, to, 1, 1);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final overlay = widget.overlay;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: l10n.mediaZoom,
      child: ColoredBox(
        key: const ValueKey('media-viewer'),
        // Paper rather than black: a drawing with a transparent ground stays readable.
        color: c.paper,
        child: LayoutBuilder(
          builder: (context, box) {
            final window = box.biggest;
            final center = window.center(Offset.zero);
            return Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    onDoubleTapDown: (d) => _tapAt = d.localPosition,
                    onDoubleTap: () => _zoom(_scale > 1.01 ? 1 : _doubleTapScale, _tapAt, window),
                    child: InteractiveViewer(
                      transformationController: _view,
                      minScale: 1,
                      maxScale: MediaViewer.maxScale,
                      child: SizedBox.fromSize(
                        size: window,
                        child: Center(
                          child: Semantics(
                            image: true,
                            label: widget.label,
                            child: Stack(
                              children: [
                                Image(
                                  key: const ValueKey('media-viewer-image'),
                                  image: _image,
                                  fit: BoxFit.contain,
                                  filterQuality: FilterQuality.medium,
                                  errorBuilder: (_, _, _) => Icon(AppIcons.imageOff, color: c.muted),
                                ),
                                if (overlay != null) Positioned.fill(child: IgnorePointer(child: overlay(context))),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                PositionedDirectional(
                  top: 0,
                  end: 0,
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.raised,
                          borderRadius: BorderRadius.circular(AppRadius.card),
                          border: Border.all(color: c.lineStrong, width: context.ui.lineWidth),
                        ),
                        child: ListenableBuilder(
                          listenable: _view,
                          builder: (context, _) => Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              UIconButton(
                                key: const ValueKey('media-viewer-out'),
                                icon: AppIcons.minus,
                                tooltip: l10n.mediaZoomOut,
                                onPressed: _scale <= 1.01 ? null : () => _zoom(_scale / _step, center, window),
                              ),
                              UIconButton(
                                key: const ValueKey('media-viewer-in'),
                                icon: AppIcons.plus,
                                tooltip: l10n.mediaZoomIn,
                                onPressed: _scale >= MediaViewer.maxScale - 0.01 ? null : () => _zoom(_scale * _step, center, window),
                              ),
                              const UCloseButton(key: ValueKey('media-viewer-close')),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
