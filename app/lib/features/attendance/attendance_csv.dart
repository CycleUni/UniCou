import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/platform/file_saver.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'attendance_repository.dart';

/// T-ATT-07: downloads the course's attendance as CSV and says how it went, for the page of [context]. Never throws.
Future<void> saveAttendanceCsv(BuildContext context, WidgetRef ref, String courseId) async {
  final l10n = AppLocalizations.of(context);
  final toast = UToaster.of(context);
  final save = ref.read(fileSaverProvider);
  try {
    final bytes = await ref.read(attendanceRepositoryProvider).exportCsv(courseId);
    await save('attendance-$courseId.csv', bytes, 'text/csv');
    if (context.mounted) toast.show(l10n.exportSaved);
  } on Object catch (e) {
    if (context.mounted) toast.show(ErrorCodeMapper.describe(context, e));
  }
}
