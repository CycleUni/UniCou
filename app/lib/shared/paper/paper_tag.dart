import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';

enum PaperTagVariant {
  /// Ink frame, ink text.
  normal,

  /// Brick: in progress, deadline.
  brick,
  success,

  /// Quiet: archived, inactive.
  muted,
}

/// A small square-cornered label: 1px frame, paper ground, 12px text, radius 2.
class PaperTag extends StatelessWidget {
  const PaperTag(this.label, {super.key, this.variant = PaperTagVariant.normal, this.icon});

  final String label;
  final PaperTagVariant variant;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final (frame, text) = switch (variant) {
      PaperTagVariant.normal => (c.ink, c.ink),
      PaperTagVariant.brick => (c.brick, c.brick),
      PaperTagVariant.success => (c.success, c.onSuccessContainer),
      PaperTagVariant.muted => (c.lineStrong, c.muted),
    };
    final style = Theme.of(context).textTheme.labelMedium!.copyWith(color: text, fontWeight: FontWeight.w600, height: 1.2);
    // A tag is a label, not content: never selectable, never I-beam (also inside tappable rows).
    return SelectionContainer.disabled(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.paper,
          border: Border.all(color: frame, width: context.ruleWidth),
          borderRadius: BorderRadius.circular(AppRadius.tag),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: (style.fontSize ?? 12) + 1, color: text), const SizedBox(width: 3)],
              Flexible(
                child: Text(label, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
