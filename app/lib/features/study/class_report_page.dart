import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/error_view.dart';

Map<String, dynamic> _map(Object? v) => v is Map ? v.cast<String, dynamic>() : const {};
List<Map<String, dynamic>> _list(Object? v) => [
  if (v is List)
    for (final e in v)
      if (e is Map) e.cast<String, dynamic>(),
];
int _int(Object? v) => (v as num?)?.toInt() ?? 0;
double? _rate(Object? v) => (v as num?)?.toDouble();
String _percent(double? v) => v == null ? '—' : '${(v * 100).round()}%';

/// A class session with something to report.
class ClassSessionSummary {
  const ClassSessionSummary({required this.id, required this.date, required this.activities});

  factory ClassSessionSummary.fromJson(Map<String, dynamic> j) =>
      ClassSessionSummary(id: j['id'] as String? ?? '', date: j['date'] as String? ?? '', activities: _int(j['activity_count']));

  final String id;
  final String date;
  final int activities;
}

/// One activity on the session's timeline.
class TimelineEntry {
  const TimelineEntry({
    required this.activityId,
    required this.title,
    required this.minute,
    required this.answered,
    this.participation,
    this.correct,
    this.suppressed = false,
  });

  factory TimelineEntry.fromJson(Map<String, dynamic> j) => TimelineEntry(
    activityId: j['activity_id'] as String? ?? '',
    title: j['title'] as String? ?? '',
    minute: _int(j['minute']),
    answered: _int(j['answered']),
    participation: _rate(j['participation_rate']),
    correct: _rate(j['correct_rate']),
    suppressed: j['suppressed'] == true,
  );

  final String activityId;
  final String title;
  final int minute;
  final int answered;
  final double? participation;
  final double? correct;

  /// Anonymous with too few answers.
  final bool suppressed;
}

/// `GET /courses/{cid}/class-sessions/{sid}/report` (SDD §22.52.4).
class ClassReport {
  const ClassReport({required this.students, this.participation, this.correct, this.timeline = const [], this.misconceptions = const []});

  factory ClassReport.fromJson(Map<String, dynamic> j) => ClassReport(
    students: _int(j['students']),
    participation: _rate(j['participation_rate']),
    correct: _rate(j['correct_rate']),
    timeline: [for (final t in _list(j['timeline'])) TimelineEntry.fromJson(t)],
    misconceptions: [for (final m in _list(j['misconceptions'])) (m['label'] as String? ?? '', _int(m['picks']))],
  );

  final int students;
  final double? participation;
  final double? correct;
  final List<TimelineEntry> timeline;
  final List<(String, int)> misconceptions;
}

class LearningGain {
  const LearningGain({required this.status, this.matched = 0, this.pre, this.post, this.gain});

  factory LearningGain.fromJson(Map<String, dynamic> j) => LearningGain(
    status: j['status'] as String? ?? '',
    matched: _int(j['matched']),
    pre: _rate(j['pre_rate']),
    post: _rate(j['post_rate']),
    gain: _rate(j['gain']),
  );

  /// `ok` / `insufficient_data` / `not_comparable`.
  final String status;
  final int matched;
  final double? pre;
  final double? post;
  final double? gain;
}

class ClassReportRepository {
  ClassReportRepository(this._api);
  final ApiClient _api;

  Future<Map<String, dynamic>> _get(String path, [Map<String, dynamic>? query]) =>
      apiCall(() async => _map((await _api.dio.get<Map<String, dynamic>>(path, queryParameters: query)).data));

  Future<List<ClassSessionSummary>> sessions(String cid) async => [
    for (final s in _list((await _get('/courses/$cid/class-sessions'))['items'])) ClassSessionSummary.fromJson(s),
  ];

  Future<ClassReport> report(String cid, String sid) async => ClassReport.fromJson(await _get('/courses/$cid/class-sessions/$sid/report'));

  Future<LearningGain> gain(String cid, String pre, String post) async =>
      LearningGain.fromJson(await _get('/courses/$cid/learning-gain', {'pre': pre, 'post': post}));
}

final classReportRepositoryProvider = Provider<ClassReportRepository>((ref) => ClassReportRepository(ref.watch(apiClientProvider)));

final classSessionsProvider = FutureProvider.autoDispose.family<List<ClassSessionSummary>, String>(
  (ref, cid) => ref.watch(classReportRepositoryProvider).sessions(cid),
  retry: (_, _) => null,
);

final classReportProvider = FutureProvider.autoDispose.family<ClassReport, (String, String)>(
  (ref, key) => ref.watch(classReportRepositoryProvider).report(key.$1, key.$2),
  retry: (_, _) => null,
);

/// After-class report (staff): one class session's participation, correct rate, timeline, misconceptions and pre/post gain.
class ClassReportPage extends ConsumerStatefulWidget {
  const ClassReportPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<ClassReportPage> createState() => _ClassReportPageState();
}

