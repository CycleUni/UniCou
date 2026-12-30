import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// A console that scrolls as one page: while its stop button ([stop]) has scrolled out at the top, [bar] stands under the page.
class StopWithinReach extends StatefulWidget {
  const StopWithinReach({super.key, required this.stop, required this.bar, required this.child});

  final GlobalKey stop;

  /// Null: nothing to stop.
  final WidgetBuilder? bar;

  /// The scroll view with the button in it.
  final Widget child;

  @override
  State<StopWithinReach> createState() => _StopWithinReachState();
}

class _StopWithinReachState extends State<StopWithinReach> {
  bool _gone = false;
  bool _asked = false;

  /// After the frame: what is above the button may have changed its height too.
  void _look() {
    if (_asked) return;
    _asked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _asked = false;
      if (!mounted) return;
      final button = widget.stop.currentContext?.findRenderObject();
      final page = context.findRenderObject();
      // Only out at the top: the bar takes its room at the bottom, so showing it cannot bring the button back or push it out.
      final gone =
          button is RenderBox &&
          button.hasSize &&
          page is RenderBox &&
          button.localToGlobal(Offset(0, button.size.height / 2), ancestor: page).dy < 0;
      if (gone != _gone) setState(() => _gone = gone);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bar = _gone ? widget.bar : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (n) {
              if (n.depth == 0) _look();
              return false;
            },
            child: NotificationListener<ScrollUpdateNotification>(
              onNotification: (n) {
                if (n.depth == 0) _look();
                return false;
              },
              child: MediaQuery.removePadding(context: context, removeBottom: bar != null, child: widget.child),
            ),
          ),
        ),
        ?bar?.call(context),
      ],
    );
  }
}

/// One line: how many answered, and stop.
class StopBar extends StatelessWidget {
  const StopBar({super.key, required this.count, required this.onStop});
  final String count;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return UKeepClear(
      child: DecoratedBox(
        key: const ValueKey('live-stop-bar'),
        decoration: BoxDecoration(
          color: c.paper,
          border: Border(
            top: BorderSide(color: c.line, width: context.ui.lineWidth),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(child: Text(count, style: Theme.of(context).textTheme.titleMedium)),
                const SizedBox(width: 12),
                UButton.danger(
                  key: const ValueKey('live-stop-again'),
                  onPressed: onStop,
                  icon: AppIcons.square,
                  label: Text(AppLocalizations.of(context).liveStop),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
