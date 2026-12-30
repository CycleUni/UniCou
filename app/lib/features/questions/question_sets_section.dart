import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/date_text.dart';
import '../../core/network/interceptors/idempotency.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/fill_scrollable.dart';
import 'question_set_models.dart';
import 'question_sets_repository.dart';
import 'set_clear_notice.dart';
import 'set_name_dialog.dart';

/// Another copy of the set was saved first (the server's rev moved on).
bool isSetConflict(Object e) => e is AppError && e.code == 'common.errConflict';

/// Asks, deletes and says so; true when the set is gone.
Future<bool> deleteQuestionSet(BuildContext context, WidgetRef ref, QuestionSetSummary s) async {
  final l10n = AppLocalizations.of(context);
  final toast = UToaster.of(context);
  final repo = ref.read(questionSetsRepositoryProvider);
  final list = ref.read(questionSetsProvider.exists) ? ref.read(questionSetsProvider.notifier) : null;
  final ok = await confirm(
    context,
    title: l10n.qsetDeleteTitle,
    message: l10n.qsetDeleteMessage(s.title),
    confirmLabel: l10n.delete,
    destructive: true,
  );
  if (!ok) return false;
  try {
    await repo.delete(s.id);
  } on Object catch (e) {
    toast.showError(l10n, e);
    return false;
  }
  list?.drop(s.id);
  toast.showSuccess(l10n.qsetDeleted);
  return true;
}

/// "My questions": the person's own sets, a new one from a file or by hand.
class QuestionSetsSection extends ConsumerWidget {
  const QuestionSetsSection({super.key});

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final router = GoRouter.of(context);
    final keys = <String, CreateKey>{};
    final made = await showSetNameDialog<QuestionSetSummary>(
      context,
      title: l10n.qsetNew,
      // A resend with the same name gets the first answer back; another name is another set.
      onSave: (name) => ref.read(questionSetsRepositoryProvider).create(name, idempotencyKey: (keys[name] ??= CreateKey()).value),
    );
    if (made == null || !context.mounted) return;
    ref.read(questionSetsProvider.notifier).put(made);
    router.go(Routes.questionSet(made.id));
  }

  Future<void> _rename(BuildContext context, WidgetRef ref, QuestionSetSummary s) async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final renamed = await showSetNameDialog<QuestionSetSummary?>(
      context,
      title: l10n.qsetRename,
      initial: s.title,
      onSave: (name) async {
        try {
          return (await ref.read(questionSetsRepositoryProvider).update(s.id, rev: s.rev, title: name)).meta;
        } on AppError catch (e) {
          if (!isSetConflict(e)) rethrow;
          ref.invalidate(questionSetsProvider);
          toast.show(l10n.qsetConflict);
          return null;
        }
      },
    );
    if (renamed != null && context.mounted) ref.read(questionSetsProvider.notifier).put(renamed);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final sets = ref.watch(questionSetsProvider);
    final student = ref.watch(authStateProvider.select((a) => a is SignedIn && a.role == GlobalRole.student));
    Widget actions(WrapAlignment alignment) => Wrap(
      alignment: alignment,
      spacing: 8,
      runSpacing: 8,
      children: [
        UButton(
          key: const ValueKey('qset-import'),
          onPressed: () => context.go(Routes.questionImport),
          icon: AppIcons.fileUp,
          label: Text(l10n.qsetImport),
        ),
        UButton.quiet(
          key: const ValueKey('qset-new'),
          onPressed: () => _create(context, ref),
          icon: AppIcons.plus,
          label: Text(l10n.qsetNew),
        ),
      ],
    );
    return URefresh(
      onRefresh: () => ref.refresh(questionSetsProvider.future).then<void>((_) {}, onError: (_) {}),
      child: switch (sets) {
        AsyncValue(:final value?) when value.isEmpty => FillScrollable(
          child: EmptyView(
            key: const ValueKey('qset-empty'),
            icon: AppIcons.fileQuestionMark,
            message: l10n.qsetEmpty,
            hint: student ? l10n.qsetEmptyHint : l10n.qsetEmptyHintTeacher,
            action: actions(WrapAlignment.center),
          ),
        ),
        // As wide as the review tab, from the same left edge.
        AsyncValue(:final value?) => PageInsets(
          width: PageWidth.columns,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32).clearOfBottom(context),
          builder: (context, padding) => ListView.builder(
            key: const ValueKey('qset-list'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: padding,
            itemCount: value.length + 1,
            itemBuilder: (context, i) => i == 0
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Align(alignment: AlignmentDirectional.centerStart, child: actions(WrapAlignment.start)),
                  )
                : _row(context, ref, l10n, value[i - 1], first: i == 1),
          ),
        ),
        AsyncValue(:final error?) => FillScrollable(
          child: ErrorView(error: error, describe: ErrorCodeMapper.describe, onRetry: () => ref.invalidate(questionSetsProvider)),
        ),
        _ => const ULoading(),
      },
    );
  }

  Widget _row(BuildContext context, WidgetRef ref, AppLocalizations l10n, QuestionSetSummary s, {required bool first}) => UListRow(
    key: ValueKey('qset-${s.id}'),
    first: first,
    title: Text(s.title),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${l10n.qsetCount(s.itemCount)} · ${l10n.qsetUpdated(dateText(l10n, taipeiTime(s.updatedAt)))}'),
        if (s.clearAt != null) SetClearNotice(clearAt: s.clearAt),
      ],
    ),
    // The notice is shown whole.
    threeLine: s.clearAt != null,
    onTap: () => context.go(Routes.questionSet(s.id)),
    trailing: UMenuButton<VoidCallback>(
      key: ValueKey('qset-menu-${s.id}'),
      tooltip: l10n.qsetMenu(s.title),
      onSelected: (action) => action(),
      items: [
        UMenuItem(key: const ValueKey('qset-rename'), value: () => _rename(context, ref, s), icon: AppIcons.pencil, label: l10n.rename),
        UMenuItem(
          key: const ValueKey('qset-delete'),
          value: () => deleteQuestionSet(context, ref, s),
          icon: AppIcons.trash2,
          label: l10n.delete,
          destructive: true,
        ),
      ],
    ),
  );
}
