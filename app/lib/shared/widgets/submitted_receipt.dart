import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../l10n/gen/app_localizations.dart';

/// "Handed in / answered" receipt at the top of a paper that can no longer be changed: success-coloured ground,
/// a check mark and the time, so it reads as done rather than as one more line of text.
class SubmittedReceipt extends StatelessWidget {
  const SubmittedReceipt({super.key, required this.title, this.titleKey, this.note});

  final String title;
  final Key? titleKey;

  /// One line under the title (what happened to the answers).
  final String? note;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      child: DecoratedBox(
        key: const ValueKey('submitted-receipt'),
        decoration: BoxDecoration(
          color: c.successContainer,
          borderRadius: BorderRadius.circular(AppRadius.object),
          border: Border.all(color: c.success),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(AppIcons.circleCheckBig, size: 22, color: c.success),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      key: titleKey,
                      style: theme.textTheme.titleMedium?.copyWith(color: c.onSuccessContainer),
                    ),
                    if (note != null) ...[
                      const SizedBox(height: 2),
                      Text(note!, style: theme.textTheme.bodyMedium?.copyWith(color: c.onSuccessContainer)),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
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
