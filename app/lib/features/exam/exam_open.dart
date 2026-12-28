import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../activities/activities_repository.dart';
import '../activities/activity_models.dart';
import '../courses/courses_repository.dart' show courseZoneProvider;
import 'exam_editor_fields.dart';

/// Whether [a] is an exam whose time counts from the start and whose class end is over at [nowMs]: to open it, the
/// teacher says what holds instead.
bool examClassEndPassed(Activity a, int nowMs) {
  final exam = a.exam;
  if (!a.isExam || exam == null || !exam.isPersonal) return false;
  final end = a.status == 'closed' ? (a.endsAt ?? exam.latestEndAt) : exam.latestEndAt;
  return end != null && end <= nowMs;
}

/// Opens or reopens [activity]. If its latest end is over, here or by the server's clock, the teacher gives a new one or
/// none first. Null when they cancelled.
Future<Map<String, dynamic>?> openActivityAsking(BuildContext context, WidgetRef ref, Activity activity) async {
  final repo = ref.read(activitiesRepositoryProvider);
  final reopen = activity.status == 'closed';
  var ask = examClassEndPassed(activity, DateTime.now().millisecondsSinceEpoch);
  int? Function()? latestEndAt;
  while (true) {
    if (ask) {
      final given = await showUDialog<({int? end})>(
        context: context,
        builder: (context) => _ClassEndDialog(courseId: activity.courseId, reopen: reopen),
      );
      if (given == null) return null;
      latestEndAt = () => given.end;
    }
    try {
      return await repo.open(activity.id, latestEndAt: latestEndAt);
    } on AppError catch (e) {
      if (!e.fields.containsKey('latest_end_at') || !context.mounted) rethrow;
      ask = true;
    }
  }
}

class _ClassEndDialog extends ConsumerStatefulWidget {
  const _ClassEndDialog({required this.courseId, required this.reopen});
  final String courseId;
  final bool reopen;

  @override
  ConsumerState<_ClassEndDialog> createState() => _ClassEndDialogState();
}

class _ClassEndDialogState extends ConsumerState<_ClassEndDialog> {
  int? _end;
  bool _past = false;

  void _open() {
    final end = _end;
    if (end != null && end <= DateTime.now().millisecondsSinceEpoch) return setState(() => _past = true);
    Navigator.of(context).pop((end: end));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zone = ref.watch(courseZoneProvider(widget.courseId));
    return UDialog(
      key: const ValueKey('exam-class-end-dialog'),
      title: Text(l10n.examTeachClassEndTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.examTeachClassEndBody),
            if (widget.reopen) ...[const SizedBox(height: 8), Text(l10n.examTeachReopenNote, key: const ValueKey('exam-reopen-note'))],
            const SizedBox(height: 16),
            ExamLatestEndField(
              value: _end,
              zone: zone,
              error: _past ? l10n.examSetLatestEndPast : null,
              onChanged: (v) => setState(() {
                _end = v;
                _past = false;
              }),
            ),
          ],
        ),
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(key: const ValueKey('exam-class-end-open'), onPressed: _open, label: Text(widget.reopen ? l10n.actReplay : l10n.actPlay)),
      ],
    );
  }
}
