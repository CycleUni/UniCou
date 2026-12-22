import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/projector/projector_shell.dart';
import '../../shared/ui/ui.dart';

/// Pin to the wall: the pinned groups' representative answers full screen, each with how many said something like it.
/// Opened on the device that projects (the teacher's grouping is not sent anywhere). Never a name.
Future<void> showClusterWall(
  BuildContext context, {
  required String courseId,
  required String title,
  required List<({String text, int count})> entries,
}) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute<void>(
    builder: (_) => ClusterWall(courseId: courseId, title: title, entries: entries),
  ),
);

class ClusterWall extends StatefulWidget {
  const ClusterWall({super.key, required this.courseId, required this.title, required this.entries});
  final String courseId;
  final String title;
  final List<({String text, int count})> entries;

  @override
  State<ClusterWall> createState() => _ClusterWallState();
}

class _ClusterWallState extends State<ClusterWall> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ProjectorMode(
    child: Builder(
      builder: (context) {
        final l10n = AppLocalizations.of(context);
        final theme = Theme.of(context);
        return ProjectorShell(
          courseId: widget.courseId,
          title: widget.title,
          pager: _scroll,
          child: ListView(
            controller: _scroll,
            children: [
              for (var i = 0; i < widget.entries.length; i++)
                UCard(
                  key: ValueKey('cluster-wall-$i'),
                  margin: const EdgeInsets.only(bottom: 16),
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.entries[i].text, style: theme.textTheme.headlineMedium),
                      const SizedBox(height: 8),
                      Text(l10n.clusterCount(widget.entries[i].count), style: theme.textTheme.titleMedium),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}
