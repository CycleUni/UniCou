import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/ui_metrics.dart';
import '../../core/time/course_zone.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';

String attStatusLabel(AppLocalizations l, String s) => switch (s) {
  'on_time' => l.attOnTime,
  'late' => l.attLate,
  'leave' => l.attLeave,
  _ => l.attAbsent,
};

String attModeLabel(AppLocalizations l, String m) => switch (m) {
  'gps' => l.attModeGps,
  'manual' => l.attModeManual,
  _ => l.attModeQuick,
};

String attPhaseLabel(AppLocalizations l, String p) => switch (p) {
  'open' => l.attPhaseOpen,
  'closing' || 'flushing' || 'flush_failed' => l.attPhaseSettling,
  'scheduled' => l.attPhaseScheduled,
  'cancelled' => l.attPhaseCancelled,
  _ => l.attPhaseClosed,
};

String? gpsFlagLabel(AppLocalizations l, String f) => switch (f) {
  'out_of_range' => l.gpsOutOfRange,
  'low_accuracy' => l.gpsLowAccuracy,
  'confirmed' => l.gpsConfirmed,
  _ => null,
};

/// What a record says about its location and the other signs staff should check (`review_reasons`), one text each. [distanceM]
/// stands behind the location flag; [located] = the record has a position, so that a confirmed one is a confirmed location.
List<String> reviewTexts(
  AppLocalizations l, {
  required String gpsFlag,
  required List<String> reasons,
  int? distanceM,
  required bool located,
}) {
  final flag = gpsFlag == 'confirmed' && !located ? l.attReviewed : gpsFlagLabel(l, gpsFlag);
  return [
    if (flag != null) distanceM == null ? flag : '$flag ($distanceM m)',
    for (final r in reasons)
      if (r != gpsFlag)
        switch (r) {
          'shared_device' => l.attReviewSharedDevice,
          'mock_location' => l.attReviewMockLocation,
          _ => gpsFlagLabel(l, r) ?? l.attReviewOther,
        },
  ];
}

/// The button that settles [reasons]: a location is confirmed, anything else is only marked as looked at.
String reviewConfirmLabel(AppLocalizations l, List<String> reasons) =>
    reasons.every((r) => r == 'out_of_range' || r == 'low_accuracy') ? l.gpsConfirmAction : l.attReviewConfirm;

/// Suspected out-of-range rows are orange (SDD §16.10).
Color statusColor(BuildContext context, String s) {
  final c = context.appColors;
  final scheme = Theme.of(context).colorScheme;
  return switch (s) {
    'on_time' => c.success,
    'late' => c.warning,
    'leave' => scheme.tertiary,
    _ => scheme.outline,
  };
}

Color suspiciousColor(BuildContext context) => context.appColors.caution;

String clockTime(int ms) => _clock(deviceTime(ms));
String dateTime(int ms) => _dateTime(deviceTime(ms));

String _clock(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

String _dateTime(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

/// 0 = Sunday … 6 = Saturday (the backend's numbering).
String weekdayLabel(AppLocalizations l, int d) => switch (d) {
  0 => l.attWeekday0,
  1 => l.attWeekday1,
  2 => l.attWeekday2,
  3 => l.attWeekday3,
  4 => l.attWeekday4,
  5 => l.attWeekday5,
  _ => l.attWeekday6,
};

/// Monday-first display order of the 0 = Sunday weekday numbers.
const weekdayOrder = [1, 2, 3, 4, 5, 6, 0];

/// `YYYY-MM-DD` of a local date.
String isoDate(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

/// Tag variant of an attendance status: on time green, absent brick, the rest plain ink.
PaperTagVariant statusTagVariant(String s) => switch (s) {
  'on_time' => PaperTagVariant.success,
  'absent' => PaperTagVariant.brick,
  _ => PaperTagVariant.normal,
};

/// A static count ("On time 12") with the status color as a dot in front: a framed tag, not a tappable chip.
class StatusCountTag extends StatelessWidget {
  const StatusCountTag({super.key, required this.label, required this.value, required this.color});
  final String label;
  final int? value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    // A tag is a label, not content: never selectable, never I-beam.
    return SelectionContainer.disabled(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(AppRadius.button),
          border: Border.all(color: c.line, width: context.ui.lineWidth),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: const SizedBox.square(dimension: 12),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text('$label ${value ?? '–'}', style: Theme.of(context).textTheme.labelLarge!.copyWith(color: c.ink)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