class _ClassReportPageState extends ConsumerState<ClassReportPage> {
  /// Null = the latest.
  String? _session;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final sessions = ref.watch(classSessionsProvider(widget.courseId));
    return UPage(
      title: Text(l10n.reportTitle),
      onRefresh: () {
        ref.invalidate(classReportProvider);
        return ref.refresh(classSessionsProvider(widget.courseId).future);
      },
      body: sessions.when(
        loading: () => const ULoading(),
        error: (e, _) =>
            ErrorView(error: e, describe: ErrorCodeMapper.describe, onRetry: () => ref.invalidate(classSessionsProvider(widget.courseId))),
        data: (list) {
          if (list.isEmpty) {
            return EmptyView(
              key: const ValueKey('report-empty'),
              icon: AppIcons.chartColumn,
              kind: EmptyKind.ended,
              message: l10n.reportEmpty,
            );
          }
          final sid = _session ?? list.first.id;
          return ListView(
            padding: const EdgeInsets.all(16).clearOfBottom(context),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      USelect<String>(
                        key: const ValueKey('report-session'),
                        label: l10n.reportSession,
                        value: sid,
                        options: [for (final s in list) USelectOption(s.id, '${s.date} · ${l10n.reportActivities(s.activities)}')],
                        onChanged: (v) => setState(() => _session = v),
                      ),
                      const SizedBox(height: 16),
                      ref
                          .watch(classReportProvider((widget.courseId, sid)))
                          .when(
                            loading: () => const ULoading(),
                            error: (e, _) => Text(ErrorCodeMapper.describe(context, e)),
                            data: (r) => _Report(key: ValueKey(sid), courseId: widget.courseId, report: r),
                          ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Report extends ConsumerStatefulWidget {
  const _Report({super.key, required this.courseId, required this.report});
  final String courseId;
  final ClassReport report;

  @override
  ConsumerState<_Report> createState() => _ReportState();
}

class _ReportState extends ConsumerState<_Report> {
  String? _pre;
  String? _post;
  Future<LearningGain>? _gain;

  void _compare({String? pre, String? post}) => setState(() {
    _pre = pre ?? _pre;
    _post = post ?? _post;
    final a = _pre;
    final b = _post;
    _gain = a == null || b == null || a == b ? null : ref.read(classReportRepositoryProvider).gain(widget.courseId, a, b);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final r = widget.report;
    final options = [for (final t in r.timeline) USelectOption(t.activityId, '${t.minute}′ ${t.title}')];
    Widget bar(String label, double? value) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('$label ${_percent(value)}', style: text.bodySmall),
        if (value != null) UProgressBar(value: value, height: 6, semanticLabel: label),
        const SizedBox(height: 4),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.reportSummary(_percent(r.participation), _percent(r.correct), r.students),
          key: const ValueKey('report-summary'),
          style: text.titleMedium,
        ),
        const SizedBox(height: 24),
        Text(l10n.reportTimeline, style: text.titleSmall),
        for (final (i, t) in r.timeline.indexed)
          UObjectCard(
            key: ValueKey('timeline-$i'),
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('${l10n.reportMinute(t.minute)} · ${t.title}', style: text.bodyLarge),
                Text(l10n.reportAnswered(t.answered), style: text.bodySmall),
                const SizedBox(height: 4),
                bar(l10n.statsAnswerRate, t.participation),
                if (t.suppressed) Text(l10n.reportSuppressed, style: text.bodyMedium) else bar(l10n.statsCorrectRate, t.correct),
              ],
            ),
          ),
        if (r.misconceptions.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text(l10n.reportMisconceptions, style: text.titleSmall),
          for (final (i, (label, picks)) in r.misconceptions.indexed)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: UObjectRow(dense: true, title: Text('${i + 1}. $label · ${l10n.reportPicks(picks)}')),
            ),
        ],
        if (r.timeline.length > 1) ...[
          const SizedBox(height: 24),
          Text(l10n.reportGainTitle, style: text.titleSmall),
          const SizedBox(height: 8),
          USelect<String>(
            key: const ValueKey('gain-pre'),
            label: l10n.reportPre,
            value: _pre,
            options: options,
            onChanged: (v) => _compare(pre: v),
          ),
          const SizedBox(height: 8),
          USelect<String>(
            key: const ValueKey('gain-post'),
            label: l10n.reportPost,
            value: _post,
            options: options,
            onChanged: (v) => _compare(post: v),
          ),
          if (_gain != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FutureBuilder<LearningGain>(
                future: _gain,
                builder: (context, s) {
                  if (s.hasError) return Text(ErrorCodeMapper.describe(context, s.error!));
                  final g = s.data;
                  if (s.connectionState != ConnectionState.done || g == null) return const ULoading();
                  return Text(switch (g.status) {
                    'ok' => [
                      l10n.reportGain(_percent(g.pre), _percent(g.post), g.matched),
                      if (g.gain != null) l10n.reportGainNormalised((g.gain! * 100).round()),
                    ].join('\n'),
                    'not_comparable' => l10n.reportNotComparable,
                    _ => l10n.reportGainTooFew,
                  }, key: const ValueKey('gain-result'));
                },
              ),
            ),
        ],
      ],
    );
  }
}
