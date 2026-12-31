import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../ai_changes/ai_changes_repository.dart' show aiUndoneProvider;
import '../ai_changes/ai_undo_refresh.dart';
import 'deleted_repository.dart';

/// What was put back is read again where it shows: the same as after an AI tool's change was taken back.
void refreshAfterRestore(ProviderContainer container, String courseId, DeletedKind kind) {
  container.read(aiUndoneProvider(courseId).notifier).tell(kind.target);
  refreshAfterAiUndo(container, courseId, kind.target);
}

/// The message after a deletion, with "undo" for as long as a message shows. Take it before the request: the page that
/// deleted is often gone by the time it answers.
class DeletedNotice {
  DeletedNotice.of(BuildContext context)
    : _toast = UToaster.of(context),
      _container = ProviderScope.containerOf(context, listen: false),
      _l10n = AppLocalizations.of(context);

  final UToaster _toast;
  final ProviderContainer _container;
  final AppLocalizations _l10n;

  /// [message] instead of the plain "Deleted"; [parentId] is the topic of a reply.
  void show(String courseId, DeletedKind kind, String id, {String? parentId, String? message}) => _toast.show(
    message ?? _l10n.deletedToast,
    // Each deletion has its own message: two alike must not count as one.
    key: ValueKey('deleted-$id'),
    actionLabel: _offered ? _l10n.deletedUndo : null,
    onAction: _offered ? () => unawaited(_undo(courseId, kind, id, parentId)) : null,
  );

  bool get _offered => _container.read(restoreOfferedProvider);

  Future<void> _undo(String courseId, DeletedKind kind, String id, String? parentId) async {
    try {
      await _container.read(deletedRepositoryProvider).restore(kind, id, parentId: parentId);
      refreshAfterRestore(_container, courseId, kind);
      _toast.showSuccess(_l10n.deletedRestored);
    } on Object catch (e) {
      _toast.showError(_l10n, e);
    }
  }
}
