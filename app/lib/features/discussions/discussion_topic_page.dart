import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../attendance/attendance_labels.dart' show dateTime;
import '../courses/course_models.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider, courseProvider;
import '../deleted/deleted_repository.dart' show DeletedKind;
import '../deleted/deleted_undo.dart';
import '../safety/safety_repository.dart';
import '../safety/safety_widgets.dart';
import 'discussion_models.dart';
import 'discussion_widgets.dart';
import 'discussions_repository.dart';
import 'topic_form_dialog.dart';

enum _TopicAction { edit, toggleReplies, delete }

/// `/courses/{cid}/discussions/{did}`: the topic, its replies oldest first, and the comment box at the bottom (S-FBK-03).
/// Staff edit, close or reopen replies, and delete the topic from the head menu; anyone deletes their own reply,
/// staff any reply.
class DiscussionTopicPage extends ConsumerStatefulWidget {
  const DiscussionTopicPage({super.key, required this.courseId, required this.topicId});
  final String courseId;
  final String topicId;

  @override
  ConsumerState<DiscussionTopicPage> createState() => _DiscussionTopicPageState();
}

class _DiscussionTopicPageState extends ConsumerState<DiscussionTopicPage> {
  DiscussionsRepository get _repo => ref.read(discussionsRepositoryProvider);

  void _reload() => ref.invalidate(discussionTopicProvider(widget.topicId));

  /// Runs [action], toasting a failure; true when it went through.
  Future<bool> _run(Future<void> Function() action) async {
    final toast = UToaster.of(context);
    try {
      await action();
      return true;
    } on Object catch (e) {
      if (mounted) toast.show(ErrorCodeMapper.describe(context, e));
      return false;
    }
  }

  Future<void> _onAction(_TopicAction a, DiscussionTopic t) async {
    final l10n = AppLocalizations.of(context);
    switch (a) {
      case _TopicAction.edit:
        if (await showTopicForm(context, courseId: widget.courseId, topic: t) != null) _reload();
      case _TopicAction.toggleReplies:
        if (await _run(() => _repo.update(t.id, repliesOpen: !t.repliesOpen))) _reload();
      case _TopicAction.delete:
        if (!await confirm(
          context,
          title: l10n.discDelete,
          message: l10n.discDeleteConfirm,
          confirmLabel: l10n.delete,
          destructive: true,
        )) {
          return;
        }
        if (!mounted) return;
        final notice = DeletedNotice.of(context);
        if (await _run(() => _repo.delete(t.id))) {
          notice.show(widget.courseId, DeletedKind.discussion, t.id, message: l10n.discDeleted);
          if (mounted) context.pop();
        }
    }
  }

  Future<void> _blockAuthor(DiscussionReply r) async {
    final id = r.authorId;
    if (id == null) return;
    if (await blockWithConfirm(context, ref, userId: id, name: r.authorName ?? '')) {
      ref.invalidate(discussionTopicProvider(widget.topicId));
    }
  }

  Future<void> _deleteReply(DiscussionReply r) async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(
      context,
      title: l10n.discDeleteReply,
      message: l10n.discDeleteReplyConfirm,
      confirmLabel: l10n.delete,
      destructive: true,
    )) {
      return;
    }
    if (!mounted) return;
    final notice = DeletedNotice.of(context);
    if (await _run(() => _repo.deleteReply(widget.topicId, r.id))) {
      notice.show(widget.courseId, DeletedKind.reply, r.id, parentId: widget.topicId);
      _reload();
    }
  }

  Future<bool> _reply(String text, String idempotencyKey) async {
    final ok = await _run(() => _repo.reply(widget.topicId, text, idempotencyKey: idempotencyKey));
    if (ok) _reload();
    return ok;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(discussionTopicProvider(widget.topicId));
    // A reply from someone else arrived over the socket: say so once, without moving anything.
    ref.listen(discussionTopicProvider(widget.topicId), (prev, next) {
      final before = prev?.value?.replies ?? const [];
      final after = next.value?.replies ?? const [];
      if (prev?.hasValue == true && after.length > before.length && !after.last.mine) {
        unawaited(SemanticsService.sendAnnouncement(View.of(context), l10n.liveNewReply, Directionality.of(context)));
      }
    });
    final staff = ref.watch(courseProvider(widget.courseId)).value?.role.isStaff ?? false;
    final archived = ref.watch(courseArchivedProvider(widget.courseId));
    final topic = value.value;
    return UPage(
      title: Text(l10n.discTopics),
      showTitle: false,
      actions: [
        if (staff && topic != null)
          UMenuButton<_TopicAction>(
            key: const ValueKey('disc-menu'),
            items: [
              UMenuItem(value: _TopicAction.edit, label: l10n.discEdit, icon: AppIcons.pencil, key: const ValueKey('disc-edit')),
              UMenuItem(
                value: _TopicAction.toggleReplies,
                label: topic.repliesOpen ? l10n.discCloseReplies : l10n.discOpenReplies,
                icon: topic.repliesOpen ? AppIcons.lock : AppIcons.messageCircle,
                key: const ValueKey('disc-toggle-replies'),
              ),
              UMenuItem(
                value: _TopicAction.delete,
                label: l10n.discDelete,
                icon: AppIcons.trash2,
                destructive: true,
                key: const ValueKey('disc-delete'),
              ),
            ],
            onSelected: (a) => _onAction(a, topic),
          ),
      ],
      body: AsyncView<DiscussionTopic>(
        value: value,
        onRetry: () => ref.invalidate(discussionTopicProvider(widget.topicId)),
        describeError: ErrorCodeMapper.describe,
        errorSubject: l10n.discTopics,
        data: (t) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: URefresh(
                onRefresh: () => ref.refresh(discussionTopicProvider(widget.topicId).future),
                child: ListView(
                  key: const ValueKey('disc-replies'),
                  // The composer or the notice below keeps clear of the bottom itself; an archived course has neither.
                  padding: archived ? const EdgeInsets.only(bottom: 24).clearOfBottom(context) : const EdgeInsets.only(bottom: 24),
                  children: [
                    for (final part in [
                      _TopicHead(topic: t),
                      SectionHeading(
                        l10n.labelWithNote(l10n.discRepliesHeading, '${t.replies.length}'),
                        padding: const EdgeInsets.fromLTRB(16, 32, 16, 12),
                      ),
                      if (t.replies.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            l10n.discNoReplies,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: context.appColors.muted),
                          ),
                        ),
                      for (final r in t.replies)
                        _ReplyRow(
                          reply: r,
                          showStudentNo: staff,
                          onDelete: !archived && (r.mine || staff) ? () => _deleteReply(r) : null,
                          // Staff moderate by deleting; everyone else can report a classmate's reply or block its author.
                          onReport: staff || r.mine ? null : () => showReportDialog(context, kind: ReportKind.reply, targetId: r.id),
                          onBlock: staff || r.mine || r.authorId == null || r.authorIsStaff ? null : () => _blockAuthor(r),
                        ),
                    ])
                      PageColumn(width: PageWidth.form, child: part),
                  ],
                ),
              ),
            ),
            if (archived)
              const SizedBox.shrink()
            else if (t.repliesOpen || staff)
              DiscussionComposer(
                fieldKey: const ValueKey('disc-reply-input'),
                sendKey: const ValueKey('disc-reply-send'),
                hint: l10n.discReplyHint,
                maxLength: discReplyMax,
                onSend: _reply,
              )
            else
              DiscussionNotice(l10n.discClosedHint),
          ],
        ),
      ),
    );
  }
}

