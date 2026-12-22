import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/locale.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

String languageLabel(AppLocalizations l10n, LanguagePref p) => switch (p) {
  LanguagePref.system => l10n.languageSystem,
  LanguagePref.zhTw => l10n.languageZhTw,
  LanguagePref.en => l10n.languageEn,
};

/// Globe button with the three choices, for the sign-in screens (signed in, Account › Language has its own page).
class LanguageMenuButton extends ConsumerWidget {
  const LanguageMenuButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (systemLanguageOnly) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final current = ref.watch(languageProvider);
    return UMenuButton<LanguagePref>(
      key: const ValueKey('language-menu'),
      tooltip: l10n.languageTitle,
      icon: AppIcons.globe,
      onSelected: (p) => ref.read(languageProvider.notifier).set(p),
      items: [
        for (final p in LanguagePref.values)
          UMenuItem(key: ValueKey('language-${p.name}'), value: p, selected: p == current, label: languageLabel(l10n, p)),
      ],
    );
  }
}
