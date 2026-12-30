import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/theme/ui_metrics.dart';
import '../../l10n/gen/app_localizations.dart';
import 'button.dart';
import 'dialog.dart';
import 'field.dart';
import 'tappable.dart';

/// Picks a day between [firstDate] and [lastDate] from a month grid.
Future<DateTime?> showUDatePicker({
  required BuildContext context,
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
}) => showUDialog<DateTime>(
  context: context,
  builder: (_) =>
      _DatePicker(initial: DateUtils.dateOnly(initialDate), first: DateUtils.dateOnly(firstDate), last: DateUtils.dateOnly(lastDate)),
);

class _DatePicker extends StatefulWidget {
  const _DatePicker({required this.initial, required this.first, required this.last});
  final DateTime initial, first, last;

  @override
  State<_DatePicker> createState() => _DatePickerState();
}

class _DatePickerState extends State<_DatePicker> {
  late DateTime _picked = widget.initial;
  late DateTime _month = DateTime(widget.initial.year, widget.initial.month);

  bool _inRange(DateTime d) => !d.isBefore(widget.first) && !d.isAfter(widget.last);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ml = MaterialLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final firstDow = ml.firstDayOfWeekIndex; // 0 = Sunday
    final lead = (DateTime(_month.year, _month.month).weekday % 7 - firstDow) % 7;
    final days = DateUtils.getDaysInMonth(_month.year, _month.month);
    final prev = DateTime(_month.year, _month.month - 1);
    final next = DateTime(_month.year, _month.month + 1);
    final today = DateUtils.dateOnly(DateTime.now());
    return UDialog(
      key: const ValueKey('u-date-picker'),
      // Picker chrome (the chosen day, month, weekdays, day cells): never selectable.
      title: SelectionContainer.disabled(child: Text(ml.formatFullDate(_picked))),
      // Seven full touch-target columns plus the dialog's content padding (D44; 56 in projector mode).
      maxWidth: 48 + 7 * context.ui.minTarget,
      // A short window or large text: the month scrolls instead of overflowing.
      scrollable: true,
      content: SelectionContainer.disabled(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(child: Text(ml.formatMonthYear(_month), style: text.titleMedium)),
                UIconButton(
                  key: const ValueKey('date-prev-month'),
                  icon: AppIcons.chevronLeft,
                  tooltip: ml.previousMonthTooltip,
                  onPressed: DateTime(prev.year, prev.month + 1, 0).isBefore(widget.first) ? null : () => setState(() => _month = prev),
                ),
                UIconButton(
                  key: const ValueKey('date-next-month'),
                  icon: AppIcons.chevronRight,
                  tooltip: ml.nextMonthTooltip,
                  onPressed: next.isAfter(widget.last) ? null : () => setState(() => _month = next),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Center(
                      child: ExcludeSemantics(child: Text(ml.narrowWeekdays[(firstDow + i) % 7], style: text.labelMedium!.tinted(c.muted))),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            GridView.count(
              crossAxisCount: 7,
              // Each day cell is a full touch target tall (D44), whatever the dialog width allows across.
              mainAxisExtent: context.ui.minTarget,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (var i = 0; i < lead; i++) const SizedBox.shrink(),
                for (var d = 1; d <= days; d++)
                  Builder(
                    builder: (context) {
                      final day = DateTime(_month.year, _month.month, d);
                      final on = DateUtils.isSameDay(day, _picked);
                      final ok = _inRange(day);
                      return UTappable(
                        key: ValueKey('date-day-$d'),
                        onTap: ok ? () => setState(() => _picked = day) : null,
                        selected: on,
                        semanticLabel: ml.formatFullDate(day),
                        excludeChildSemantics: true,
                        builder: (_, s) {
                          final pressed = s.contains(WidgetState.pressed);
                          final active = s.contains(WidgetState.hovered) || pressed || s.contains(WidgetState.focused);
                          final base = on ? c.accent : (active ? c.accentSoft : Colors.transparent);
                          final face = context.ui.minTarget - 10;
                          final cell = Container(
                            width: face,
                            height: face,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: pressed ? uPressedGround(base, c.ink) : base,
                              shape: BoxShape.circle,
                              border: !on && DateUtils.isSameDay(day, today)
                                  ? Border.all(color: c.accent, width: context.ui.lineWidth)
                                  : null,
                            ),
                            child: Text('$d', style: text.bodyMedium!.tinted(on ? c.onAccent : (ok ? c.ink : c.line))),
                          );
                          return Center(
                            child: s.contains(WidgetState.focused) ? UFocusRing(radius: face / 2, solid: on, child: cell) : cell,
                          );
                        },
                      );
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(key: const ValueKey('date-ok'), onPressed: () => Navigator.of(context).pop(_picked), label: Text(l10n.confirm)),
      ],
    );
  }
}

/// Picks a time of day with two lists (hours 00–23, minutes in [minuteStep]s): no platform clock face or
/// wheel.
Future<TimeOfDay?> showUTimePicker({required BuildContext context, required TimeOfDay initialTime, int minuteStep = 1}) =>
    showUDialog<TimeOfDay>(
      context: context,
      builder: (_) => _TimePicker(initial: initialTime, step: minuteStep),
    );

class _TimePicker extends StatefulWidget {
  const _TimePicker({required this.initial, required this.step});
  final TimeOfDay initial;
  final int step;

  @override
  State<_TimePicker> createState() => _TimePickerState();
}

class _TimePickerState extends State<_TimePicker> {
  late int _h = widget.initial.hour;
  late int _m = (widget.initial.minute ~/ widget.step) * widget.step;

  static String _two(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ml = MaterialLocalizations.of(context);
    return UDialog(
      key: const ValueKey('u-time-picker'),
      title: SelectionContainer.disabled(child: Text('${_two(_h)}:${_two(_m)}')),
      maxWidth: 340,
      content: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: USelect<int>(
              key: const ValueKey('time-hour'),
              label: ml.timePickerHourLabel,
              value: _h,
              options: [for (var h = 0; h < 24; h++) USelectOption(h, _two(h))],
              onChanged: (v) => setState(() => _h = v),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: USelect<int>(
              key: const ValueKey('time-minute'),
              label: ml.timePickerMinuteLabel,
              value: _m,
              options: [for (var m = 0; m < 60; m += widget.step) USelectOption(m, _two(m))],
              onChanged: (v) => setState(() => _m = v),
            ),
          ),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('time-ok'),
          onPressed: () => Navigator.of(context).pop(TimeOfDay(hour: _h, minute: _m)),
          label: Text(l10n.confirm),
        ),
      ],
    );
  }
}

/// The box of a value that is picked, not typed: tapping anywhere on it opens the picker ([onTap]; null = disabled). [UDateField]
/// is one with a calendar.
class UPickerField extends StatelessWidget {
  const UPickerField({
    super.key,
    required this.value,
    required this.icon,
    required this.onTap,
    this.label,
    this.hint,
    this.helper,
    this.error,
    this.required = false,
    this.onClear,
  });

