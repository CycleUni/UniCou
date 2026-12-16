import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';
import 'math_text.dart';

/// The delimiters a teacher can type (not translated: they are what goes in the box).
const mathSyntaxExamples = r'\( x^2 \)　$$ \frac{a}{b} $$　\ce{H2O}';

/// The editor's live preview of the formulas being typed (SDD §22.53.1). Nothing until one of [texts] has one.
class MathPreview extends StatelessWidget {
  const MathPreview({super.key, required this.texts});

  /// The prompt first, then the options with their captions.
  final List<({TextEditingController controller, String? caption})> texts;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([for (final t in texts) t.controller]),
    builder: (context, _) {
      if (!texts.any((t) => mayHaveMath(t.controller.text))) return const SizedBox.shrink();
      final l10n = AppLocalizations.of(context);
      final theme = Theme.of(context);
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: UCard(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.mathPreview, style: theme.textTheme.labelLarge),
              for (final t in texts)
                if (t.controller.text.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: MathText(t.caption == null ? t.controller.text : '${t.caption}. ${t.controller.text}'),
                  ),
            ],
          ),
        ),
      );
    },
  );
}
