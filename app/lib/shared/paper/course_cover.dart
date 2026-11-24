import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/component_themes.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import 'course_spine.dart';
import 'ruled_paper.dart';

/// A course "cover": a spine-colour strip (10 wide, with a faint binding line) on the left, ruled paper on
/// the right, the title between two 1px ink rules (serif 20) and a subtitle (course code / room) below.
///
/// Width comes from the parent; height follows the content. [archived] greys it out (grey spine, muted
/// text). Pass [onTap] to make it a tappable card (frame switches from `line` to `lineStrong`).
class CourseCover extends StatelessWidget {
  const CourseCover({
    super.key,
    required this.title,
    required this.spine,
    this.subtitle,
    this.footer,
    this.onTap,
    this.archived = false,
    this.lineHeight = 18,
  });

  final String title;

  /// Spine colour, usually `courseHue(id).spineOf(Theme.of(context).brightness)`.
  final Color spine;
  final String? subtitle;

  /// Optional row under the subtitle (tags, counters...).
  final Widget? footer;
  final VoidCallback? onTap;
  final bool archived;
  final double lineHeight;

  static const spineWidth = 10.0;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final lw = context.ruleWidth;
    final theme = Theme.of(context);
    final spineColor = archived ? c.lineStrong : spine;
    final titleColor = archived ? c.muted : c.ink;
    final rule = BorderSide(color: archived ? c.muted : c.ink, width: lw);
    final titleStyle = AppTypography.serifStyle(20, titleColor, height: 1.3);

    final content = Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            // Ground behind the title so the ruled lines do not run through the letters.
            decoration: BoxDecoration(
              color: c.card,
              border: Border(top: rule, bottom: rule),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(title, style: titleStyle, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: 8),
            DecoratedBox(
              decoration: BoxDecoration(color: c.card),
              child: Text(
                subtitle!,
                style: theme.textTheme.bodySmall!.copyWith(color: archived ? c.muted : c.inkSoft),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
          if (footer != null) ...[const SizedBox(height: 10), footer!],
        ],
      ),
    );

    return Material(
      color: c.card,
      clipBehavior: Clip.antiAlias,
      shape: appCardShape(c, interactive: onTap != null && !archived, lineWidth: lw, radius: AppRadius.cover),
      child: InkWell(
        onTap: onTap,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ExcludeSemantics(
                child: SizedBox(
                  width: spineWidth,
                  child: CustomPaint(painter: SpinePainter(color: spineColor, lineInset: 3)),
                ),
              ),
              Expanded(
                child: RuledPaper(lineHeight: lineHeight, lineColor: c.rule, child: content),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
