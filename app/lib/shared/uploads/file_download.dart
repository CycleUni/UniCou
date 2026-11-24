import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/platform/file_saver.dart';
import '../../l10n/gen/app_localizations.dart';
import 'upload_policy.dart';
import 'upload_repository.dart';

/// Fetches a committed file through a download token (SDD §13.3) and hands it to the platform saver
/// (browser download on Web, save dialog on native). Errors and success show as a snack bar.
Future<bool> downloadFile(BuildContext context, WidgetRef ref, {required String fileId, required String name}) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    final bytes = await ref.read(uploadRepositoryProvider).download(fileId);
    await ref.read(fileSaverProvider)(name, bytes, contentTypeFromName(name));
    messenger.showSnackBar(SnackBar(content: Text(l10n.uploadSaved(name))));
    return true;
  } on Object catch (e) {
    if (context.mounted) messenger.showSnackBar(SnackBar(content: Text(ErrorCodeMapper.describe(context, e))));
    return false;
  }
}
