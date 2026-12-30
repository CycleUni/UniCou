import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../attendance/attendance_labels.dart' show dateTime;
import '../courses/course_models.dart';
import '../courses/courses_repository.dart' show courseArchivedProvider, courseProvider;
import 'discussion_models.dart';
import 'discussion_widgets.dart';
import 'discussions_repository.dart';

/// `/courses/{cid}/discussions/messages/{uid}` (staff): one student's thread.
class MessageThreadPage extends ConsumerWidget {
  const MessageThreadPage({super.key, required this.courseId, required this.studentId});
  final String courseId;
  final String studentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final student = ref.watch(messageThreadProvider((courseId, studentId))).value?.student;
    final name = [student?.displayName ?? '', student?.studentNo ?? ''].where((s) => s.isNotEmpty).join(' · ');
    return UPage(
      title: Text(name),
      largeTitle: false,
      body: MessageThreadView(courseId: courseId, studentId: studentId),
    );
  }
}

/// A thread between a student and the course's staff, oldest first, the composer underneath. A student may write
/// only while the teacher has messages open; staff always may (S-FBK-02 one-on-one replies; SDD §22.24).
class MessageThreadView extends ConsumerWidget {
  const MessageThreadView({super.key, required this.courseId, required this.studentId});
  final String courseId;
  final String studentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final key = (courseId, studentId);
    final staff = ref.watch(courseProvider(courseId)).value?.role.isStaff ?? false;
    final archived = ref.watch(courseArchivedProvider(courseId));

    // A message from the other side arrived over the socket: say so once.
    ref.listen(messageThreadProvider(key), (prev, next) {
      final before = prev?.value?.messages ?? const [];
      final after = next.value?.messages ?? const [];
      if (prev?.hasValue == true && after.length > before.length && !after.last.mine) {
        unawaited(SemanticsService.sendAnnouncement(View.of(context), l10n.liveNewMessage, Directionality.of(context)));
      }
    });

    Future<bool> send(String text, String idempotencyKey) async {
      final container = ProviderScope.containerOf(context, listen: false);
      final toast = UToaster.of(context);
      try {
        final m = await ref.read(discussionsRepositoryProvider).send(courseId, studentId, text, idempotencyKey: idempotencyKey);
        // Left meanwhile: nothing shows the thread.
        // ignore: deprecated_member_use
        if (container.exists(messageThreadProvider(key))) container.read(messageThreadProvider(key).notifier).sent(m);
        return true;
      } on Object catch (e) {
        if (context.mounted) toast.show(ErrorCodeMapper.describe(context, e));
        return false;
      }
    }

    return AsyncView<MessageThread>(
      value: ref.watch(messageThreadProvider(key)),
      onRetry: () => ref.invalidate(messageThreadProvider(key)),
      describeError: ErrorCodeMapper.describe,
      data: (t) {
        final canWrite = !archived && (staff || t.open);
        // A student facing closed messages and nothing written yet: say so, like an empty page.
        if (!canWrite && !staff && t.messages.isEmpty && !archived) {
          // D22: messages switched off by the teacher is no-permission; the body already states the next step.
          return EmptyView(
            key: const ValueKey('msg-closed'),
            icon: AppIcons.lock,
            kind: EmptyKind.noPermission,
            message: l10n.msgClosedTitle,
            hint: l10n.msgClosedBody,
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: URefresh(
                onRefresh: () => ref.refresh(messageThreadProvider(key).future),
                child: t.messages.isEmpty
                    ? ListView(
                        children: [
                          EmptyView(icon: AppIcons.messageCircle, message: staff ? l10n.msgEmptyWithStudent : l10n.msgEmptyStudent),
                        ],
                      )
                    : PageInsets(
                        width: PageWidth.detail,
                        padding: archived && !canWrite
                            ? const EdgeInsets.symmetric(vertical: 12).clearOfBottom(context)
                            : const EdgeInsets.symmetric(vertical: 12),
                        builder: (context, padding) => ListView(
                          key: const ValueKey('msg-list'),
                          reverse: true,
                          // What stands below keeps clear of the bottom itself; an archived course has nothing there.
                          padding: padding,
                          children: [for (final m in t.messages.reversed) _Bubble(message: m)],
                        ),
                      ),
              ),
            ),
            if (canWrite)
              DiscussionComposer(
                fieldKey: const ValueKey('msg-input'),
                sendKey: const ValueKey('msg-send'),
                hint: l10n.msgHint,
                width: PageWidth.detail,
                maxLength: discReplyMax,
                onSend: send,
              )
            else if (!archived)
              DiscussionNotice('${l10n.msgClosedTitle} · ${l10n.msgClosedBody}', width: PageWidth.detail),
          ],
        );
      },
    );
  }
}

/// One message: the viewer's own on the right in the accent wash, the other side's on the left on card paper.
class _Bubble extends StatelessWidget {
  const _Bubble({required this.message});
  final DirectMessage message;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final theme = Theme.of(context);
    final m = message;
    final meta = [if (!m.mine && m.senderName != null) m.senderName!, dateTime(m.createdAt)].join(' · ');
    return Padding(
      key: ValueKey('msg-${m.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Align(
        alignment: m.mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: (MediaQuery.sizeOf(context).width * 0.78).clamp(0, 480)),
          child: Column(
            crossAxisAlignment: m.mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: m.mine ? c.accentSoft : c.card,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: c.line, width: context.ui.lineWidth),
                ),
                child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), child: USelectableText(m.body)),
              ),
              const SizedBox(height: 2),
              Text(meta, style: theme.textTheme.bodySmall?.copyWith(color: c.muted)),
            ],
          ),
        ),
      ),
    );
  }
}