  final String? value;
  final IconData icon;
  final VoidCallback? onTap;
  final String? label;
  final String? hint;
  final String? helper;
  final String? error;
  final bool required;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final ml = MaterialLocalizations.of(context);
    final enabled = onTap != null;
    final text = value;
    return UTappable(
      onTap: onTap,
      semanticLabel: [?label, ?(text ?? hint), if (onClear == null) ?(error ?? helper)].join(', '),
      excludeChildSemantics: onClear == null,
      builder: (context, s) => UFieldLabelRoom(
        label: label,
        child: InputDecorator(
          isFocused: s.contains(WidgetState.focused),
          isHovering: s.contains(WidgetState.hovered),
          isEmpty: text == null,
          decoration: uFieldDecoration(
            context,
            label: label,
            hint: hint,
            helper: helper,
            error: error,
            required: required,
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (onClear != null && value != null)
                  UTappable(
                    onTap: enabled ? onClear : null,
                    tooltip: ml.deleteButtonTooltip,
                    // A full touch target for the clear mark (D44).
                    builder: (_, s) => SizedBox.square(
                      dimension: context.ui.minTarget,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: s.contains(WidgetState.pressed)
                              ? uPressedGround(c.accentSoft, c.ink)
                              : s.contains(WidgetState.hovered) || s.contains(WidgetState.focused)
                              ? c.accentSoft
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(AppRadius.button),
                        ),
                        child: Center(
                          child: Icon(AppIcons.x, size: AppIconSize.sm, color: c.inkSoft),
                        ),
                      ),
                    ),
                  ),
                Icon(icon, size: AppIconSize.md, color: enabled ? c.inkSoft : c.muted),
              ],
            ),
            enabled: enabled,
          ),
          child: text == null
              ? null
              : Text(
                  text,
                  // Large text on a phone.
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyLarge!.tinted(enabled ? c.ink : c.muted),
                ),
        ),
      ),
    );
  }
}

