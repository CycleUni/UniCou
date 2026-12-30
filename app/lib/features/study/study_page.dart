import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/date_text.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import '../home/home_repository.dart' show homeProvider;
import 'review_session.dart';
import 'study_plan.dart';
import 'study_repository.dart';
import 'study_section.dart';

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
      child: PageInsets(
        width: PageWidth.columns,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32).clearOfBottom(context),
        builder: (context, padding) => ListView(
          key: const ValueKey('study-page'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: padding,
          children: [
            if (session != null)
              // The session alone, as wide as is comfortable to read, at the page's left edge like the tabs.
              Padding(
                // The page starts 8 under the tabs; the headings of the overview bring 8 more.
                padding: const EdgeInsets.only(top: 8),
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ReviewSession(items: session, onDone: _finish),
                  ),
                ),
              )
            else
              _Overview(onStart: (items) => setState(() => _session = items)),
          ],
        ),
      ),
    );
  }
}

/// The sections of the tab: two columns on a wide window (what to do at the left, what is coming at the right), one column
/// otherwise. Each section keeps its state when a resize moves it.
class _Overview extends StatefulWidget {
  const _Overview({required this.onStart});
  final ValueChanged<List<ReviewQuestion>> onStart;

  @override
  State<_Overview> createState() => _OverviewState();
}

class _OverviewState extends State<_Overview> {
  final _due = GlobalKey();
  final _plan = GlobalKey();
  final _book = GlobalKey();
  final _reminder = GlobalKey();

  /// The least width for two columns, divided by the text size (as [TwoColumns]).
  static const _minWidth = 420.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final two = WindowSize.of(context).showsTwoPanes && box.maxWidth / (MediaQuery.textScalerOf(context).scale(14) / 14) >= _minWidth;
      final due = KeyedSubtree(
        key: _due,
        child: _Due(onStart: widget.onStart),
      );
      final plan = KeyedSubtree(
        key: _plan,
        child: StudyPlanSection(top: two ? 0 : StudySection.gap),
      );
      final book = KeyedSubtree(key: _book, child: const _Book());
      final reminder = KeyedSubtree(key: _reminder, child: const _Reminder());
      Widget column(List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
      if (!two) return KeyedSubtree(key: const ValueKey('study-one-column'), child: column([due, plan, book, reminder]));
      return Row(
        key: const ValueKey('study-two-columns'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: column([due, book])),
          const SizedBox(width: StudySection.gap),
          Expanded(child: column([plan, reminder])),
        ],
      );
    },
  );
}

/// Today's review: what is due and the way to start, in one card.
class _Due extends ConsumerWidget {
  const _Due({required this.onStart});
  final ValueChanged<List<ReviewQuestion>> onStart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final muted = text.bodyMedium?.copyWith(color: context.appColors.muted);
    return StudySection(
      title: l10n.studyTodayTitle,
      rows: [
        ref
            .watch(reviewQueueProvider)
            .when(
              loading: () => const Padding(padding: EdgeInsets.all(16), child: ULoading()),
              error: (e, _) => ErrorView(error: e, describe: ErrorCodeMapper.describe, onRetry: () => ref.invalidate(reviewQueueProvider)),
              data: (q) => Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      q.isEmpty
                          ? l10n.studyEmpty
                          : q.due == 0
                          ? l10n.studyDueNone
                          : l10n.studyDueCount(q.due),
                      key: const ValueKey('study-due'),
                      style: q.isEmpty ? text.bodyLarge : text.titleLarge,
                    ),
                    if (!q.isEmpty) ...[const SizedBox(height: 4), Text(l10n.studyCounts(q.scheduled, q.learned), style: muted)],
                    if (q.due == 0 && q.nextDueAt != null)
                      Text(l10n.studyNextOn(dateText(l10n, taipeiTime(q.nextDueAt!))), style: text.bodyMedium),
                    if (q.items.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      UWidePrimary(
                        child: UButton(key: const ValueKey('study-start'), onPressed: () => onStart(q.items), label: Text(l10n.studyStart)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

/// The daily reminder: a switch and, once on, its hour, in one card.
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

    return StudySection(
      title: l10n.studyReminderSection,
      top: StudySection.gap,
      rows: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            USwitchRow(
              key: const ValueKey('study-reminder'),
              title: Text(l10n.studyReminder),
              subtitle: Text(l10n.studyReminderHint),
              value: value.enabled,
              onChanged: (v) => save(enabled: v),
            ),
            if (value.enabled)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: USelect<int>(
                  key: const ValueKey('study-reminder-hour'),
                  label: l10n.studyReminderHour,
                  value: value.hour,
                  options: [for (var h = 0; h < 24; h++) USelectOption(h, '${h.toString().padLeft(2, '0')}:00')],
                  onChanged: (h) => save(hour: h),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// The questions missed before, as one list: the first few until asked for all.
class _Book extends ConsumerStatefulWidget {
  const _Book();

  static const shown = 5;

  @override
  ConsumerState<_Book> createState() => _BookState();
}

class _BookState extends ConsumerState<_Book> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final items = ref.watch(reviewBookProvider).value ?? const <ReviewQuestion>[];
    if (items.isEmpty) return const SizedBox.shrink();
    return StudySection(
      title: l10n.studyBook,
      top: StudySection.gap,
      count: items.length,
      rows: [
        for (final q in _all ? items : items.take(_Book.shown))
          UExpander(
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
              const SizedBox(height: 8),
            ],
          ),
        if (items.length > _Book.shown)
          StudyShowAll(
            key: const ValueKey('study-book-all'),
            count: items.length,
            all: _all,
            onPressed: () => setState(() => _all = !_all),
          ),
      ],
    );
  }
}
