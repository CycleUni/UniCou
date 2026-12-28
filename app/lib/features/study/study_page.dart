import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/date_text.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import '../home/home_repository.dart' show homeProvider;
import 'review_session.dart';
import 'study_plan.dart';
import 'study_repository.dart';

/// What is due for review, the exam countdown, the daily reminder and the review book (SDD §22.52): the review section
/// of the questions page.
class ReviewSection extends ConsumerStatefulWidget {
  const ReviewSection({super.key});

  @override
  ConsumerState<ReviewSection> createState() => _ReviewSectionState();
}

class _ReviewSectionState extends ConsumerState<ReviewSection> {
  /// The page stays alive behind the other destinations: coming back to it after this long reads it again.
  static const _staleAfter = Duration(minutes: 15);

  /// The questions being reviewed; null outside a session.
  List<ReviewQuestion>? _session;
  late final AppLifecycleListener _lifecycle;
  late DateTime _readAt;
  bool _shown = true;

  DateTime _now() => ref.read(clockProvider)();

  @override
  void initState() {
    super.initState();
    _readAt = _now();
    _lifecycle = AppLifecycleListener(onResume: _refreshIfStale);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Off while another destination or section is in front.
    final shown = TickerMode.valuesOf(context).enabled;
    final cameBack = shown && !_shown;
    _shown = shown;
    if (cameBack) WidgetsBinding.instance.addPostFrameCallback((_) => _refreshIfStale());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _refreshIfStale() {
    if (mounted && _shown && _session == null && _now().difference(_readAt) >= _staleAfter) _refresh();
  }

  void _refresh() {
    _readAt = _now();
    ref.invalidate(reviewQueueProvider);
    ref.invalidate(reviewBookProvider);
    ref.invalidate(studyPlanProvider);
  }

  void _finish() {
    setState(() => _session = null);
    ref.invalidate(reviewQueueProvider);
    ref.invalidate(reviewBookProvider);
    ref.invalidate(homeProvider); // Home's card shows what is still due
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return URefresh(
      onRefresh: () async {
        if (_session != null) return;
        _refresh();
        // A failure shows in its own place on the page.
        await ref.read(reviewQueueProvider.future).then<void>((_) {}, onError: (_) {});
      },
      child: ListView(
        key: const ValueKey('study-page'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16) + EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: session != null
                  ? ReviewSession(items: session, onDone: _finish)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Due(onStart: (items) => setState(() => _session = items)),
                        const SizedBox(height: 24),
                        const StudyPlanSection(),
                        const SizedBox(height: 24),
                        const _Reminder(),
                        const SizedBox(height: 24),
                        const _Book(),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Due extends ConsumerWidget {
  const _Due({required this.onStart});
  final ValueChanged<List<ReviewQuestion>> onStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return ref
        .watch(reviewQueueProvider)
        .when(
          loading: () => const ULoading(),
          error: (e, _) => ErrorView(error: e, describe: ErrorCodeMapper.describe, onRetry: () => ref.invalidate(reviewQueueProvider)),
          data: (q) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(q.isEmpty ? l10n.studyEmpty : l10n.studyDueCount(q.due), key: const ValueKey('study-due'), style: text.titleMedium),
              if (!q.isEmpty) Text(l10n.studyCounts(q.scheduled, q.learned), style: text.bodySmall),
              if (q.due == 0 && q.nextDueAt != null)
                Text(l10n.studyNextOn(dateText(l10n, taipeiTime(q.nextDueAt!))), style: text.bodyMedium),
              if (q.items.isNotEmpty) ...[
                const SizedBox(height: 8),
                UWidePrimary(
                  child: UButton(key: const ValueKey('study-start'), onPressed: () => onStart(q.items), label: Text(l10n.studyStart)),
                ),
              ],
            ],
          ),
        );
  }
}

class _Reminder extends ConsumerWidget {
  const _Reminder();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final value = ref.watch(studyReminderProvider).value;
    if (value == null) return const SizedBox.shrink();
    Future<void> save({bool? enabled, int? hour}) async {
      final toast = UToaster.of(context);
      final errorText = ErrorCodeMapper.describe;
      try {
        await ref.read(studyRepositoryProvider).setReminder(enabled: enabled, hour: hour);
        // The suggested sessions follow the chosen hour.
        ref.invalidate(studyPlanProvider);
      } on Object catch (e) {
        if (context.mounted) toast.show(errorText(context, e));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        UObjectCard(
          child: USwitchRow(
            key: const ValueKey('study-reminder'),
            title: Text(l10n.studyReminder),
            subtitle: Text(l10n.studyReminderHint),
            value: value.enabled,
            onChanged: (v) => save(enabled: v),
          ),
        ),
        if (value.enabled)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: USelect<int>(
              key: const ValueKey('study-reminder-hour'),
              label: l10n.studyReminderHour,
              value: value.hour,
              options: [for (var h = 0; h < 24; h++) USelectOption(h, '${h.toString().padLeft(2, '0')}:00')],
              onChanged: (h) => save(hour: h),
            ),
          ),
      ],
    );
  }
}

class _Book extends ConsumerWidget {
  const _Book();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final items = ref.watch(reviewBookProvider).value ?? const <ReviewQuestion>[];
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.studyBook, style: text.titleMedium),
        for (final q in items)
          UObjectCard(
            margin: const EdgeInsets.only(top: 12),
            child: UExpander(
              key: ValueKey('book-${q.itemId}'),
              title: Text(q.prompt.isEmpty ? q.activityTitle : q.prompt),
              subtitle: Text(
                '${q.courseTitle} · ${q.dueAt == null ? l10n.studyLearned : l10n.studyNextOn(dateText(l10n, taipeiTime(q.dueAt!)))}',
              ),
              children: [
                for (final o in q.options)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                    child: Text(
                      [o.label, if (o.correct) l10n.studyCorrectOption, if (q.mine.contains(o.id)) l10n.studyMyAnswer].join(' · '),
                      style: o.correct ? text.titleSmall : text.bodyMedium,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
