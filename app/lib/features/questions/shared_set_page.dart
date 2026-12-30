import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/interceptors/idempotency.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/math/math_text.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/activity_labels.dart';
import '../activities/media_image.dart';
import '../safety/safety_repository.dart';
import '../safety/safety_widgets.dart';
import 'question_set_models.dart';
import 'question_sets_repository.dart';

bool _isGone(Object e) => e is AppError && e.code == 'qset.errShareNotFound';

/// `/shared-questions?key=…` (SDD §22.82): the questions behind a share link, without the answers, and saving a copy.
/// The owner's own link leads to the set itself.
class SharedSetPage extends ConsumerStatefulWidget {
  const SharedSetPage({super.key, required this.token});
  final String token;

  @override
  ConsumerState<SharedSetPage> createState() => _SharedSetPageState();
}

class _SharedSetPageState extends ConsumerState<SharedSetPage> {
  /// One visit saves one copy, however often a failed save is sent again.
  final _key = CreateKey();
  bool _saving = false;

  void _back() => context.canPop() ? context.pop() : context.go(Routes.questionSets);

  Future<void> _save() async {
    if (_saving) return;
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    setState(() => _saving = true);
    try {
      final copy = await ref.read(questionSetsRepositoryProvider).saveShared(widget.token, idempotencyKey: _key.value);
      if (!mounted) return;
      if (ref.read(questionSetsProvider.exists)) ref.read(questionSetsProvider.notifier).put(copy);
      toast.showSuccess(l10n.sharedSetSaved);
      context.go(Routes.questionSet(copy.id));
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      // Turned off meanwhile: the page says so.
      if (_isGone(e)) return ref.invalidate(sharedSetProvider(widget.token));
      toast.showError(l10n, e);
    }
  }

  Future<void> _block(SharedSet s) async {
    if (await blockWithConfirm(context, ref, userId: s.ownerId, name: s.ownerName) && mounted) {
      ref.invalidate(sharedSetProvider(widget.token));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    ref.listen(sharedSetProvider(widget.token), (_, next) {
      final s = next.value;
      if (s != null && s.mine) context.go(Routes.questionSet(s.id));
    });
    final shared = ref.watch(sharedSetProvider(widget.token));
    final s = shared.hasError ? null : shared.value;
    final other = s == null || s.mine ? null : s;
    return UPage(
      leading: UBackButton(onPressed: _back),
      title: Text(l10n.sharedSetTitle),
      showTitle: false,
      actions: [
        // Report and block (SDD §22.63), as on a person's page.
        if (other != null)
          UMenuButton<VoidCallback>(
            key: const ValueKey('shared-set-menu'),
            tooltip: l10n.qsetMenu(other.title),
            onSelected: (action) => action(),
            items: [
              UMenuItem(
                key: const ValueKey('shared-set-report'),
                value: () => showReportDialog(context, kind: ReportKind.questionSet, targetId: other.id),
                icon: AppIcons.flag,
                label: l10n.safetyReportSet,
              ),
              UMenuItem(
                key: const ValueKey('shared-set-block'),
                value: () => _block(other),
                icon: AppIcons.ban,
                label: l10n.safetyBlock,
                destructive: true,
              ),
            ],
          ),
      ],
      onRefresh: () => ref.refresh(sharedSetProvider(widget.token).future),
      body: switch (shared) {
        AsyncValue(:final error?) when _isGone(error) => EmptyView(
          key: const ValueKey('shared-set-gone'),
          kind: EmptyKind.notFound,
          message: l10n.err_qset_errShareNotFound,
          hint: l10n.sharedSetGoneHint,
        ),
        AsyncValue(:final error?) => ErrorView(
          error: error,
          subject: l10n.sharedSetTitle,
          describe: ErrorCodeMapper.describe,
          onRetry: () => ref.invalidate(sharedSetProvider(widget.token)),
        ),
        _ when other != null => _body(l10n, other),
        _ => const ULoading(),
      },
    );
  }

  Widget _body(AppLocalizations l10n, SharedSet s) => ListView.builder(
    key: const ValueKey('shared-set-items'),
    padding: const EdgeInsets.all(16).clearOfBottom(context),
    itemCount: s.items.length + 1,
    itemBuilder: (context, i) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.only(bottom: 12),
          child: i == 0 ? _head(l10n, s) : _row(l10n, s, i - 1),
        ),
      ),
    ),
  );

  Widget _head(AppLocalizations l10n, SharedSet s) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodyMedium?.copyWith(color: context.appColors.muted);
    return UObjectCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(s.title, key: const ValueKey('shared-set-title'), style: text.titleLarge),
          ),
          const SizedBox(height: 4),
          Text('${l10n.sharedSetBy(s.ownerName)} · ${l10n.qsetCount(s.items.length)}', style: muted),
          const SizedBox(height: 12),
          Text(l10n.sharedSetHint),
          const SizedBox(height: 12),
          UButton(
            key: const ValueKey('shared-set-save'),
            busy: _saving,
            onPressed: _saving ? null : _save,
            label: Text(l10n.sharedSetSave),
          ),
        ],
      ),
    );
  }

  Widget _row(AppLocalizations l10n, SharedSet s, int index) {
    final item = s.items[index];
    final text = Theme.of(context).textTheme;
    return UObjectCard(
      key: ValueKey('shared-item-${item.id}'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MathText('${index + 1}. ${item.prompt}', style: text.titleSmall),
          if (item.mediaFileId case final f?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: MediaImage(fileId: f, shareToken: widget.token, label: l10n.actPromptImage),
            ),
          const SizedBox(height: 4),
          Text(
            [
              actTypeLabel(l10n, item.type),
              if (item.chapter case final c? when c.isNotEmpty) c,
              if (!s.answered.contains(item.id)) l10n.qsetNoKey,
            ].join(' · '),
            style: text.bodyMedium?.copyWith(color: context.appColors.muted),
          ),
          for (final (i, o) in item.options.indexed) ...[
            Padding(padding: const EdgeInsets.only(top: 6), child: MathText('${String.fromCharCode(65 + i)}. ${o.label}')),
            if (o.mediaFileId case final f?)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: MediaImage(fileId: f, shareToken: widget.token, height: 48, label: l10n.actOption(String.fromCharCode(65 + i))),
              ),
          ],
        ],
      ),
    );
  }
}
