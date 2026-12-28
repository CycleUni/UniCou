import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../attendance/attendance_labels.dart' show dateTime;
import 'safety_repository.dart';

String reportReasonLabel(AppLocalizations l10n, ReportReason r) => switch (r) {
  ReportReason.spam => l10n.safetyReasonSpam,
  ReportReason.harassment => l10n.safetyReasonHarassment,
  ReportReason.inappropriate => l10n.safetyReasonInappropriate,
  ReportReason.other => l10n.safetyReasonOther,
};

/// Asks why, then sends the report (SDD §22.63). Resolves to true once it is sent.
Future<bool> showReportDialog(BuildContext context, {required ReportKind kind, required String targetId, String? courseId}) async =>
    await showUDialog<bool>(
      context: context,
      builder: (_) => _ReportDialog(kind: kind, targetId: targetId, courseId: courseId),
    ) ??
    false;

class _ReportDialog extends ConsumerStatefulWidget {
  const _ReportDialog({required this.kind, required this.targetId, this.courseId});
  final ReportKind kind;
  final String targetId;
  final String? courseId;

  @override
  ConsumerState<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends ConsumerState<_ReportDialog> {
  final _note = TextEditingController();
  ReportReason? _reason;
  bool _sending = false;
  Object? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final reason = _reason;
    if (reason == null) return;
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref
          .read(safetyRepositoryProvider)
          .report(kind: widget.kind, targetId: widget.targetId, courseId: widget.courseId, reason: reason, note: _note.text);
      toast.show(l10n.safetyReportSent);
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return UDialog(
      title: Text(switch (widget.kind) {
        ReportKind.reply => l10n.safetyReportReply,
        ReportKind.question => l10n.safetyReportQuestion,
        ReportKind.user => l10n.safetyReportUser,
        ReportKind.questionSet => l10n.safetyReportSet,
      }),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(switch (widget.kind) {
            ReportKind.reply || ReportKind.question => l10n.safetyReportHint,
            // No course, so no teacher: only the platform sees these.
            ReportKind.user || ReportKind.questionSet => l10n.safetyReportUserHint,
          }, style: theme.textTheme.bodyMedium?.copyWith(color: context.appColors.muted)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final r in ReportReason.values)
                UChip(
                  key: ValueKey('report-reason-${r.name}'),
                  label: reportReasonLabel(l10n, r),
                  selected: _reason == r,
                  onSelected: _sending ? null : (_) => setState(() => _reason = r),
                ),
            ],
          ),
          const SizedBox(height: 12),
          UTextField(
            key: const ValueKey('report-note'),
            controller: _note,
            label: l10n.safetyReportNote,
            maxLength: reportNoteMax,
            minLines: 2,
            maxLines: 5,
          ),
          ErrorBanner(error: _error),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(false), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('report-send'),
          busy: _sending,
          onPressed: _reason == null || _sending ? null : _send,
          label: Text(l10n.safetyReportSend),
        ),
      ],
    );
  }
}

/// Confirms, then blocks [userId]. Resolves to true once blocked.
Future<bool> blockWithConfirm(BuildContext context, WidgetRef ref, {required String userId, required String name}) async {
  final l10n = AppLocalizations.of(context);
  final toast = UToaster.of(context);
  final repo = ref.read(safetyRepositoryProvider);
  final ok = await confirm(
    context,
    title: l10n.safetyBlock,
    message: l10n.safetyBlockConfirm(name),
    confirmLabel: l10n.safetyBlock,
    destructive: true,
  );
  if (!ok) return false;
  try {
    await repo.block(userId);
    toast.show(l10n.safetyBlocked(name));
    return true;
  } on Object catch (e) {
    if (context.mounted) toast.show(ErrorCodeMapper.describe(context, e));
    return false;
  }
}

/// Privacy → Blocked people: opens the list, with Unblock on each.
class BlockedUsersRow extends StatelessWidget {
  const BlockedUsersRow({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UObjectRow(
      key: const ValueKey('blocked-users'),
      leading: const Icon(AppIcons.ban),
      title: Text(l10n.safetyBlockedListTitle),
      subtitle: Text(l10n.safetyBlockedListHint),
      trailing: const Icon(AppIcons.chevronRight),
      onTap: () => showUDialog<void>(context: context, builder: (_) => const _BlockedUsersDialog()),
    );
  }
}

class _BlockedUsersDialog extends ConsumerStatefulWidget {
  const _BlockedUsersDialog();

  @override
  ConsumerState<_BlockedUsersDialog> createState() => _BlockedUsersDialogState();
}

class _BlockedUsersDialogState extends ConsumerState<_BlockedUsersDialog> {
  final _busy = <String>{};

