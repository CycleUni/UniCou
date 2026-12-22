import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/interceptors/idempotency.dart' show CreateKey;
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/error_view.dart';
import 'course_models.dart';
import 'courses_repository.dart';

/// M1-F05: chapter folders — add, rename, reorder, delete. Questions in a deleted folder keep existing
/// (the backend detaches them); the list order is `sort`, then creation time.
class FoldersPanel extends ConsumerStatefulWidget {
  const FoldersPanel({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<FoldersPanel> createState() => _FoldersPanelState();
}

class _FoldersPanelState extends ConsumerState<FoldersPanel> {
  bool _busy = false;
  Object? _error;

  /// D30: held by the panel; a manual retry reuses it, success rotates it.
  final _createKey = CreateKey();

  CoursesRepository get _repo => ref.read(coursesRepositoryProvider);

  Future<void> _run(Future<void> Function() action) async {
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      container.invalidate(foldersProvider(widget.courseId));
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askName(String title, {String initial = ''}) => showUDialog<String>(
    context: context,
    builder: (_) => _NameDialog(title: title, initial: initial),
  );

  /// Swap two neighbours by rewriting both sort keys to their positions (×10 leaves room for inserts).
  Future<void> _move(List<Folder> folders, int from, int to) => _run(() async {
    final reordered = [...folders];
    final f = reordered.removeAt(from);
    reordered.insert(to, f);
    for (var i = 0; i < reordered.length; i++) {
      if (reordered[i].sort != i * 10) await _repo.updateFolder(reordered[i].id, sort: i * 10);
    }
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final folders = ref.watch(foldersProvider(widget.courseId));
    return UCard(
      key: const ValueKey('folders-panel'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(l10n.foldersTitle, style: Theme.of(context).textTheme.titleMedium)),
              UButton.quiet(
                key: const ValueKey('add-folder'),
                icon: AppIcons.folderPlus,
                label: Text(l10n.folderAdd),
                onPressed: _busy
                    ? null
                    : () async {
                        final name = await _askName(l10n.folderAdd);
                        if (name == null || name.isEmpty) return;
                        final count = folders.value?.length ?? 0;
                        await _run(() async {
                          await _repo.createFolder(widget.courseId, name: name, sort: count * 10, idempotencyKey: _createKey.value);
                          _createKey.rotate();
                        });
                      },
              ),
            ],
          ),
          // Keep showing the previous list while a refresh after an edit is in flight.
          switch ((folders.value, folders.error)) {
            (final List<Folder> value, _) when value.isEmpty => Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(l10n.foldersEmpty, key: const ValueKey('folders-empty'), textAlign: TextAlign.center),
            ),
            (final List<Folder> value, _) => Column(
              children: [
                for (var i = 0; i < value.length; i++)
                  URow(
                    key: ValueKey('folder-${value[i].id}'),
                    padding: EdgeInsets.zero,
                    leading: const Icon(AppIcons.folder),
                    title: Text(value[i].name),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        UIconButton(
                          tooltip: l10n.moveUp,
                          icon: AppIcons.arrowUp,
                          onPressed: _busy || i == 0 ? null : () => _move(value, i, i - 1),
                        ),
                        UIconButton(
                          tooltip: l10n.moveDown,
                          icon: AppIcons.arrowDown,
                          onPressed: _busy || i == value.length - 1 ? null : () => _move(value, i, i + 1),
                        ),
                        UIconButton(
                          tooltip: l10n.rename,
                          icon: AppIcons.pencil,
                          onPressed: _busy
                              ? null
                              : () async {
                                  final name = await _askName(l10n.rename, initial: value[i].name);
                                  if (name == null || name.isEmpty || name == value[i].name) return;
                                  await _run(() => _repo.updateFolder(value[i].id, name: name));
                                },
                        ),
                        UIconButton(
                          tooltip: l10n.delete,
                          icon: AppIcons.trash2,
                          onPressed: _busy
                              ? null
                              : () async {
                                  if (!await confirm(
                                    context,
                                    title: l10n.folderDelete,
                                    message: l10n.folderDeleteConfirm(value[i].name),
                                    confirmLabel: l10n.delete,
                                    destructive: true,
                                  )) {
                                    return;
                                  }
                                  await _run(() => _repo.deleteFolder(value[i].id));
                                },
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            (_, final Object error) => ErrorView(
              error: error,
              describe: ErrorCodeMapper.describe,
              onRetry: () => ref.invalidate(foldersProvider(widget.courseId)),
            ),
            _ => const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: USpinner()),
            ),
          },
          ErrorBanner(error: _error),
        ],
      ),
    );
  }
}

/// Owns its controller so it is disposed only after the dialog's exit animation.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.initial});
  final String title;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      title: Text(widget.title),
      content: UTextField(
        key: const ValueKey('folder-name'),
        controller: _controller,
        autofocus: true,
        maxLength: 50,
        label: l10n.folderName,
        onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('folder-save'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          label: Text(l10n.save),
        ),
      ],
    );
  }
}
