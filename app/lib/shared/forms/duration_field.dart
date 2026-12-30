import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// Longest time limit the server accepts (POLICY.LIVE_DURATION_MAX, 3 h).
const maxDurationSec = 3 * 3600;

/// Units of a [DurationField]; [none] is "no limit".
enum DurationUnit {
  none(0),
  seconds(1),
  minutes(60),
  hours(3600);

  const DurationUnit(this.factor);
  final int factor;
}

/// A time limit as a number plus a unit (no limit / seconds / minutes / hours): type the number, or
/// step it with the arrows beside it or the ↑ / ↓ keys. Reports seconds (null = no limit) only while the input is valid;
/// leaving the field puts back the last valid number.
///
/// Keys: `$id-value` (the number), `$id-unit`, `$id-up`, `$id-down`.
class DurationField extends StatefulWidget {
  const DurationField({
    super.key,
    required this.id,
    required this.label,
    required this.valueSec,
    required this.onChanged,
    this.enabled = true,
    this.errorText,
    this.maxSec = maxDurationSec,
  });

  final String id;
  final String label;
  final int? valueSec;
  final ValueChanged<int?>? onChanged;
  final bool enabled;

  /// A server-side error for the field.
  final String? errorText;
  final int maxSec;

  @override
  State<DurationField> createState() => _DurationFieldState();
}

class _DurationFieldState extends State<DurationField> {
  late DurationUnit _unit;
  late int _n;
  late final TextEditingController _text;
  final _focus = FocusNode();
  String? _localError;

  @override
  void initState() {
    super.initState();
    _fromSeconds(widget.valueSec);
    _text = TextEditingController(text: '$_n');
    _focus.addListener(() {
      if (!_focus.hasFocus) _restore();
    });
  }

  @override
  void didUpdateWidget(DurationField old) {
    super.didUpdateWidget(old);
    // Follow an outside change (e.g. the activity loaded), not our own reports.
    if (widget.valueSec != old.valueSec && widget.valueSec != _seconds) {
      _fromSeconds(widget.valueSec);
      _text.text = '$_n';
      _localError = null;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _fromSeconds(int? sec) {
    if (sec == null) {
      _unit = DurationUnit.none;
      _n = 1;
    } else if (sec % 3600 == 0) {
      _unit = DurationUnit.hours;
      _n = sec ~/ 3600;
    } else if (sec % 60 == 0) {
      _unit = DurationUnit.minutes;
      _n = sec ~/ 60;
    } else {
      _unit = DurationUnit.seconds;
      _n = sec;
    }
  }

  int? get _seconds => _unit == DurationUnit.none ? null : _n * _unit.factor;

  int get _maxN => widget.maxSec ~/ _unit.factor;

  void _report() => widget.onChanged?.call(_seconds);

  void _setN(int n) {
    setState(() {
      _n = n.clamp(1, _maxN);
      _text.text = '$_n';
      _text.selection = TextSelection.collapsed(offset: _text.text.length);
      _localError = null;
    });
    _report();
  }

  void _typed(String v) {
    final n = int.tryParse(v);
    final l10n = AppLocalizations.of(context);
    setState(() {
      if (n == null || n < 1) {
        _localError = l10n.actDurationInvalid;
      } else if (n > _maxN) {
        _localError = l10n.actDurationTooLong;
      } else {
        _localError = null;
        _n = n;
      }
    });
    if (_localError == null) _report();
  }

  void _restore() {
    if (_localError == null && _text.text == '$_n') return;
    setState(() {
      _text.text = '$_n';
      _localError = null;
    });
  }

  void _setUnit(DurationUnit u) {
    setState(() {
      // Coming from "no limit": a sensible start for the unit.
      if (_unit == DurationUnit.none) _n = u == DurationUnit.seconds ? 30 : 1;
      _unit = u;
      if (u != DurationUnit.none) _n = _n.clamp(1, _maxN);
      _text.text = '$_n';
      _localError = null;
    });
    _report();
  }

  String _unitLabel(AppLocalizations l10n, DurationUnit u) => switch (u) {
    DurationUnit.none => l10n.actNoLimit,
    DurationUnit.seconds => l10n.actUnitSeconds,
    DurationUnit.minutes => l10n.actUnitMinutes,
    DurationUnit.hours => l10n.actUnitHours,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final limited = _unit != DurationUnit.none;
    final editable = widget.enabled && widget.onChanged != null;
    final canEditNumber = editable && limited;
    final error = _localError ?? widget.errorText;
    // Keyed by the unit so an outside change (didUpdateWidget) shows in the menu too.
    final unit = KeyedSubtree(
      key: ValueKey(_unit),
      child: USelect<DurationUnit>(
        key: ValueKey('${widget.id}-unit'),
        value: _unit,
        label: limited ? null : widget.label,
        error: limited ? null : widget.errorText,
        options: [for (final u in DurationUnit.values) USelectOption(u, _unitLabel(l10n, u))],
        onChanged: editable ? _setUnit : null,
      ),
    );
    if (!limited) return KeyedSubtree(key: ValueKey(widget.id), child: unit);
    return Row(
      key: ValueKey(widget.id),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowUp): () => _setN(_n + 1),
              const SingleActivator(LogicalKeyboardKey.arrowDown): () => _setN(_n - 1),
            },
            child: UTextField(
              key: ValueKey('${widget.id}-value'),
              controller: _text,
              focusNode: _focus,
              enabled: canEditNumber,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
              onChanged: _typed,
              label: widget.label,
              error: error,
              // The steppers sit side by side so each is a full touch target (D44): stacked
              // half-height arrows were 32x20. The number is short, so the field can spare the width.
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Step(
                    key: ValueKey('${widget.id}-down'),
                    icon: AppIcons.chevronDown,
                    tooltip: l10n.actDurationLess,
                    onPressed: canEditNumber && _n > 1 ? () => _setN(_n - 1) : null,
                  ),
                  _Step(
                    key: ValueKey('${widget.id}-up'),
                    icon: AppIcons.chevronUp,
                    tooltip: l10n.actDurationMore,
                    onPressed: canEditNumber && _n < _maxN ? () => _setN(_n + 1) : null,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        // Its box beside that of the number.
        SizedBox(
          width: 120,
          child: UFieldLabelRoom(label: widget.label, child: unit),
        ),
      ],
    );
  }
}

/// One arrow button of the stepper: a full touch target (48, or 56 in projector mode), with the
/// shared hover / pressed / focus states (D43, D44).
class _Step extends StatelessWidget {
  const _Step({super.key, required this.icon, required this.tooltip, required this.onPressed});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return SizedBox.square(
      dimension: context.ui.minTarget,
      child: UTappable(
        onTap: onPressed,
        tooltip: tooltip,
        builder: (context, s) {
          final pressed = s.contains(WidgetState.pressed);
          final active = pressed || s.contains(WidgetState.hovered) || s.contains(WidgetState.focused);
          final face = DecoratedBox(
            decoration: BoxDecoration(
              color: pressed ? uPressedGround(c.accentSoft, c.ink) : (active ? c.accentSoft : Colors.transparent),
              borderRadius: BorderRadius.circular(AppRadius.button),
            ),
            child: Center(
              child: Icon(icon, size: AppIconSize.md, color: s.contains(WidgetState.disabled) ? c.muted : c.inkSoft),
            ),
          );
          return s.contains(WidgetState.focused) ? UFocusRing(child: face) : face;
        },
      ),
    );
  }
}
