import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// The way into the exam-security settings page (`seb_settings_page.dart`, loaded on first use) from an exam's editor and console.
class SebSettingsButton extends StatelessWidget {
  const SebSettingsButton({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  Widget build(BuildContext context) => UButton.secondary(
    key: const ValueKey('seb-settings'),
    onPressed: () => context.push('/courses/$courseId/activities/$activityId/seb'),
    icon: AppIcons.shieldCheck,
    label: Text(AppLocalizations.of(context).sebManage),
  );
}
