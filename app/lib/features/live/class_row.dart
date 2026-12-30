import 'package:material_ui/material_ui.dart';

import '../../shared/ui/ui.dart';

/// A row of the class page: an icon, what it is with a line under it, and its button. The button goes under the text where it
/// would leave the text too little room: labels are much longer in English than in Chinese.
class ClassRow extends StatelessWidget {
  const ClassRow({super.key, required this.icon, required this.title, required this.hint, required this.action, this.button});

  final IconData icon;
  final Text title;
  final String hint;

  /// The words on [button].
  final String action;

  /// Null: only the text.
  final Widget? button;

  /// Around the label of a button: its icon and padding.
  static const _aroundLabel = 64.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final c = context.appColors;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DefaultTextStyle.merge(style: theme.bodyLarge, child: title),
        Text(hint, style: theme.bodyMedium?.copyWith(color: c.inkSoft)),
      ],
    );
    final button = this.button;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: AppIconSize.lg, color: c.inkSoft),
          const SizedBox(width: 16),
          Expanded(
            child: button == null
                ? text
                : LayoutBuilder(
                    builder: (context, box) =>
                        box.maxWidth - _aroundLabel - lineWidth(context, action, theme.labelLarge) >=
                            MediaQuery.textScalerOf(context).scale(120)
                        ? Row(
                            children: [
                              Expanded(child: text),
                              const SizedBox(width: 8),
                              button,
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              text,
                              const SizedBox(height: 8),
                              Align(alignment: AlignmentDirectional.centerEnd, child: button),
                            ],
                          ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// How wide [text] is on one line, at the reader's text size.
double lineWidth(BuildContext context, String text, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}
