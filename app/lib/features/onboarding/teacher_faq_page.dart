/// Teacher FAQ and how to reach support (SDD §22.44). Every answer describes what the app does today.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';

class TeacherFaqPage extends ConsumerWidget {
  const TeacherFaqPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final email = ref.watch(appConfigProvider).supportEmail;
    final questions = [
      (l.faqJoinQ, l.faqJoinA),
      (l.faqZuvioQ, l.faqZuvioA),
      (l.faqAppQ, l.faqAppA),
      (l.faqProxyQ, l.faqProxyA),
      (l.faqGpsQ, l.faqGpsA),
      (l.faqExportQ, l.faqExportA),
      (l.faqDeleteQ, l.faqDeleteA),
    ];
    Widget entry(String q, Widget a) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(header: true, child: Text(q, style: theme.textTheme.titleMedium)),
          const SizedBox(height: 4),
          a,
          const SizedBox(height: 16),
          const RuleDivider(),
        ],
      ),
    );
    return UPage(
      title: Text(l.faqTitle),
      leading: UBackButton(onPressed: () => Navigator.of(context).canPop() ? Navigator.of(context).pop() : context.go(Routes.courses)),
      body: ListView(
        key: const ValueKey('teacher-faq'),
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (q, a) in questions) entry(q, Text(a, style: theme.textTheme.bodyMedium)),
                  entry(
                    l.faqContactTitle,
                    email.isEmpty
                        ? Text(l.faqContactNone, key: const ValueKey('faq-no-contact'))
                        : SelectableText(email, key: const ValueKey('faq-contact')),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