  Future<void> _unblock(BlockedUser u) async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    setState(() => _busy.add(u.userId));
    try {
      await ref.read(safetyRepositoryProvider).unblock(u.userId);
      toast.show(l10n.safetyUnblocked(u.displayName));
      ref.invalidate(blockedUsersProvider);
    } on Object catch (e) {
      if (mounted) toast.show(ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _busy.remove(u.userId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      title: Text(l10n.safetyBlockedListTitle),
      contentPadding: const EdgeInsets.symmetric(vertical: 8),
      content: SizedBox(
        height: 360,
        child: AsyncView<List<BlockedUser>>(
          value: ref.watch(blockedUsersProvider),
          onRetry: () => ref.invalidate(blockedUsersProvider),
          describeError: ErrorCodeMapper.describe,
          isEmpty: (l) => l.isEmpty,
          empty: EmptyView(
            key: const ValueKey('blocked-empty'),
            icon: AppIcons.ban,
            kind: EmptyKind.ended,
            message: l10n.safetyBlockedEmpty,
          ),
          data: (list) => ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (var i = 0; i < list.length; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                UObjectRow(
                  key: ValueKey('blocked-${list[i].userId}'),
                  title: Text(list[i].displayName),
                  subtitle: list[i].username == null ? null : Text('@${list[i].username}'),
                  trailing: UButton.quiet(
                    key: ValueKey('unblock-${list[i].userId}'),
                    busy: _busy.contains(list[i].userId),
                    onPressed: _busy.contains(list[i].userId) ? null : () => _unblock(list[i]),
                    label: Text(l10n.safetyUnblock),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.close))],
    );
  }
}

/// Staff: the course's open reports. Read only when opened, so the tab costs no extra request.
class CourseReportsButton extends StatelessWidget {
  const CourseReportsButton({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UButton.secondary(
      key: const ValueKey('course-reports'),
      icon: AppIcons.flag,
      onPressed: () => showUDialog<void>(
        context: context,
        builder: (_) => _CourseReportsDialog(courseId: courseId),
      ),
      label: Text(l10n.safetyCourseReports),
    );
  }
}

class _CourseReportsDialog extends ConsumerStatefulWidget {
  const _CourseReportsDialog({required this.courseId});
  final String courseId;

  @override
  ConsumerState<_CourseReportsDialog> createState() => _CourseReportsDialogState();
}

class _CourseReportsDialogState extends ConsumerState<_CourseReportsDialog> {
  final _busy = <String>{};

  Future<void> _resolve(ContentReport r) async {
    final toast = UToaster.of(context);
    setState(() => _busy.add(r.id));
    try {
      await ref.read(safetyRepositoryProvider).resolve(widget.courseId, r.id);
      ref.invalidate(courseReportsProvider(widget.courseId));
    } on Object catch (e) {
      if (mounted) toast.show(ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _busy.remove(r.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final cid = widget.courseId;
    return UDialog(
      title: Text(l10n.safetyCourseReportsTitle),
      contentPadding: const EdgeInsets.symmetric(vertical: 8),
      content: SizedBox(
        height: 420,
        child: AsyncView<List<ContentReport>>(
          value: ref.watch(courseReportsProvider(cid)),
          onRetry: () => ref.invalidate(courseReportsProvider(cid)),
          describeError: ErrorCodeMapper.describe,
          isEmpty: (l) => l.isEmpty,
          empty: EmptyView(
            key: const ValueKey('reports-empty'),
            icon: AppIcons.flag,
            kind: EmptyKind.ended,
            message: l10n.safetyCourseReportsEmpty,
          ),
          data: (list) => ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (final r in list)
                UObjectCard(
                  key: ValueKey('report-${r.id}'),
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        [
                          switch (r.kind) {
                            ReportKind.reply => l10n.safetyReportOfReply,
                            ReportKind.question => l10n.safetyReportOfQuestion,
                            ReportKind.user => l10n.safetyReportOfUser,
                            ReportKind.questionSet => l10n.sharedSetTitle,
                          },
                          reportReasonLabel(l10n, r.reason),
                          dateTime(r.createdAt),
                        ].join(' · '),
                        style: theme.textTheme.labelMedium?.copyWith(color: c.muted),
                      ),
                      if (r.kind == ReportKind.reply) ...[
                        const SizedBox(height: 4),
                        if (r.authorName != null) Text(r.authorName!, style: theme.textTheme.titleSmall),
                        Text(r.removed ? l10n.safetyReplyRemoved : (r.body ?? ''), maxLines: 4, overflow: TextOverflow.ellipsis),
                      ],
                      if (r.note != null && r.note!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(l10n.quoted(r.note!), style: theme.textTheme.bodyMedium),
                      ],
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [
                          if (r.kind == ReportKind.reply && r.topicId != null && !r.removed)
                            UButton.quiet(
                              key: ValueKey('report-open-${r.id}'),
                              onPressed: () {
                                Navigator.of(context).pop();
                                context.push<void>('/courses/$cid/discussions/${r.topicId}');
                              },
                              label: Text(l10n.safetyOpenTopic),
                            ),
                          UButton.quiet(
                            key: ValueKey('report-resolve-${r.id}'),
                            busy: _busy.contains(r.id),
                            onPressed: _busy.contains(r.id) ? null : () => _resolve(r),
                            label: Text(l10n.safetyResolve),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.close))],
    );
  }
}
