import 'package:material_ui/material_ui.dart';

import '../../core/theme/typography.dart';
import '../ui/ui.dart';

/// A code for the classroom projector: serif characters on 4 px underlines, as large as the width allows
/// (it scales down to fit, never wraps). Read aloud character by character. Must sit inside [ProjectorMode]
/// so the colours are the projector's. Keeps the `projected-code` key on its semantics node.
class ProjectedCode extends StatelessWidget {
  const ProjectedCode({super.key, required this.code, this.fontSize = 140, this.cellWidth = 110, this.gap = 28});

  final String code;
  final double fontSize;
  final double cellWidth;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final style = AppTypography.serifStyle(fontSize, c.ink, height: 1.1);
    return FittedBox(
      child: Semantics(
        key: const ValueKey('projected-code'),
        label: code.split('').join(' '),
        excludeSemantics: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < code.length; i++) ...[
              if (i > 0) SizedBox(width: gap),
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: c.ink, width: 4)),
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: cellWidth),
                  child: Text(code[i], style: style, textAlign: TextAlign.center),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
