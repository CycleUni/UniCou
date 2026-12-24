import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../attendance/attendance_labels.dart' show dateTime;
import '../periods/period_models.dart';
import 'ai_change.dart';
import 'ai_change_pages.dart';
import 'ai_change_text.dart';
import 'ai_changes_repository.dart';
import 'ai_undo_refresh.dart';

/// "Changed through an AI tool (MCP)": one line on top of the page where the changed things live, until it is closed. It opens the list
/// of changes ([_ChangesSheet]) with before and after, and taking each back. Nothing when there is nothing to tell, or no answer.
class AiChangesNotice extends ConsumerStatefulWidget {
  const AiChangesNotice({super.key, required this.courseId, required this.pages});

  /// Null for the person's own things.
  final String? courseId;

  /// Whose changes it tells about. Empty: none here, and nothing is asked.
  final Set<AiChangePage> pages;

  @override
  ConsumerState<AiChangesNotice> createState() => _AiChangesNoticeState();
}

class _AiChangesNoticeState extends ConsumerState<AiChangesNotice> {
  @override
  void initState() {
    super.initState();
    _ensure();
  }

  @override
  void didUpdateWidget(AiChangesNotice old) {
    super.didUpdateWidget(old);
    if (old.courseId != widget.courseId || old.pages.isEmpty) _ensure();
  }

  void _ensure() {
    if (widget.pages.isNotEmpty) unawaited(ref.read(aiChangesProvider(widget.courseId).notifier).ensure());
  }

