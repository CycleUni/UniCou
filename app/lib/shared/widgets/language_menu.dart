import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/locale.dart';
import '../../l10n/gen/app_localizations.dart';

String languageLabel(AppLocalizations l10n, LanguagePref p) => switch (p) {
  LanguagePref.system => l10n.languageSystem,
  LanguagePref.zhTw => l10n.languageZhTw,
  LanguagePref.en => l10n.languageEn,
};

/// Globe button with the three choices, for the sign-in screens (signed in, 帳號 › 語言 has its own page).
class LanguageMenuButton extends ConsumerWidget {
  const LanguageMenuButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final current = ref.watch(languageProvider);
    return PopupMenuButton<LanguagePref>(
      key: const ValueKey('language-menu'),
      tooltip: l10n.languageTitle,
      icon: const Icon(Icons.language),
      initialValue: current,
      onSelected: (p) => ref.read(languageProvider.notifier).set(p),
      itemBuilder: (_) => [
        for (final p in LanguagePref.values)
          CheckedPopupMenuItem(key: ValueKey('language-${p.name}'), value: p, checked: p == current, child: Text(languageLabel(l10n, p))),
      ],
    );
  }
}
