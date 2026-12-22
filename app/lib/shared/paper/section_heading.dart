import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';

/// Sans section title with a short accent rule (22 x 2) underneath and an optional trailing [action].
class SectionHeading extends StatelessWidget {
  const SectionHeading(this.title, {super.key, this.action, this.padding = EdgeInsets.zero});

  final String title;
  final Widget? action;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final style = Theme.of(context).textTheme.titleMedium!.copyWith(fontSize: 17);
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                // A section heading is chrome, like the page head: never part of a selection.
                child: SelectionContainer.disabled(
                  child: Semantics(header: true, child: Text(title, style: style)),
                ),
              ),
              ?action,
            ],
          ),
          const SizedBox(height: 4),
          ExcludeSemantics(
            child: SizedBox(width: 22, height: 2, child: ColoredBox(color: c.accent)),
          ),
        ],
      ),
    );
  }
}
