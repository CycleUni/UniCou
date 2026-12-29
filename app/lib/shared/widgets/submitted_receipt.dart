import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// "Handed in / answered" receipt at the top of a paper that can no longer be changed: a check mark, the time and what
/// happened to the answers, set on the page itself.
class SubmittedReceipt extends StatelessWidget {
  const SubmittedReceipt({super.key, required this.title, this.titleKey, this.note});

  final String title;
  final Key? titleKey;

  /// One line under the title (what happened to the answers).
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    return Semantics(
      key: const ValueKey('submitted-receipt'),
      liveRegion: true,
      container: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(AppIcons.check, size: AppIconSize.xl, color: c.success),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, key: titleKey, style: theme.textTheme.titleLarge),
                if (note != null) Text(note!, style: theme.textTheme.bodyMedium?.copyWith(color: c.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A written answer that can no longer be edited: quoted text under a rule on its leading edge, no box, so it does
/// not look like a field waiting for input.
class ReadOnlyAnswer extends StatelessWidget {
  const ReadOnlyAnswer(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final theme = Theme.of(context);
    final empty = text.trim().isEmpty;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: BorderDirectional(start: BorderSide(color: c.lineStrong, width: 3)),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 4, 0, 4),
        child: Text(
          empty ? AppLocalizations.of(context).answerNotAnswered : text,
          style: empty ? theme.textTheme.bodyMedium?.copyWith(color: c.muted) : theme.textTheme.bodyLarge,
        ),
      ),
    );
  }
}
