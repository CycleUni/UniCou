import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';

/// 「顯示在學生首頁」 (SDD §22.10): off = students only see the open sheet after opening the course.
/// Attendance never sends push (D-18), so this is the only way it reaches students' Home page.
class ShowOnHomeSwitch extends StatelessWidget {
  const ShowOnHomeSwitch({required this.value, required this.onChanged, super.key});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SwitchListTile(
      key: const ValueKey('show-on-home'),
      contentPadding: EdgeInsets.zero,
      value: value,
      onChanged: onChanged,
      title: Text(l10n.attShowOnHome),
      subtitle: Text(l10n.attShowOnHomeHint),
    );
  }
}
