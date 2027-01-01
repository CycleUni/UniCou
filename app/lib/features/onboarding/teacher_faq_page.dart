/// Teacher FAQ (SDD §22.44): the help centre's page, below the sample course button.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/legal/legal_links.dart';
import '../../shared/ui/ui.dart';
import 'sample_course.dart';

class TeacherFaqPage extends ConsumerWidget {
  const TeacherFaqPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final auth = ref.watch(authStateProvider);
    final canCreate = auth is SignedIn && auth.canCreateCourses;
    final view = ref.watch(documentViewProvider)(helpCentreUrl(context, HelpPage.teacherFaq.path), l.faqTitle);
    // Always here for teachers: the course list's guide can be closed (SDD §22.44).
    final sample = canCreate
        ? Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.sampleCreateHint, style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 8),
                const CreateSampleCourseButton(),
              ],
            ),
          )
        : null;
    return UPage(
      title: Text(l.faqTitle),
      leading: UBackButton(onPressed: () => Navigator.of(context).canPop() ? Navigator.of(context).pop() : context.go(Routes.courses)),
      body: view != null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?sample,
                Expanded(child: view),
              ],
            )
          : ListView(
              padding: EdgeInsets.zero.clearOfBottom(context),
              children: [
                ?sample,
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: UButton.secondary(
                      key: const ValueKey('faq-open'),
                      onPressed: () => HelpPage.teacherFaq.open(context, ref),
                      icon: AppIcons.info,
                      label: Text(l.faqTitle),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
