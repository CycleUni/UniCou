import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/layout/theme.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/projector_scale.dart';
import '../ui/ui.dart';
import '../widgets/projector_chrome.dart';

/// The frame every projector page shares. It sits inside [ProjectorMode] (the dark projector theme, text sized from
/// the screen's short side, [projectorFontSize]) and adds safe margins, the top bar (close, title, connection badge, [trailing]), the [child]
/// body (or [empty] while there is nothing to show) and an optional [bottom] strip (progress, join code and QR).
///
/// [courseId] is optional: a page without a course (the join code) has no live connection to show.
class ProjectorShell extends StatelessWidget {
  const ProjectorShell({
    super.key,
    this.courseId,
    this.title,
    this.sync = const ProjectorSync(),
    this.trailing,
    required this.child,
    this.empty,
    this.bottom,
  });

  final String? courseId;
  final String? title;
  final ProjectorSync sync;
  final Widget? trailing;
  final Widget child;

  /// Shown instead of [child] while there is nothing to show.
  final Widget? empty;

  /// The strip under the body.
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final insets = projectorSafeInsets(MediaQuery.sizeOf(context));
    return UPage(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Padding(
          padding: insets,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ProjectorTopBar(courseId: courseId, title: title, sync: sync, trailing: trailing),
              Expanded(child: empty ?? child),
              if (bottom != null) Padding(padding: const EdgeInsets.only(top: 12), child: bottom),
            ],
          ),
        ),
      ),
    );
  }
}

/// A projector page with nothing to show yet: a large [text], an optional [hint] under it, centred. Never an
/// empty black screen.
class ProjectorEmpty extends StatelessWidget {
  const ProjectorEmpty({super.key, required this.text, this.hint, this.icon = AppIcons.hourglass});

  final String text;
  final String? hint;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = context.appColors;
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: c.muted),
            const SizedBox(height: 16),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            if (hint != null) ...[
              const SizedBox(height: 12),
              Text(
                hint!,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(color: c.muted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Content of a natural size (a column of rows) that scales down, all of it together, to fit [maxHeight] and the
/// width (it is laid out at least [minWidth] wide, so a narrow screen shrinks it instead of overflowing). It never
/// grows; only the room for it is the page's to give.
class ProjectorFit extends StatelessWidget {
  const ProjectorFit({super.key, required this.child, this.maxHeight = double.infinity, this.minWidth = 0});

  final Widget child;
  final double maxHeight;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.topStart,
          child: SizedBox(width: math.max(box.maxWidth, minWidth), child: child),
        ),
      ),
    );
  }
}
