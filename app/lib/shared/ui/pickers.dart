import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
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
      title: Text(ml.formatFullDate(_picked)),
      maxWidth: 380,
      content: Column(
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
                    child: ExcludeSemantics(
                      child: Text(ml.narrowWeekdays[(firstDow + i) % 7], style: text.labelMedium!.copyWith(color: c.muted)),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          GridView.count(
            crossAxisCount: 7,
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
                        final active =
                            s.contains(WidgetState.hovered) || s.contains(WidgetState.pressed) || s.contains(WidgetState.focused);
                        return Center(
                          child: Container(
                            width: 38,
                            height: 38,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: on ? c.accent : (active ? c.accentSoft : Colors.transparent),
                              shape: BoxShape.circle,
                              border: !on && DateUtils.isSameDay(day, today) ? Border.all(color: c.accent) : null,
                            ),
                            child: Text('$d', style: text.bodyMedium!.copyWith(color: on ? c.onAccent : (ok ? c.ink : c.line))),
                          ),
                        );
                      },
                    );
                  },
                ),
            ],
          ),
        ],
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
      title: Text('${_two(_h)}:${_two(_m)}'),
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
