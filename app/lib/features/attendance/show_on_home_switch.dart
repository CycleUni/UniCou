import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// "Show on students' Home page" (SDD §22.10): off = students only see the open sheet after opening the course.
/// Attendance never sends push (D-18), so this is the only way it reaches students' Home page.
class ShowOnHomeSwitch extends StatelessWidget {
  const ShowOnHomeSwitch({required this.value, required this.onChanged, super.key});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return USwitchRow(
      key: const ValueKey('show-on-home'),
      padding: EdgeInsets.zero,
      value: value,
      onChanged: onChanged,
      title: Text(l10n.attShowOnHome),
      subtitle: Text(l10n.attShowOnHomeHint),
    );
  }
}

/// Starting value of the switch: the teacher's last choice, from any course (kept by the server).
bool initialShowOnHome(WidgetRef ref) => switch (ref.read(authStateProvider)) {
  final SignedIn me => me.attendanceShowOnHome,
  _ => true,
};

/// The server stored [value] as the new default with the request that used it; mirror it locally so the next
/// dialog in any course starts from it without reloading `/me`.
void rememberShowOnHome(WidgetRef ref, bool value) {
  final me = ref.read(authStateProvider);
  if (me is SignedIn && me.attendanceShowOnHome != value) {
    ref.read(authStateProvider.notifier).set(me.copyWith(attendanceShowOnHome: value));
  }
}
