import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';

String actTypeLabel(AppLocalizations l, String? t) => switch (t) {
  'multi' => l.actTypeMulti,
  'text' => l.actTypeText,
  _ => l.actTypeSingle,
};

IconData actTypeIcon(String? t) => switch (t) {
  'multi' => Icons.check_box_outlined,
  'text' => Icons.short_text,
  _ => Icons.radio_button_checked,
};

String actStatusLabel(AppLocalizations l, String s) => switch (s) {
  'draft' => l.actStatusDraft,
  'ready' || 'scheduled' => l.actStatusReady,
  'open' => l.actStatusOpen,
  'closing' || 'flushing' || 'flush_failed' => l.actStatusSettling,
  _ => l.actStatusClosed,
};

String actDurationLabel(AppLocalizations l, int? sec) {
  if (sec == null) return l.actNoLimit;
  if (sec % 60 == 0) return l.actMinutes(sec ~/ 60);
  return l.actSeconds(sec);
}

/// Duration presets for the editor (seconds; null = no limit, T-LIVE-03).
const durationPresets = <int?>[null, 30, 60, 120, 180, 300, 600];

/// A, B, C … Z, then 27, 28 …
String optionLetter(int i) => i < 26 ? String.fromCharCode(65 + i) : '${i + 1}';
