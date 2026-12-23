import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import 'activity_models.dart';

String actTypeLabel(AppLocalizations l, String? t) => switch (t) {
  'multi' => l.actTypeMulti,
  'text' => l.actTypeText,
  'image' => l.actTypeImage,
  'hotspot' => l.actTypeHotspot,
  'numeric' => l.actTypeNumeric,
  'ordering' => l.actTypeOrdering,
  'single' || null => l.actTypeSingle,
  _ => l.actTypeUnknown,
};

/// Type line of a list row / console: the item type, or "set · N items"; quick and group marked.
String actKindLabel(AppLocalizations l, Activity a) => [
  if (a.isUnsupported)
    l.actTypeUnknown
  else if (a.isPeer)
    l.actKindPeer
  else if (a.isExam)
    l.examKindCount(a.itemCount ?? a.items.length)
  else if (a.isSet)
    l.actSetCount(a.itemCount ?? a.items.length)
  else
    actTypeLabel(l, a.itemType),
  if (a.isQuick) l.actQuickShort,
  if (a.isGroup) l.actGroupShort,
].join(' · ');

IconData actTypeIcon(String? t) => switch (t) {
  'multi' => AppIcons.squareCheck,
  'text' => AppIcons.textAlignStart,
  'image' => AppIcons.image,
  'hotspot' => AppIcons.mapPin,
  'numeric' => AppIcons.hash,
  'ordering' => AppIcons.arrowUpDown,
  'set' => AppIcons.library,
  'peer' => AppIcons.messageSquareText,
  'exam' => AppIcons.clipboardList,
  _ => AppIcons.circleDot,
};

/// Status wording is shared across question, set, exam, and peer screens:
/// draft = Draft (not yet saved as usable), ready = Ready to open (saved and
/// openable), scheduled = Scheduled, open = Live, settling = Finalizing,
/// otherwise Closed. Saving is the action (Save); ready is the state.
String actStatusLabel(AppLocalizations l, String s) => switch (s) {
  'draft' => l.actStatusDraft,
  'ready' => l.actStatusReady,
  'scheduled' => l.actStatusScheduled,
  'open' => l.actStatusOpen,
  'closing' || 'flushing' => l.actStatusSettling,
  'flush_failed' => l.actStatusSettleFailed,
  _ => l.actStatusClosed,
};

/// A, B, C … Z, then 27, 28 …
String optionLetter(int i) => i < 26 ? String.fromCharCode(65 + i) : '${i + 1}';

/// The option text worth showing next to its letter: null when it only repeats the letter (quick questions'
/// options are labelled A–D), so screens never read "A A".
String? optionText(String label, int i) {
  final t = label.trim();
  return t.isEmpty || t == optionLetter(i) ? null : t;
}

/// "A. text", or just "A" when the text only repeats the letter.
String optionCaption(String label, int i) {
  final t = optionText(label, i);
  return t == null ? optionLetter(i) : '${optionLetter(i)}. $t';
}

/// List / console icon of an activity: its kind for sets and exams, else the item type.
IconData actIcon(Activity a) => actTypeIcon(a.isPeer ? 'peer' : (a.isExam ? 'exam' : (a.isSet ? 'set' : a.itemType)));

/// Display zone is fixed UTC+8 (`Asia/Taipei`, SDD §8): a wall-clock `DateTime` built from an epoch, components only.
DateTime taipeiWall(int epochMs) {
  final t = DateTime.fromMillisecondsSinceEpoch(epochMs, isUtc: true).add(const Duration(hours: 8));
  return DateTime(t.year, t.month, t.day, t.hour, t.minute);
}

/// The epoch (ms) of a Taipei wall-clock time given by [wall]'s components.
int taipeiEpoch(DateTime wall) =>
    DateTime.utc(wall.year, wall.month, wall.day, wall.hour, wall.minute).millisecondsSinceEpoch - const Duration(hours: 8).inMilliseconds;

/// `yyyy-MM-dd HH:mm` in Taipei time.
String taipeiText(int epochMs) {
  final w = taipeiWall(epochMs);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${w.year}-${two(w.month)}-${two(w.day)} ${two(w.hour)}:${two(w.minute)}';
}
