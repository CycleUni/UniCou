import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/ui_metrics.dart';
import '../../l10n/gen/app_localizations.dart';
import 'tappable.dart';

/// An explanation that is read once: its first [lines] lines and "More" where it is longer, the whole of it after a tap.
/// Only for how something works. What a reader has to know before acting (privacy, consequences, limits, what cannot be
/// undone) stays a plain text, in full.
class UHelpText extends StatefulWidget {
  const UHelpText(this.text, {super.key, this.style, this.lines = 2});

  final String text;

  /// Defaults to the theme's bodyMedium.
  final TextStyle? style;
  final int lines;

  @override
  State<UHelpText> createState() => _UHelpTextState();
}

class _UHelpTextState extends State<UHelpText> {
  var _open = false;

  @override
  void didUpdateWidget(UHelpText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _open = false;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final style = widget.style ?? theme.textTheme.bodyMedium!;
    final link = theme.textTheme.labelLarge!.copyWith(color: context.appColors.accent);
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: DefaultTextStyle.of(context).style.merge(style)),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
          // "More" is a line of its own: folding has to save at least one besides.
          maxLines: widget.lines + 1,
        )..layout(maxWidth: box.maxWidth);
        final long = painter.didExceedMaxLines;
        painter.dispose();
        if (!long) return Text(widget.text, style: style);
        if (!_open) {
          return Semantics(
            expanded: false,
            child: UTappable(
              key: const ValueKey('help-more'),
              // Screen readers get the whole text at once.
              semanticLabel: widget.text,
              excludeChildSemantics: true,
              onTap: () => setState(() => _open = true),
              builder: (context, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.text, style: style, maxLines: widget.lines, overflow: TextOverflow.ellipsis),
                  Text(l10n.actMore, style: link),
                ],
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.text, style: style),
            Semantics(
              expanded: true,
              child: UTappable(
                key: const ValueKey('help-less'),
                onTap: () => setState(() => _open = false),
                builder: (context, _) => ConstrainedBox(
                  constraints: BoxConstraints(minHeight: context.ui.minTarget, minWidth: context.ui.minTarget),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(l10n.helpLess, style: link),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
