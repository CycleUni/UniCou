import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'outbox.dart';

/// Where each send the page could not finish stands (SDD §22.47): waiting, sending, delivered or refused.
/// [targetId] for one activity, [courseId] for a course, neither for everything. Nothing when there is nothing.
class OutboxNotices extends ConsumerWidget {
  const OutboxNotices({super.key, this.courseId, this.targetId, this.padding = EdgeInsets.zero});
  final String? courseId;
  final String? targetId;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = [
      for (final e in ref.watch(outboxProvider).values)
        if (e.queued && (courseId == null || e.send.courseId == courseId) && (targetId == null || e.send.targetId == targetId)) e,
    ];
    if (entries.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final e in entries) _Notice(key: ValueKey('outbox-${e.send.targetId}'), entry: e)],
      ),
    );
  }
}

class _Notice extends ConsumerWidget {
  const _Notice({super.key, required this.entry});
  final OutboxEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final kind = entry.send.kind;
    final reason = entry.errorCode == outboxCodeExpired
        ? l10n.outboxCodeExpiredReason
        : ErrorCodeMapper.message(l10n, entry.errorCode ?? '');
    final message = switch (entry.state) {
      SendState.waiting => switch (kind) {
        SendKind.exam => l10n.outboxExamWaiting,
        SendKind.checkIn => l10n.outboxCheckInWaiting,
        _ => l10n.outboxAnswerWaiting,
      },
      SendState.sending => l10n.outboxSending,
      SendState.delivered => switch (kind) {
        SendKind.exam => l10n.outboxExamDelivered,
        SendKind.checkIn => l10n.outboxCheckInDelivered,
        _ => l10n.outboxAnswerDelivered,
      },
      SendState.refused when !entry.verified => l10n.outboxUnverified(reason),
      SendState.refused => switch (kind) {
        SendKind.exam => l10n.outboxExamRefused(reason),
        SendKind.checkIn => l10n.outboxCheckInRefused(reason),
        _ => l10n.outboxAnswerRefused(reason),
      },
      SendState.reopened => l10n.outboxExamReopened,
      SendState.reset => l10n.outboxReset,
    };
    final delivered = entry.state == SendState.delivered;
    return UCard(
      color: delivered ? c.accentSoft : c.cautionSoft,
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                delivered ? AppIcons.circleCheck : (entry.pending ? AppIcons.wifiOff : AppIcons.circleAlert),
                size: 18,
                color: delivered ? c.accent : c.onCautionSoft,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  key: ValueKey('outbox-${entry.state.name}'),
                  style: TextStyle(color: delivered ? c.ink : c.onCautionSoft),
                ),
              ),
            ],
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: entry.pending
                ? UButton.quiet(
                    key: const ValueKey('outbox-retry'),
                    onPressed: entry.state == SendState.sending ? null : () => unawaited(ref.read(outboxProvider.notifier).flush()),
                    label: Text(l10n.outboxRetryNow),
                  )
                : UButton.quiet(
                    key: const ValueKey('outbox-dismiss'),
                    onPressed: () => unawaited(ref.read(outboxProvider.notifier).discard(entry.send.targetId)),
                    label: Text(l10n.outboxDismiss),
                  ),
          ),
        ],
      ),
    );
  }
}
