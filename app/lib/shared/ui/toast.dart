import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/tokens.dart';
import 'tappable.dart';

/// A short note at the bottom of the screen (the snack bar of this app): ink ground, paper text, one optional
/// action. A new toast replaces the one showing. It stays [duration], or until the action is tapped.
void showToast(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 4),
  Key? key,
}) => UToaster.of(context).show(message, actionLabel: actionLabel, onAction: onAction, duration: duration, key: key);

/// Shows toasts on one overlay. Take it before an `await` (like a messenger) and show after, without needing
/// the widget's context to still be mounted: `final toast = UToaster.of(context); await …; toast.show('…');`
class UToaster {
  const UToaster(this._overlay);

  /// The app's root overlay above [context]; a no-op toaster when there is none.
  factory UToaster.of(BuildContext context) => UToaster(Overlay.maybeOf(context, rootOverlay: true));

  final OverlayState? _overlay;

  void show(String message, {String? actionLabel, VoidCallback? onAction, Duration duration = const Duration(seconds: 4), Key? key}) {
    final overlay = _overlay;
    if (overlay == null || !overlay.mounted) return;
    hideToast();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => UToast(
        key: key,
        message: message,
        actionLabel: actionLabel,
        onAction: onAction,
        duration: duration,
        onDone: () {
          if (identical(_current, entry)) _current = null;
          if (entry.mounted) entry.remove();
        },
      ),
    );
    _current = entry;
    overlay.insert(entry);
    SemanticsService.sendAnnouncement(View.of(overlay.context), message, Directionality.of(overlay.context)).ignore();
  }
}

/// Removes the toast on screen, if any.
void hideToast() {
  if (_current?.mounted ?? false) _current!.remove();
  _current = null;
}

OverlayEntry? _current;

/// The toast on screen (shown with [showToast]); public so tests can look for any toast by type.
class UToast extends StatefulWidget {
  const UToast({super.key, required this.message, required this.duration, required this.onDone, this.actionLabel, this.onAction});

  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Duration duration;
  final VoidCallback onDone;

  @override
  State<UToast> createState() => _UToastState();
}

class _UToastState extends State<UToast> with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(vsync: this, duration: const Duration(milliseconds: 180));
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.duration, _close);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _in.value = 1;
    } else if (_in.value == 0) {
      _in.forward().ignore();
    }
  }

  Future<void> _close() async {
    _timer?.cancel();
    if (!mounted) return;
    if (!MediaQuery.disableAnimationsOf(context)) await _in.reverse().orCancel.catchError((_) {});
    widget.onDone();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final p = c.palette;
    final text = Theme.of(context).textTheme;
    final mq = MediaQuery.of(context);
    // Clear of the phone navigation bar and the home indicator.
    final bottom = mq.viewInsets.bottom > 0 ? mq.viewInsets.bottom + 12 : mq.padding.bottom + 72;
    return Positioned(
      left: 16,
      right: 16,
      bottom: bottom,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Center(
          child: FadeTransition(
            opacity: _in,
            child: SlideTransition(
              position: Tween<Offset>(begin: const Offset(0, 0.3), end: Offset.zero).animate(_in),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Semantics(
                  liveRegion: true,
                  container: true,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: p.inverse,
                      borderRadius: BorderRadius.circular(AppRadius.button),
                      border: p.inverse == p.card ? Border.all(color: p.lineStrong) : null,
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(16, 4, widget.actionLabel == null ? 16 : 4, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Text(widget.message, style: text.bodyMedium!.copyWith(color: p.onInverse)),
                            ),
                          ),
                          if (widget.actionLabel != null)
                            UTappable(
                              onTap: () {
                                widget.onAction?.call();
                                _close().ignore();
                              },
                              builder: (_, s) => Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                                child: Text(
                                  widget.actionLabel!,
                                  style: text.labelLarge!.copyWith(
                                    color: p.onInverse,
                                    decoration: s.contains(WidgetState.hovered) ? TextDecoration.underline : null,
                                    decorationColor: p.onInverse,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
