import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../ui/surfaces.dart';

/// Why a list or page has nothing to show (D22). The kind decides the illustration / icon and colour so
/// the states read differently at a glance and never share one gray inbox:
///
/// * [empty] — nothing exists yet. Where the viewer may create the first item, the caller passes that
///   create button as [EmptyView.action]; where they may not, [EmptyView.hint] says what will appear.
/// * [noPermission] — the content exists (or the page does) but this viewer may not see or use it. Never
///   pair it with a create button; the hint explains who can grant access or when it opens.
/// * [ended] — the thing ran and finished, or nothing is due right now. A next-step button (history,
///   results) may still belong here.
/// * [error] — loading failed. Pair it with a retry action; most load failures should use ErrorView,
///   which already carries the retry and the sign-in path.
/// * [notFound] — the named item does not exist (deleted, or a stale link). Pair it with a way back.
enum EmptyKind { empty, noPermission, ended, error, notFound }

/// The shared empty state: a roll-book slip (or plain icon for [EmptyKind.noPermission] / [EmptyKind.error]),
/// one declarative [message], an optional [hint] with the next step, and an optional [action] button under it.
class EmptyView extends StatelessWidget {
  const EmptyView({super.key, required this.message, this.icon, this.kind = EmptyKind.empty, this.hint, this.action});

  final String message;

  /// Defaults to the [kind]'s icon (inbox / lock / check / alert / search-x).
  final IconData? icon;
  final EmptyKind kind;

  /// The next step, in one formal sentence: what will appear here, or who to contact. Shown under
  /// [message] in muted text; this is where a student empty state gives its guidance instead of a button.
  final String? hint;
  final Widget? action;

  IconData get _icon =>
      icon ??
      switch (kind) {
        EmptyKind.empty => AppIcons.inbox,
        EmptyKind.noPermission => AppIcons.lock,
        EmptyKind.ended => AppIcons.check,
        EmptyKind.error => AppIcons.circleAlert,
        EmptyKind.notFound => AppIcons.searchX,
      };

  Color _iconColor(AppColors c) => switch (kind) {
    EmptyKind.empty => c.inkSoft,
    EmptyKind.noPermission => c.warning,
    EmptyKind.ended => c.success,
    EmptyKind.error => c.danger,
    EmptyKind.notFound => c.info,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    final showSlip = kind == EmptyKind.empty || kind == EmptyKind.ended || kind == EmptyKind.notFound;
    final graphic = showSlip ? _RollBookSlip(icon: _icon, iconColor: _iconColor(c)) : Icon(_icon, size: 48, color: _iconColor(c));
    return Center(
      child: UFitScroll(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(child: graphic),
              const SizedBox(height: 16),
              Semantics(
                header: true,
                child: Text(message, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
              ),
              if (hint != null) ...[
                const SizedBox(height: 6),
                Text(
                  hint!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: c.muted),
                ),
              ],
              if (action != null) ...[const SizedBox(height: 16), action!],
            ],
          ),
        ),
      ),
    );
  }
}

/// A small blank roll-book slip (96x64) with the kind's 20 px icon at its lower right corner.
class _RollBookSlip extends StatelessWidget {
  const _RollBookSlip({required this.icon, required this.iconColor});

  final IconData icon;
  final Color iconColor;

  static const slipSize = Size(96, 64);

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return SizedBox(
      width: slipSize.width,
      height: slipSize.height,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _RollBookSlipPainter(paper: c.paper, border: c.line, binding: c.brick, rule: c.rule, borderWidth: context.ruleWidth),
            ),
          ),
          PositionedDirectional(
            end: 4,
            bottom: 4,
            child: ColoredBox(
              color: c.paper,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(icon, size: 20, color: iconColor),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RollBookSlipPainter extends CustomPainter {
  const _RollBookSlipPainter({required this.paper, required this.border, required this.binding, required this.rule, this.borderWidth = 1});

  final Color paper;
  final Color border;
  final Color binding;
  final Color rule;
  final double borderWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final half = borderWidth / 2;
    final rect = Rect.fromLTRB(half, half, size.width - half, size.height - half);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(AppRadius.tag));

    canvas.drawRRect(rrect, Paint()..color = paper);

    // Brick binding strip on the left edge, clipped to the slip corners.
    canvas.save();
    canvas.clipRRect(rrect);
    canvas.drawRect(Rect.fromLTWH(0, 0, 4, size.height), Paint()..color = binding);
    canvas.restore();

    canvas.drawRRect(
      rrect,
      Paint()
        ..color = border
        ..style = PaintingStyle.stroke
        ..strokeWidth = borderWidth,
    );

    final rulePaint = Paint()
      ..color = rule
      ..strokeWidth = borderWidth;
    for (final fraction in const [0.3, 0.52, 0.74]) {
      final y = size.height * fraction;
      canvas.drawLine(Offset(14, y), Offset(size.width - 12, y), rulePaint);
    }
  }

  @override
  bool shouldRepaint(_RollBookSlipPainter old) =>
      old.paper != paper || old.border != border || old.binding != binding || old.rule != rule || old.borderWidth != borderWidth;
}