class _TopicHead extends StatelessWidget {
  const _TopicHead({required this.topic});
  final DiscussionTopic topic;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final t = topic;
    final meta = [
      if (t.authorName != null && t.authorName!.isNotEmpty) t.authorName!,
      dateTime(t.createdAt),
      if (t.edited) l10n.annEditedAt(dateTime(t.updatedAt)),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.title, key: const ValueKey('disc-topic-title'), style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(meta, style: theme.textTheme.bodySmall),
          if (!t.repliesOpen) ...[const SizedBox(height: 8), PaperTag(l10n.discClosed, icon: AppIcons.lock)],
          if (t.body.isNotEmpty) ...[const SizedBox(height: 12), USelectableText(t.body, key: const ValueKey('disc-topic-body'))],
        ],
      ),
    );
  }
}

enum _ReplyAction { report, block }

class _ReplyRow extends StatelessWidget {
  const _ReplyRow({required this.reply, required this.showStudentNo, this.onDelete, this.onReport, this.onBlock});
  final DiscussionReply reply;
  final bool showStudentNo;
  final VoidCallback? onDelete;
  final VoidCallback? onReport;
  final VoidCallback? onBlock;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final r = reply;
    // One reply as a rounded object card (16 px page margin, 12 px between objects, no ruled line).
    final name = [
      r.authorName ?? '',
      if (showStudentNo && r.studentNo != null && r.studentNo!.isNotEmpty) r.studentNo!,
    ].where((s) => s.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: UObjectCard(
        key: ValueKey('disc-reply-${r.id}'),
        // The button starts at the card's edge, so that its icon is level with the first line.
        padding: EdgeInsets.fromLTRB(16, 0, onDelete == null && onReport == null ? 16 : 4, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(name, style: theme.textTheme.titleSmall),
                      if (r.authorIsStaff) PaperTag(l10n.discTeacher, variant: PaperTagVariant.brick),
                      Text(dateTime(r.createdAt), style: theme.textTheme.bodySmall?.copyWith(color: c.muted)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  USelectableText(r.body),
                ],
              ),
            ),
            if (onDelete != null)
              UIconButton(
                key: ValueKey('disc-reply-delete-${r.id}'),
                tooltip: l10n.discDeleteReply,
                icon: AppIcons.trash2,
                onPressed: onDelete,
              ),
            if (onReport != null)
              UMenuButton<_ReplyAction>(
                key: ValueKey('disc-reply-menu-${r.id}'),
                items: [
                  UMenuItem(
                    value: _ReplyAction.report,
                    label: l10n.safetyReportReply,
                    icon: AppIcons.flag,
                    key: ValueKey('disc-reply-report-${r.id}'),
                  ),
                  if (onBlock != null)
                    UMenuItem(
                      value: _ReplyAction.block,
                      label: l10n.safetyBlock,
                      icon: AppIcons.ban,
                      destructive: true,
                      key: ValueKey('disc-reply-block-${r.id}'),
                    ),
                ],
                onSelected: (a) => (a == _ReplyAction.report ? onReport : onBlock)?.call(),
              ),
          ],
        ),
      ),
    );
  }
}
