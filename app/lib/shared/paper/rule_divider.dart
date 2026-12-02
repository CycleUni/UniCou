import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// A hairline rule in `line` (decorative) or `lineStrong` (a real boundary). 1px, 2px in projector mode.
class RuleDivider extends StatelessWidget {
  const RuleDivider({super.key, this.strong = false, this.vertical = false, this.indent = 0, this.endIndent = 0, this.height = 0});

  final bool strong;
  final bool vertical;
  final double indent;
  final double endIndent;

  /// Room the rule takes across its line, the rule centred in it (like the stock divider's 16).
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final w = context.ruleWidth;
    final color = strong ? c.lineStrong : c.line;
    final gap = height > w ? (height - w) / 2 : 0.0;
    return Padding(
      padding: vertical ? EdgeInsets.symmetric(horizontal: gap) : EdgeInsets.symmetric(vertical: gap),
      child: ExcludeSemantics(
        child: vertical
            ? Padding(
                padding: EdgeInsetsDirectional.only(top: indent, bottom: endIndent),
                child: SizedBox(
                  width: w,
                  child: ColoredBox(color: color),
                ),
              )
            : Padding(
                padding: EdgeInsetsDirectional.only(start: indent, end: endIndent),
                child: SizedBox(
                  height: w,
                  width: double.infinity,
                  child: ColoredBox(color: color),
                ),
              ),
      ),
    );
  }
}
