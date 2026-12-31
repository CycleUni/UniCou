import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/math/math_text.dart';
import '../../shared/ui/ui.dart';
import '../activities/activity_models.dart';
import '../activities/media_image.dart';

/// One choice of a question as the person answering sees it (the live tab and the guest page).
class OptionTile extends StatelessWidget {
  const OptionTile({
    super.key,
    required this.caption,
    required this.option,
    required this.multi,
    required this.selected,
    required this.showCorrect,
    required this.onTap,
  });

  /// "A. text", or "A" alone when the text only repeats the letter.
  final String caption;
  final ActivityOption option;
  final bool multi;
  final bool selected;
  final bool showCorrect;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final lw = context.ruleWidth;
    final correct = showCorrect && option.isCorrect == true;
    final tone = selected ? colors.accent : colors.ink;
    // A ruled row (no card): a line above, a 3px accent line and accent text when selected.
    return Semantics(
      container: true,
      inMutuallyExclusiveGroup: multi ? null : true,
      checked: selected,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: colors.line, width: lw),
            left: BorderSide(color: selected ? colors.accent : Colors.transparent, width: 3),
          ),
        ),
        child: URow(
          onTap: onTap,
          leading: Icon(
            multi ? (selected ? AppIcons.squareCheck : AppIcons.square) : (selected ? AppIcons.circleDot : AppIcons.circle),
            color: selected ? colors.accent : null,
          ),
          title: option.mediaFileId == null
              ? MathText(caption, style: TextStyle(color: tone))
              : Row(
                  children: [
                    Flexible(
                      child: MathText(caption, style: TextStyle(color: tone)),
                    ),
                    const SizedBox(width: 8),
                    MediaImage(fileId: option.mediaFileId!, height: 48),
                  ],
                ),
          // Correct is marked with an icon and a label, never by color alone.
          trailing: correct
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.circleCheck, color: colors.success),
                    const SizedBox(width: 4),
                    Text(
                      AppLocalizations.of(context).liveCorrectAnswer,
                      style: theme.textTheme.labelLarge?.copyWith(color: colors.onSuccessContainer),
                    ),
                  ],
                )
              : null,
        ),
      ),
    );
  }
}
