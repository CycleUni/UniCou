import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'activity_models.dart';

/// Longest heading of a part (`SECTION_MAX_CHARS` of the API).
const sectionTitleMaxChars = 100;

/// The questions of an exam or a set cut into its parts (SDD §22.96): runs of the same heading, null = outside any part.
/// [indexes] are places in the whole paper.
typedef SectionRun = ({String? title, List<int> indexes});

List<SectionRun> sectionRuns(List<String?> sections) {
  final runs = <SectionRun>[];
  for (final (i, title) in sections.indexed) {
    if (runs.isNotEmpty && runs.last.title == title) {
      runs.last.indexes.add(i);
    } else {
      runs.add((title: title, indexes: [i]));
    }
  }
  return runs;
}

/// The heading that stands above question [index] of [items], if one does. [continued]: the page begins with this question, inside a
/// part that began on an earlier one.
({String title, bool continued})? sectionHeadAt(List<ActivityItem> items, int index, {bool pageStart = false}) {
  final title = items[index].section;
  if (title == null) return null;
  final starts = index == 0 || items[index - 1].section != title;
  return starts || pageStart ? (title: title, continued: !starts) : null;
}

/// The heading of a part, as on a printed exam. A real heading for screen readers.
class PartHeading extends StatelessWidget {
  const PartHeading(this.title, {super.key, this.continued = false});
  final String title;
  final bool continued;

  /// Above question [index], or null where none stands ([sectionHeadAt]).
  static Widget? above(List<ActivityItem> items, int index, {bool pageStart = false}) {
    final head = sectionHeadAt(items, index, pageStart: pageStart);
    return head == null ? null : PartHeading(head.title, key: ValueKey('section-heading-$index'), continued: head.continued);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Semantics(
      container: true,
      header: true,
      child: Text(continued ? AppLocalizations.of(context).sectionContinued(title) : title, style: Theme.of(context).textTheme.titleLarge),
    ),
  );
}

/// The heading of a part in the editor, above the question it begins with.
class SectionTitleField extends StatelessWidget {
  const SectionTitleField({
    super.key,
    required this.index,
    required this.controller,
    required this.enabled,
    required this.error,
    required this.onChanged,
    required this.onRemove,
  });

  /// The question it stands above.
  final int index;
  final TextEditingController controller;
  final bool enabled;
  final String? error;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: UTextField(
              key: ValueKey('section-title-$index'),
              controller: controller,
              enabled: enabled,
              maxLength: sectionTitleMaxChars,
              label: l10n.sectionTitleLabel,
              helper: l10n.sectionTitleHint,
              error: error,
              onChanged: (_) => onChanged(),
            ),
          ),
          UIconButton(
            key: ValueKey('section-remove-$index'),
            tooltip: l10n.sectionRemove,
            onPressed: enabled ? onRemove : null,
            icon: AppIcons.x,
          ),
        ],
      ),
    );
  }
}