/// D51: the one date trigger of the app, shaped like [USelect] (same decoration, calendar icon
/// instead of the chevron): a label above, the chosen day as the value, tapping opens
/// [showUDatePicker]. [valueText] overrides how the value reads (callers with their own date
/// format); [onClear] adds a clear button for an optional date. A null [onChanged] disables it.
class UDateField extends StatelessWidget {
  const UDateField({
    super.key,
    required this.value,
    required this.onChanged,
    this.label,
    this.hint,
    this.helper,
    this.error,
    this.required = false,
    this.firstDate,
    this.lastDate,
    this.initialDate,
    this.valueText,
    this.onClear,
    this.onTap,
  });

  final DateTime? value;
  final ValueChanged<DateTime>? onChanged;
  final String? label;
  final String? hint;
  final String? helper;
  final String? error;
  final bool required;
  final DateTime? firstDate;
  final DateTime? lastDate;

  /// The day the picker opens on while there is no [value]; null = the device's today.
  final DateTime? initialDate;
  final String? valueText;
  final VoidCallback? onClear;

  /// Replaces the date-picker flow (UDateTimeField picks a time after the day).
  final VoidCallback? onTap;

  Future<void> _pick(BuildContext context) async {
    final now = DateTime.now();
    final first = DateUtils.dateOnly(firstDate ?? DateTime(now.year - 5));
    final last = DateUtils.dateOnly(lastDate ?? DateTime(now.year + 5));
    // Opens inside the range: confirming at once must not give a day the grid would refuse.
    final open = DateUtils.dateOnly(value ?? initialDate ?? now);
    final picked = await showUDatePicker(
      context: context,
      initialDate: open.isBefore(first)
          ? first
          : open.isAfter(last)
          ? last
          : open,
      firstDate: first,
      lastDate: last,
    );
    if (picked != null) onChanged?.call(picked);
  }

  @override
  Widget build(BuildContext context) => UPickerField(
    label: label,
    value: value == null ? null : (valueText ?? MaterialLocalizations.of(context).formatMediumDate(value!)),
    icon: AppIcons.calendar,
    hint: hint,
    helper: helper,
    error: error,
    required: required,
    onTap: onChanged == null ? null : (onTap ?? () => _pick(context)),
    onClear: onClear,
  );
}

/// [UDateField] with a time: tapping picks the day, then the time of day (cancelling the time
/// keeps the current time on the new day, as the assignment editor always did). The value reads
/// as date + time unless [valueText] overrides it.
class UDateTimeField extends StatelessWidget {
  const UDateTimeField({
    super.key,
    required this.value,
    required this.onChanged,
    this.label,
    this.hint,
    this.helper,
    this.error,
    this.required = false,
    this.firstDate,
    this.lastDate,
    this.valueText,
    this.onClear,
  });

  final DateTime? value;
  final ValueChanged<DateTime>? onChanged;
  final String? label;
  final String? hint;
  final String? helper;
  final String? error;
  final bool required;
  final DateTime? firstDate;
  final DateTime? lastDate;
  final String? valueText;
  final VoidCallback? onClear;

  Future<void> _pick(BuildContext context) async {
    final now = DateTime.now();
    final base = value ?? now;
    final date = await showUDatePicker(
      context: context,
      initialDate: base,
      firstDate: firstDate ?? DateTime(now.year - 5),
      lastDate: lastDate ?? DateTime(now.year + 5),
    );
    if (date == null || !context.mounted) return;
    final time = await showUTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(base));
    final t = time ?? TimeOfDay.fromDateTime(base);
    onChanged?.call(DateTime(date.year, date.month, date.day, t.hour, t.minute));
  }

  @override
  Widget build(BuildContext context) {
    final ml = MaterialLocalizations.of(context);
    final v = value;
    return UDateField(
      key: key,
      value: v,
      // The date-only trigger of UDateField is replaced by the date-then-time flow above.
      onChanged: onChanged,
      onTap: onChanged == null ? null : () => _pick(context),
      label: label,
      hint: hint,
      helper: helper,
      error: error,
      required: required,
      firstDate: firstDate,
      lastDate: lastDate,
      valueText:
          valueText ??
          (v == null ? null : '${ml.formatMediumDate(v)} ${ml.formatTimeOfDay(TimeOfDay.fromDateTime(v), alwaysUse24HourFormat: true)}'),
      onClear: onClear,
    );
  }
}