  @override
  Widget build(BuildContext context) {
    final all = _shown(ref.watch(aiChangesProvider(widget.courseId)), widget.pages);
    final standing = [
      for (final c in all)
        if (!c.undone) c,
    ];
    if (standing.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final last = standing.first;
    final time = dateTime(last.createdAt);
    final meta = last.byId == _myId(ref) || last.byName.isEmpty
        ? l10n.aiNoticeMeta(standing.length, time)
        : l10n.aiNoticeMetaBy(standing.length, last.byName, time);
    // A window with little height keeps it for the page.
    final low = MediaQuery.sizeOf(context).height / MediaQuery.textScalerOf(context).scale(1) < 480;
    return Semantics(
      container: true,
      child: ColoredBox(
        key: const ValueKey('ai-notice'),
        color: c.infoContainer,
        child: Row(
          children: [
            Expanded(
              child: UTappable(
                key: const ValueKey('ai-notice-open'),
                tooltip: l10n.aiNoticeShow,
                semanticLabel: '${l10n.aiNoticeTitle}, $meta, ${l10n.aiNoticeShow}',
                excludeChildSemantics: true,
                onTap: () => showUSheet<void>(
                  context: context,
                  builder: (_) => _ChangesSheet(courseId: widget.courseId, pages: widget.pages),
                ),
                builder: (context, _) => ConstrainedBox(
                  constraints: BoxConstraints(minHeight: context.ui.minTarget),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
                    child: Row(
                      children: [
                        Icon(AppIcons.sparkles, size: AppIconSize.md, color: c.onInfoContainer),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                l10n.aiNoticeTitle,
                                maxLines: low ? 1 : 2,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodyMedium!.copyWith(color: c.onInfoContainer, fontWeight: FontWeight.w600),
                              ),
                              if (!low)
                                Text(
                                  meta,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.bodySmall!.copyWith(color: c.onInfoContainer),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(AppIcons.chevronDown, size: AppIconSize.md, color: c.onInfoContainer),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            UIconButton(
              key: const ValueKey('ai-notice-close'),
              tooltip: l10n.aiNoticeClose,
              icon: AppIcons.x,
              onPressed: () => _dismiss(context, ref, widget.courseId, all),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}

String? _myId(WidgetRef ref) => ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));

/// The changes of [pages] whose notice is still open, newest first.
List<AiChange> _shown(List<AiChange> all, Set<AiChangePage> pages) => [
  for (final c in all)
    if (!c.dismissed && pages.any((p) => p.shows(c.target))) c,
];

/// Asks, then closes the notice holding [shown] on every device. True when it is closed.
Future<bool> _dismiss(BuildContext context, WidgetRef ref, String? courseId, List<AiChange> shown) async {
  final l10n = AppLocalizations.of(context);
  final toast = UToaster.of(context);
  final notifier = ref.read(aiChangesProvider(courseId).notifier);
  final ok = await confirm(
    context,
    title: l10n.aiDismissTitle,
    message: l10n.aiDismissMessage(shown.where((c) => !c.undone).length),
    confirmLabel: l10n.aiNoticeClose,
  );
  if (!ok) return false;
  try {
    await notifier.dismiss(shown);
    return true;
  } on Object catch (e) {
    toast.showError(l10n, e);
    return false;
  }
}

/// Every change of the notice, each with what it did and a way back.
class _ChangesSheet extends ConsumerStatefulWidget {
  const _ChangesSheet({required this.courseId, required this.pages});
  final String? courseId;
  final Set<AiChangePage> pages;

  @override
  ConsumerState<_ChangesSheet> createState() => _ChangesSheetState();
}

class _ChangesSheetState extends ConsumerState<_ChangesSheet> {
  /// The change being taken back.
  String? _busy;

  /// The person's own period table; a course's may be another, so its period numbers are only counted.
  PeriodTable? get _periods => switch (ref.read(authStateProvider)) {
    final SignedIn me when widget.courseId == null => me.periods,
    _ => null,
  };

  Future<void> _undo(AiChange change) async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    final notifier = ref.read(aiChangesProvider(widget.courseId).notifier);
    final ok = await showUDialog<bool>(
      context: context,
      builder: (_) => _UndoDialog(change: change, periods: _periods),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = change.id);
    try {
      await notifier.undo(change);
      refreshAfterAiUndo(container, widget.courseId, change.target);
      toast.showSuccess(l10n.aiUndone);
    } on Object catch (e) {
      toast.showError(l10n, e, message: _undoError(l10n, e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// Why taking it back failed, when the server's request for it says so.
  static String? _undoError(AppLocalizations l10n, Object e) {
    if (e is! AppError || e.code != 'aiChanges.errUndoFailed') return null;
    final reason = e.extra['reason'];
    final why = reason is String ? ErrorCodeMapper.knownMessage(l10n, reason) : null;
    return why == null ? null : '${l10n.err_aiChanges_errUndoFailed}\n$why';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final shown = _shown(ref.watch(aiChangesProvider(widget.courseId)), widget.pages);
    final me = _myId(ref);
    return Column(
      key: const ValueKey('ai-changes-sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            children: [
              Semantics(header: true, child: Text(l10n.aiNoticeTitle, style: Theme.of(context).textTheme.titleLarge)),
              const SizedBox(height: 8),
              for (final (i, c) in shown.indexed) ...[
                if (i > 0) const RuleDivider(),
                _ChangeRow(
                  change: c,
                  mine: c.byId == me,
                  periods: _periods,
                  busy: _busy == c.id,
                  onUndo: _busy != null ? null : () => _undo(c),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 4,
            children: [
              UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.close)),
              if (shown.isNotEmpty)
                UButton.secondary(
                  key: const ValueKey('ai-changes-dismiss'),
                  onPressed: () async {
                    final nav = Navigator.of(context);
                    if (await _dismiss(context, ref, widget.courseId, shown) && mounted) nav.pop();
                  },
                  label: Text(l10n.aiNoticeClose),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ChangeRow extends StatelessWidget {
  const _ChangeRow({required this.change, required this.mine, required this.periods, required this.busy, required this.onUndo});
  final AiChange change;
  final bool mine;
  final PeriodTable? periods;
  final bool busy;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final text = Theme.of(context).textTheme;
    final quiet = text.bodySmall!.copyWith(color: c.muted);
    final ch = change;
    return Padding(
      key: ValueKey('ai-change-${ch.id}'),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(aiChangeName(l10n, ch), style: text.titleSmall),
              PaperTag(aiActionLabel(l10n, ch.action), variant: ch.action == 'delete' ? PaperTagVariant.brick : PaperTagVariant.normal),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            [aiTargetLabel(l10n, ch.target), dateTime(ch.createdAt), if (!mine && ch.byName.isNotEmpty) ch.byName].join(' · '),
            style: quiet,
          ),
          for (final line in aiChangeLines(l10n, ch, periods: periods))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(line, style: text.bodyMedium),
            ),
          const SizedBox(height: 4),
          if (ch.undone)
            Text(l10n.aiUndone, key: ValueKey('ai-undone-${ch.id}'), style: quiet)
          else if (!ch.canUndo)
            Text(l10n.aiCannotUndo, key: ValueKey('ai-cannot-undo-${ch.id}'), style: quiet)
          else
            UButton.secondary(
              key: ValueKey('ai-undo-${ch.id}'),
              compact: true,
              busy: busy,
              icon: AppIcons.rotateCcw,
              onPressed: onUndo,
              label: Text(l10n.aiUndo),
            ),
        ],
      ),
    );
  }
}

/// Says what goes back to what. True on the confirm button only.
class _UndoDialog extends StatelessWidget {
  const _UndoDialog({required this.change, required this.periods});
  final AiChange change;
  final PeriodTable? periods;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final name = aiChangeName(l10n, change);
    return UDialog(
      key: const ValueKey('ai-undo-dialog'),
      title: Text(l10n.aiUndoTitle),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch (change.action) {
            'create' => l10n.aiUndoCreate(name),
            'delete' => l10n.aiUndoDelete(name),
            _ => l10n.aiUndoEdit(name),
          }),
          for (final line in aiUndoLines(l10n, change, periods: periods))
            Padding(padding: const EdgeInsets.only(top: 6), child: Text(line)),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(false), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('ai-undo-ok'),
          variant: change.action == 'create' ? UButtonVariant.danger : UButtonVariant.primary,
          onPressed: () => Navigator.of(context).pop(true),
          label: Text(l10n.aiUndo),
        ),
      ],
    );
  }
}
