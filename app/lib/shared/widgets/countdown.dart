import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/typography.dart';

/// A one-time spoken notice when the time left first drops to [at] (a screen reader says [message]).
class CountdownAnnouncement {
  const CountdownAnnouncement(this.at, this.message);
  final Duration at;
  final String message;
}

/// mm:ss until [endsAt] (server ms), using the live clock offset (C-SYS-03). Shows 00:00 when past.
///
/// Urgency is never color alone: within [urgentWithin] the digits take [urgentColor] and an icon plus
/// [urgentLabel] appear beside them. A screen reader reads [semanticsLabel] (for example
/// "4 minutes 30 seconds remaining") instead of the digits, and hears each of [announcements] once as
/// the time passes it; the time left is not read every second. Digits are tabular so the figure does
/// not jitter as it counts down.
class Countdown extends StatefulWidget {
  const Countdown({
    super.key,
    required this.endsAt,
    required this.offsetMs,
    this.style,
    this.onDone,
    this.urgentWithin,
    this.urgentColor,
    this.urgentLabel,
    this.semanticsLabel,
    this.announcements = const [],
    this.compact = false,
  });

  /// [short] instead of mm:ss.
  final bool compact;

  final int endsAt;
  final int offsetMs;
  final TextStyle? style;
  final VoidCallback? onDone;

  /// Within this much of the end the digits take [urgentColor] (brick: "what is happening now").
  final Duration? urgentWithin;
  final Color? urgentColor;

  /// Shown with a warning icon beside the digits while urgent (color alone is not a signal).
  final String? urgentLabel;

  /// What a screen reader reads for the time left, from whole minutes and the seconds past them.
  final String Function(int minutes, int seconds)? semanticsLabel;

  /// Spoken once each, when the time left first reaches the given amount (not for a limit already passed on open).
  final List<CountdownAnnouncement> announcements;

  static String format(int ms) {
    final s = (ms / 1000).ceil().clamp(0, 359999);
    final m = s ~/ 60;
    return '${m.toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  /// As said in a sentence or a small corner: 2:38.
  static String short(int ms) {
    final t = format(ms);
    return t.startsWith('0') ? t.substring(1) : t;
  }

  @override
  State<Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<Countdown> {
  Timer? _timer;
  bool _done = false;
  final Set<int> _spoken = {};

  int get _left => widget.endsAt - (DateTime.now().millisecondsSinceEpoch + widget.offsetMs);

  @override
  void initState() {
    super.initState();
    // Opened with less time than a notice's limit: that notice is already stale, never spoken.
    final left = _left;
    for (var i = 0; i < widget.announcements.length; i++) {
      if (left <= widget.announcements[i].at.inMilliseconds) _spoken.add(i);
    }
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      _announce();
      if (!_done && _left <= 0) {
        _done = true;
        widget.onDone?.call();
      }
    });
  }

  void _announce() {
    final left = _left;
    for (var i = 0; i < widget.announcements.length; i++) {
      final a = widget.announcements[i];
      if (_spoken.contains(i) || left > a.at.inMilliseconds || left <= 0) continue;
      _spoken.add(i);
      SemanticsService.sendAnnouncement(View.of(context), a.message, Directionality.of(context)).ignore();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = _left;
    final within = widget.urgentWithin;
    final urgent = within != null && widget.urgentColor != null && left > 0 && left <= within.inMilliseconds;
    final base = (widget.style ?? const TextStyle()).numerals;
    final style = base.copyWith(
      fontFeatures: [...?base.fontFeatures, const FontFeature.tabularFigures()],
      color: urgent || (within != null && widget.urgentColor != null && left <= 0) ? widget.urgentColor : base.color,
    );
    final digits = Text(widget.compact ? Countdown.short(left) : Countdown.format(left), key: const ValueKey('countdown'), style: style);
    final label = widget.semanticsLabel;
    final secs = (left / 1000).ceil().clamp(0, 359999);
    // A ticking clock is chrome, not content: never selectable, never I-beam.
    final timeText = SelectionContainer.disabled(
      child: label == null ? digits : Semantics(label: label(secs ~/ 60, secs % 60), excludeSemantics: true, child: digits),
    );
    if (within == null || widget.urgentColor == null) return timeText;
    // Icon + words next to the digits: the last minutes are told apart without color. Their places are
    // reserved from the start (Visibility keeps the size while hidden), so the icon and label appearing in
    // the last minutes do not push the digits or anything beside them.
    final warn = widget.urgentLabel;
    Widget reserved(Widget child) =>
        Visibility(visible: urgent, maintainSize: true, maintainAnimation: true, maintainState: true, child: child);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        reserved(
          ExcludeSemantics(
            child: Icon(
              AppIcons.circleAlert,
              key: const ValueKey('countdown-urgent-icon'),
              size: style.fontSize,
              color: widget.urgentColor,
            ),
          ),
        ),
        const SizedBox(width: 4),
        timeText,
        if (warn != null) ...[
          const SizedBox(width: 8),
          Flexible(
            child: reserved(
              SelectionContainer.disabled(
                child: Text(
                  warn,
                  key: const ValueKey('countdown-urgent-label'),
                  overflow: TextOverflow.ellipsis,
                  style: style.copyWith(fontSize: (style.fontSize ?? 16) * 0.6),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
