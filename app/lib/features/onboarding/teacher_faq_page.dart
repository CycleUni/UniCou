/// Teacher FAQ and how to reach support (SDD §22.44). Every answer describes what the app does today.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/config/app_config.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'sample_course.dart';

class TeacherFaqPage extends ConsumerWidget {
  const TeacherFaqPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final email = ref.watch(appConfigProvider).supportEmail;
    final auth = ref.watch(authStateProvider);
    final canCreate = auth is SignedIn && auth.canCreateCourses;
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
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: UObjectCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(header: true, child: Text(q, style: theme.textTheme.titleMedium)),
            const SizedBox(height: 4),
            a,
          ],
        ),
      ),
    );
    return UPage(
      title: Text(l.faqTitle),
      leading: UBackButton(onPressed: () => Navigator.of(context).canPop() ? Navigator.of(context).pop() : context.go(Routes.courses)),
      body: ListView(
        key: const ValueKey('teacher-faq'),
        padding: const EdgeInsets.only(bottom: 32).clearOfBottom(context),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Always here for teachers: the course list's guide can be closed (SDD §22.44).
                  if (canCreate)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l.sampleCreateHint, style: theme.textTheme.bodyMedium),
                          const SizedBox(height: 8),
                          const CreateSampleCourseButton(),
                        ],
                      ),
                    ),
                  const SizedBox(height: 16),
                  for (final (q, a) in questions) entry(q, Text(a, style: theme.textTheme.bodyMedium)),
                  entry(
                    l.faqContactTitle,
                    email.isEmpty
                        ? Text(l.faqContactNone, key: const ValueKey('faq-no-contact'))
                        : USelectableText(email, key: const ValueKey('faq-contact')),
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
