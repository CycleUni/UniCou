import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paging/paged.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../ai_changes/ai_change_text.dart' show aiTargetLabel;
import '../attendance/attendance_labels.dart' show dateTime;
import 'deleted_repository.dart';
import 'deleted_undo.dart';

/// "Recently deleted" of a course (staff): the last 30 days, each with "restore".
class DeletedPage extends ConsumerStatefulWidget {
  const DeletedPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<DeletedPage> createState() => _DeletedPageState();
}

class _DeletedPageState extends ConsumerState<DeletedPage> {
  late final _paged = PagedController<DeletedItem>((cursor) => ref.read(deletedRepositoryProvider).list(widget.courseId, cursor: cursor))
    ..loadMore();

  /// The row being put back.
  String? _busy;

  @override
  void dispose() {
    _paged.dispose();
    super.dispose();
  }

  Future<void> _restore(DeletedItem item) async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    final kind = item.kind!;
    setState(() => _busy = item.id);
    try {
      await ref.read(deletedRepositoryProvider).restore(kind, item.id, parentId: item.parentId);
      refreshAfterRestore(container, widget.courseId, kind);
      toast.showSuccess(l10n.deletedRestored);
      if (mounted) _paged.removeWhere((x) => x.id == item.id);
    } on Object catch (e) {
      toast.showError(l10n, e);
      // Put back by someone else, or its 30 days are over: the list is not as shown.
      if (mounted && e is AppError && e.status == 404) await _paged.reload();
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Widget _row(BuildContext context, DeletedItem item) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final title = item.title.isEmpty ? aiTargetLabel(l10n, item.kind!.target) : item.title;
    final days = ((item.expiresAt - DateTime.now().millisecondsSinceEpoch) / Duration.millisecondsPerDay).ceil();
    final about = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: text.titleSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 4),
        Text(
          [
            item.kind == DeletedKind.reply ? l10n.deletedKindReply : aiTargetLabel(l10n, item.kind!.target),
            ?item.deletedBy,
            dateTime(item.deletedAt),
            l10n.deletedDaysLeft(days < 0 ? 0 : days),
          ].join(' · '),
          style: text.bodySmall!.copyWith(color: context.appColors.muted),
        ),
      ],
    );
    final restore = UButton.secondary(
      key: ValueKey('restore-${item.id}'),
      compact: true,
      busy: _busy == item.id,
      icon: AppIcons.rotateCcw,
      onPressed: _busy != null ? null : () => _restore(item),
      label: Text(l10n.deletedRestore, semanticsLabel: l10n.deletedRestoreItem(title)),
    );
    // Beside the name where both fit; below it on a small phone or in large text.
    final beside = MediaQuery.widthOf(context) >= MediaQuery.textScalerOf(context).scale(360);
    return Padding(
      key: ValueKey('deleted-row-${item.id}'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: beside
          ? Row(
              children: [
                Expanded(child: about),
                const SizedBox(width: 12),
                restore,
              ],
            )
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [about, const SizedBox(height: 4), restore]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UPage(
      title: Text(l10n.deletedTitle),
      body: PagedListView<DeletedItem>(
        key: const ValueKey('deleted-list'),
        controller: _paged,
        width: PageWidth.list,
        ruled: true,
        padding: const EdgeInsets.only(bottom: 24),
        itemBuilder: _row,
        empty: EmptyView(message: l10n.deletedEmpty),
      ),
    );
  }
}
