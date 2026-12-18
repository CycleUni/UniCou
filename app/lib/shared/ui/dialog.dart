import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/ui_metrics.dart';
import 'overlay_depth.dart';

Duration _motion(BuildContext context, int ms) => MediaQuery.disableAnimationsOf(context) ? Duration.zero : Duration(milliseconds: ms);

/// Opens a UniCou dialog (usually a [UDialog]) over a dimmed page; tapping outside dismisses it when
/// [barrierDismissible].
Future<T?> showUDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
}) {
  final c = context.appColors;
  return trackOverlay(
    showGeneralDialog<T>(
      context: context,
      useRootNavigator: useRootNavigator,
      barrierDismissible: barrierDismissible,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: c.ink.withValues(alpha: 0.45),
      transitionDuration: _motion(context, 160),
      pageBuilder: (ctx, _, _) => _Surface(child: Builder(builder: builder)),
      transitionBuilder: (ctx, anim, _, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(scale: Tween<double>(begin: 0.97, end: 1).animate(curved), child: child),
        );
      },
    ),
  );
}

/// Text fields and other engine widgets underneath need a transparent surface to paint on.
class _Surface extends StatelessWidget {
  const _Surface({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(type: MaterialType.transparency, child: child);
}

/// The UniCou dialog: raised paper, 12px corners, a 1px frame, serif title, actions stacked full width at the bottom (main action on top).
class UDialog extends StatelessWidget {
  const UDialog({
    super.key,
    this.title,
    this.content,
    this.actions = const [],
    this.scrollable = false,
    this.maxWidth = 560,
    this.contentPadding = const EdgeInsets.fromLTRB(24, 16, 24, 8),
  });

  final Widget? title;
  final Widget? content;
  final List<Widget> actions;

  /// Let the content scroll when it is taller than the screen.
  final bool scrollable;
  final double maxWidth;
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final mq = MediaQuery.of(context);
    Widget? body = content == null
        ? null
        : DefaultTextStyle(
            style: text.bodyMedium!.copyWith(color: c.ink),
            child: Padding(padding: contentPadding, child: content),
          );
    if (body != null && scrollable) body = Flexible(child: SingleChildScrollView(child: body));
    if (body != null && !scrollable) body = Flexible(child: body);
    return Padding(
      // Lifts above the keyboard; at least 16 from each screen edge.
      padding: mq.viewInsets + const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth, minWidth: 280),
          child: Semantics(
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: c.raised,
                borderRadius: BorderRadius.circular(AppRadius.dialog),
                border: Border.all(color: c.lineStrong, width: context.ui.lineWidth),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.dialog),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (title != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
                        child: DefaultTextStyle(
                          style: text.titleLarge!.copyWith(color: c.ink),
                          child: Semantics(header: true, child: title),
                        ),
                      ),
                    ?body,
                    // A note, not an alert: the actions stack full width, the main one (listed last) on top.
                    if (actions.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 8,
                          children: actions.reversed.toList(),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Slides a sheet up from the bottom (choices, details on a phone): a strip of paper torn off a pad, square,
/// its top edge torn. [builder] gives the sheet's content; the sheet adds the paper and the safe-area padding.
/// Swipe it down or tap outside to close it.
Future<T?> showUSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useRootNavigator = true,
  bool isDismissible = true,
}) {
  final c = context.appColors;
  return trackOverlay(
    showGeneralDialog<T>(
      context: context,
      useRootNavigator: useRootNavigator,
      barrierDismissible: isDismissible,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: c.ink.withValues(alpha: 0.4),
      transitionDuration: _motion(context, 220),
      pageBuilder: (ctx, _, _) => _Surface(
        child: _Sheet(child: Builder(builder: builder)),
      ),
      transitionBuilder: (ctx, anim, _, child) => SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
        child: child,
      ),
    ),
  );
}

class _Sheet extends StatelessWidget {
  const _Sheet({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final mq = MediaQuery.of(context);
    final w = context.ui.lineWidth;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 640, maxHeight: mq.size.height * 0.9),
          child: GestureDetector(
            // Swipe the sheet down to close it.
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) > 400) Navigator.of(context).maybePop();
            },
            child: CustomPaint(
              painter: _TornPaper(fill: c.raised, edge: c.lineStrong, width: w),
              child: Padding(
                padding: const EdgeInsets.only(top: _TornPaper.depth + 10),
                // The sheet sits at the bottom, far from the status bar: drop the top inset, or a SafeArea in the
                // content would push it down by the status bar's height. The bottom inset is kept (home bar).
                // Read the insets inside the SafeArea (a Builder), which has already taken the bottom one: reading
                // them from this widget's context would hand the home-bar inset back and pad the bottom twice.
                child: SafeArea(
                  top: false,
                  child: Builder(
                    builder: (inner) => MediaQuery.removePadding(context: inner, removeTop: true, child: child),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The paper behind a sheet: filled, with a ragged top edge drawn in [edge] where it was torn off the pad.
class _TornPaper extends CustomPainter {
  _TornPaper({required this.fill, required this.edge, required this.width});

  final Color fill;
  final Color edge;
  final double width;

  /// How far the tears dip below the top.
  static const depth = 5.0;
  static const _step = 9.0;

  /// A fixed, uneven pattern (no randomness: the same sheet always tears the same way, and goldens hold).
  static const _dips = [0.55, 1.0, 0.3, 0.8, 0.45, 0.95, 0.2, 0.7, 0.5, 0.85, 0.35, 0.65];

  Path _top(Size size) {
    final p = Path()..moveTo(0, depth * 0.5);
    var i = 0;
    for (var x = _step; x < size.width + _step; x += _step, i++) {
      p.lineTo(x.clamp(0, size.width), depth * _dips[i % _dips.length]);
    }
    return p;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final outline = _top(size)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(outline, Paint()..color = fill);
    canvas.drawPath(
      _top(size),
      Paint()
        ..color = edge
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_TornPaper old) => old.fill != fill || old.edge != edge || old.width != width;
}
