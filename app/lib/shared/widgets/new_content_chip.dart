import 'package:material_ui/material_ui.dart';

import '../ui/ui.dart';

/// "有新公告，點此顯示": what a list shows instead of reordering itself under the reader's finger when something new arrives over the
/// socket. A live region, so a screen reader says it once when it appears.
class NewContentChip extends StatelessWidget {
  const NewContentChip({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      container: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: UButton.quiet(key: const ValueKey('new-content-chip'), onPressed: onTap, label: Text(label)),
        ),
      ),
    );
  }
}
