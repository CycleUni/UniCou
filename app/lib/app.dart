import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/layout/theme.dart';
import 'core/routing/router.dart';

import 'l10n/gen/app_localizations.dart';

/// Root widget: router, themes, zh_TW localisation.
class UniCouApp extends ConsumerWidget {
  const UniCouApp({super.key});

  static const supportedLocales = [Locale('zh', 'TW'), Locale('zh')];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      routerConfig: ref.watch(routerProvider),
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      locale: const Locale('zh', 'TW'),
      supportedLocales: supportedLocales,
      // `.delegates` (plural) also registers the matching Cupertino localisations.
      localizationsDelegates: const [AppLocalizations.delegate, ...GlobalMaterialLocalizations.delegates],
    );
  }
}
