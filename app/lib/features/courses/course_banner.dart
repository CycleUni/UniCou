import 'package:material_ui/material_ui.dart';

import '../../shared/ui/ui.dart';

/// A full-width notice strip at the top of a course (archived, no students yet): icon, message and the
/// actions at the end, on a tinted ground with a rule underneath.
class CourseBanner extends StatelessWidget {
  const CourseBanner({
    super.key,
    required this.icon,
    required this.message,
    required this.background,
    required this.foreground,
    this.actions = const [],
  });

  final IconData icon;
  final Widget message;
  final Color background;
  final Color foreground;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        border: Border(
          bottom: BorderSide(color: c.line, width: context.ui.lineWidth),
        ),
      ),
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
          child: Row(
            children: [
              Icon(icon, color: foreground),
              const SizedBox(width: 16),
              Expanded(
                child: UTextAction(
                  text: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: DefaultTextStyle.merge(
                      style: TextStyle(color: foreground),
                      child: message,
                    ),
                  ),
                  action: Wrap(alignment: WrapAlignment.end, children: actions),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
