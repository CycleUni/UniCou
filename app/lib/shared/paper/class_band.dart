import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/class_time.dart';

/// The part of a teacher's page that is about the class right now: a strip of ink from edge to edge on the paper page, with
/// the tools below it staying on paper. Not [on], it is a plain padded block.
class ClassBand extends StatelessWidget {
  const ClassBand({super.key, this.on = true, this.padding = const EdgeInsets.fromLTRB(16, 16, 16, 20), required this.child});

  final bool on;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClassTime(
    on: on,
    child: Builder(
      builder: (context) => ColoredBox(
        color: context.appColors.paper,
        child: Padding(padding: padding, child: child),
      ),
    ),
  );
}
