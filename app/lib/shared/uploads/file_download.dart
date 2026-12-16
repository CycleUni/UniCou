import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/platform/file_saver.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';
import 'upload_policy.dart';
import 'upload_repository.dart';

/// Fetches a committed file through a download token (SDD §13.3) and hands it to the platform saver
/// (browser download on Web, save dialog on native). Errors and success show as a toast.
Future<bool> downloadFile(BuildContext context, WidgetRef ref, {required String fileId, required String name}) async {
  final l10n = AppLocalizations.of(context);
  final toast = UToaster.of(context);
  final save = ref.read(fileSaverProvider);
  try {
    final bytes = await ref.read(uploadRepositoryProvider).download(fileId);
    await save(name, bytes, contentTypeFromName(name));
    toast.show(l10n.uploadSaved(name));
    return true;
  } on Object catch (e) {
    if (context.mounted) toast.show(ErrorCodeMapper.describe(context, e));
    return false;
  }
}
