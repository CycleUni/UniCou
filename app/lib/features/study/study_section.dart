import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/rule_divider.dart';
import '../../shared/paper/section_heading.dart';
import '../../shared/ui/ui.dart';

/// A group of the review tab in the language of Home: a heading, 12, and one card. The entries of the group are rows of
/// that card with a line between them, so that a list reads as one thing and not as a stack of cards.
class StudySection extends StatelessWidget {
  const StudySection({super.key, required this.title, this.action, this.count, this.top = 0, required this.rows});

  /// Space between two sections: with [_headingInset] the 24 that Home has.
  static const gap = 16.0;

  /// Above a heading's title, so that a button in its line stands level with the title without pushing it down, and the
  /// headings of two columns stay level whether they have one or not.
  static const _headingInset = 8.0;

  final String title;

  /// Buttons at the end of the heading's line.
  final Widget? action;

  /// How many entries there are, muted, at the end of the line.
  final int? count;

  /// Space above: none for the first section of a column.
  final double top;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: top),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SectionHeading(
                title,
                padding: const EdgeInsets.only(top: _headingInset, bottom: 12),
                action: count == null
                    ? null
                    : Text('$count', style: Theme.of(context).textTheme.labelLarge?.copyWith(color: context.appColors.muted)),
              ),
            ),
            ?action,
          ],
        ),
        UObjectCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, row) in rows.indexed) ...[if (i > 0) const RuleDivider(height: 1), row],
            ],
          ),
        ),
      ],
    ),
  );
}

/// The last row of a group that shows only its first entries: all of them, or the few again.
class StudyShowAll extends StatelessWidget {
  const StudyShowAll({super.key, required this.count, required this.all, required this.onPressed});

  final int count;
  final bool all;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: UButton.quiet(onPressed: onPressed, label: Text(all ? l10n.qsetHistoryLess : l10n.qsetHistoryAll(count))),
      ),
    );
  }
}
