import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// The question this teacher stopped last on the live page, by course: the class page is shown instead of its console, with a
/// row that leads to its results. Another teacher's stop does not set it.
final justStoppedProvider = NotifierProvider.autoDispose.family<JustStopped, ({String id, String title})?, String>(JustStopped.new);

class JustStopped extends Notifier<({String id, String title})?> {
  JustStopped(this._courseId);
  final String _courseId;

  @override
  ({String id, String title})? build() {
    // Whatever opens next takes its place, itself included (reopened, or an exam whose extensions still run).
    ref.listen(liveProvider(_courseId).select(_open), (before, now) {
      final had = before?.split(' ') ?? const [];
      if (now.split(' ').any((id) => id.isNotEmpty && !had.contains(id))) clear();
    });
    return null;
  }

  void stopped(String id, String title) => state = (id: id, title: title);

  void clear() => state = null;

  static String _open(LiveState s) => [
    for (final a in s.activities.values)
      if (isPlaying(s, a)) a.id,
  ].join(' ');
}

/// Open, and not being stopped: until its close is through, a snapshot can still say a stopped question is open.
bool isPlaying(LiveState s, LiveActivity a) => a.isOpen && s.settlementFor('activity', a.id) == null;

/// Among what is running: the question just stopped, whether its results are in, and the way to them.
class JustStoppedRow extends ConsumerWidget {
  const JustStoppedRow({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final last = ref.watch(justStoppedProvider(courseId));
    if (last == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final s = ref.watch(liveProvider(courseId).select((s) => s.settlementFor('activity', last.id)));
    final failed = s?.failed ?? false;
    final error = s?.error;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: UObjectRow(
        key: ValueKey('just-stopped-${last.id}'),
        title: Text(last.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        threeLine: true,
        subtitle: Text(
          [
            if (s == null) l10n.actStatusClosed else if (failed) l10n.actStatusSettleFailed else l10n.actStatusSettling,
            if (failed && error != null && error is! SettlementTimeout) ErrorCodeMapper.describe(context, error),
          ].join(' · '),
        ),
        trailing: failed
            ? UButton.secondary(
                key: const ValueKey('stopped-retry'),
                onPressed: () => unawaited(ref.read(liveProvider(courseId).notifier).retrySettlement(last.id, title: last.title)),
                icon: AppIcons.refreshCw,
                label: Text(l10n.retry),
              )
            : UButton.secondary(
                key: const ValueKey('stopped-results'),
                onPressed: () => context.go('/courses/$courseId/live/${last.id}'),
                label: Text(l10n.classSeeResults),
              ),
      ),
    );
  }
}
