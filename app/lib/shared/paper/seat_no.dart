import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/typography.dart';

/// A seat number (or "–") as a plain bold numeral in a fixed-width cell: the paper replacement for a
/// round avatar in roster-style lists.
class SeatNo extends StatelessWidget {
  const SeatNo(this.seat, {super.key, this.width = 40});

  final int? seat;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Center(
      child: Text(seat?.toString() ?? '–', maxLines: 1, style: AppTypography.numeralStyle(18, context.appColors.inkSoft, height: 1.2)),
    ),
  );
}
