import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../shared/ui/ui.dart';

/// A class tool that is on, in one line: its name, how it stands, projecting it, and everything else behind a press on the line.
class RunningToolLine extends StatelessWidget {
  const RunningToolLine({
    super.key,
    required this.icon,
    required this.name,
    required this.status,
    this.statusKey,
    required this.openKey,
    required this.onOpen,
    this.expanded,
    this.actions = const [],
    this.below = const [],
  });

  final IconData icon;
  final String name;
  final String status;
  final Key? statusKey;
  final Key openKey;
  final VoidCallback onOpen;

  /// Unfolds in place; null: it opens a page.
  final bool? expanded;
  final List<Widget> actions;

  /// Under the line, inside its rule.
  final List<Widget> below;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final theme = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: c.line, width: context.ui.lineWidth),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: UTappable(
                  key: openKey,
                  onTap: onOpen,
                  semanticLabel: '$name, $status',
                  excludeChildSemantics: true,
                  builder: (context, _) => ConstrainedBox(
                    constraints: BoxConstraints(minHeight: context.ui.minTarget),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
                      child: Row(
                        children: [
                          Icon(icon, size: AppIconSize.md, color: c.inkSoft),
                          const SizedBox(width: 12),
                          // Under each other where they do not fit beside each other.
                          Expanded(
                            child: Wrap(
                              spacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(name, style: theme.titleSmall),
                                Text(
                                  status,
                                  key: statusKey,
                                  style: theme.bodySmall?.copyWith(color: c.muted),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              ...actions,
              // The same press as the line, which says it for a screen reader and the keyboard.
              ExcludeFocus(
                child: ExcludeSemantics(
                  child: UTappable(
                    onTap: onOpen,
                    builder: (context, _) => Padding(
                      padding: const EdgeInsets.fromLTRB(4, 12, 16, 12),
                      child: Icon(
                        switch (expanded) {
                          null => AppIcons.chevronRight,
                          true => AppIcons.chevronUp,
                          false => AppIcons.chevronDown,
                        },
                        size: AppIconSize.md,
                        color: c.inkSoft,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          ...below,
        ],
      ),
    );
  }
}
