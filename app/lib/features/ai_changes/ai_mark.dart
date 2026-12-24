import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../attendance/attendance_labels.dart' show dateTime;
import 'ai_changes_repository.dart';

/// [child] (a title) with a small "AI" tag after it while the thing [target] [id] of the course stands as an AI tool made or changed
/// it in the last 30 days; the child alone otherwise. It never asks the server: the course's frame has.
class AiMarked extends ConsumerWidget {
  const AiMarked({super.key, required this.courseId, required this.target, required this.id, required this.child});

  /// Null for the person's own things.
  final String? courseId;
  final String target;

  /// For a row inside another (an attendance record, a homework grade) `parent/person`.
  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = ref.watch(aiMarksProvider(courseId).select((m) => m['$target:$id']?.createdAt));
    if (at == null) return child;
    final label = AppLocalizations.of(context).aiMark(dateTime(at));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: child),
        const SizedBox(width: 6),
        UTooltip(
          message: label,
          child: Semantics(
            label: label,
            excludeSemantics: true,
            child: PaperTag('AI', key: ValueKey('ai-mark-$id'), variant: PaperTagVariant.muted, icon: AppIcons.sparkles),
          ),
        ),
      ],
    );
  }
}
