import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/date_text.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/page_column.dart';
import '../../shared/widgets/skeleton.dart';
import 'alert_models.dart';
import 'alert_settings_dialog.dart';
import 'alerts_repository.dart';

String alertStatusLabel(AppLocalizations l10n, String status) => switch (status) {
  'cared' => l10n.alertStatusCared,
  'resolved' => l10n.alertStatusResolved,
  _ => l10n.alertStatusOpen,
};

String _num(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
String _date(AppLocalizations l10n, int ms) => dateText(l10n, DateTime.fromMillisecondsSinceEpoch(ms));

/// What the student's numbers were when the rule fired.
String alertValueText(AppLocalizations l10n, LearningAlert a) => switch (a.rule) {
  'consecutive_absence' => l10n.alertValueConsecutive(a.value.toInt()),
  'absence_rate' => l10n.alertValueAbsenceRate(_num(a.value), _num(a.threshold)),
  'answer_rate' => l10n.alertValueAnswerRate(_num(a.value), _num(a.threshold)),
  'grade' => l10n.alertValueGrade(_num(a.value), _num(a.threshold)),
  _ => l10n.alertValueOverdue(a.value.toInt()),
};

/// T-ALT-03: the course's learning alerts (staff only), filtered by status; tap one to mark it, note it or send
/// the student a care message. Settings in the app bar.
class AlertsPage extends ConsumerStatefulWidget {
  const AlertsPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<AlertsPage> createState() => _AlertsPageState();
}

class _AlertsPageState extends ConsumerState<AlertsPage> {
  String? _status = 'open';
  bool _includeCleared = false;
  bool _openingSettings = false;

  Future<void> _settings() async {
    final toast = UToaster.of(context);
    setState(() => _openingSettings = true);
    try {
      final s = await ref.read(alertsRepositoryProvider).settings(widget.courseId);
      if (!mounted) return;
      final saved = await showAlertSettingsDialog(context, courseId: widget.courseId, settings: s);
      if (saved != null) ref.invalidate(alertListProvider);
    } on Object catch (e) {
      if (mounted) toast.show(ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _openingSettings = false);
    }
  }

  Future<void> _open(LearningAlert a) async {
    final changed = await showUDialog<bool>(
      context: context,
      builder: (_) => _AlertDialog(courseId: widget.courseId, alert: a),
    );
    if (changed == true) ref.invalidate(alertListProvider);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    // The superset (every status, cleared included) filtered in memory: switching the
    // status segments or the cleared toggle below makes no request. Counts follow the
    // cleared toggle, as the server's did for the same view.
    final list = ref.watch(alertListProvider(widget.courseId)).whenData((d) {
      bool shown(LearningAlert a) => _includeCleared || a.clearedAt == null;
      return AlertList(
        results: [
          for (final a in d.results)
            if (shown(a) && (_status == null || a.status == _status)) a,
        ],
        counts: {for (final s in alertStatuses) s: d.results.where((a) => shown(a) && a.status == s).length},
      );
    });
    // Another teacher handled an alert, or the nightly check found one (docs/02-SDD.md 9.4.6): the list is read once.
    listenCourseChanged(
      ref,
      widget.courseId,
      'alerts',
      () => ref.invalidate(alertListProvider(widget.courseId)),
      active: () => mounted,
      ledger: ref.watch(hintLedgerProvider((widget.courseId, 'alerts'))),
    );
    final counts = list.value?.counts;
    String withCount(String label, String s) => counts == null ? label : '$label ${counts[s]}';
    return UPage(
      title: Text(l10n.alertsTitle),
      actions: [
        UButton.quiet(
          key: const ValueKey('alert-settings'),
          onPressed: _openingSettings ? null : _settings,
          icon: AppIcons.settings,
          label: Text(l10n.alertsSettings),
        ),
      ],
      onRefresh: () => ref.refresh(alertListProvider(widget.courseId).future),
      body: UHeadBody(
        head: PageColumn(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.alertsPrivacyNote, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: c.muted)),
                    const SizedBox(height: 8),
                    UButton.secondary(
                      key: const ValueKey('alert-early-warning'),
                      compact: true,
                      onPressed: () => context.push('/courses/${widget.courseId}/stats/early-warning'),
                      label: Text(l10n.ewTitle),
                    ),
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: USegmented<String?>(
                        key: const ValueKey('alert-filter'),
                        showIcons: false,
                        selected: _status,
                        onChanged: (v) => setState(() => _status = v),
                        segments: [
                          for (final s in alertStatuses)
                            USegment(key: ValueKey('alert-filter-$s'), value: s, label: withCount(alertStatusLabel(l10n, s), s)),
                          USegment(key: const ValueKey('alert-filter-all'), value: null, label: l10n.alertsFilterAll),
                        ],
                      ),
                    ),
                    UCheckRow(
                      key: const ValueKey('alert-show-cleared'),
                      padding: EdgeInsets.zero,
                      title: Text(l10n.alertsShowCleared),
                      value: _includeCleared,
                      onChanged: (v) => setState(() => _includeCleared = v),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
        body: PageColumn(
          child: AsyncView(
            value: list,
            loading: const SkeletonList(count: 4, itemHeight: 80),
            onRetry: () => ref.invalidate(alertListProvider(widget.courseId)),
            describeError: ErrorCodeMapper.describe,
            isEmpty: (d) => d.results.isEmpty,
            // D22: nobody needing attention is an all-clear (ended) state, not missing data.
            empty: EmptyView(
              key: const ValueKey('alerts-empty'),
              icon: AppIcons.circleCheck,
              kind: EmptyKind.ended,
              message: l10n.alertsEmpty,
            ),
            data: (d) => ListView(
              key: const ValueKey('alerts-list'),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                for (var i = 0; i < d.results.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  UObjectRow(
                    key: ValueKey('alert-${d.results[i].id}'),
                    onTap: () => _open(d.results[i]),
                    threeLine: true,
                    title: Text('${d.results[i].studentLabel} · ${alertRuleLabel(l10n, d.results[i].rule)}'),
                    subtitle: Text(
                      [
                        alertValueText(l10n, d.results[i]),
                        l10n.alertTriggeredOn(_date(l10n, d.results[i].triggeredAt)),
                        if (d.results[i].careSentAt != null) l10n.alertCareSentOn(_date(l10n, d.results[i].careSentAt!)),
                        if (d.results[i].note != null) d.results[i].note!,
                      ].join('\n'),
                    ),
                    trailing: Text(
                      d.results[i].clearedAt != null ? l10n.alertsCleared : alertStatusLabel(l10n, d.results[i].status),
                      key: ValueKey('alert-status-${d.results[i].id}'),
                      style: TextStyle(color: d.results[i].status == 'open' && d.results[i].clearedAt == null ? c.danger : c.inkSoft),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Mark the alert, edit the note, or send the one care message of this episode. Pops true when something changed.
class _AlertDialog extends ConsumerStatefulWidget {
  const _AlertDialog({required this.courseId, required this.alert});
  final String courseId;
  final LearningAlert alert;

  @override
  ConsumerState<_AlertDialog> createState() => _AlertDialogState();
}

class _AlertDialogState extends ConsumerState<_AlertDialog> {
  late String _status = widget.alert.status;
  late final _note = TextEditingController(text: widget.alert.note ?? '');
  late LearningAlert _alert = widget.alert;
  late final _care = TextEditingController();
  bool _caring = false;
  bool _busy = false;
  bool _changed = false;
  Object? _error;

  @override
  void dispose() {
    _note.dispose();
    _care.dispose();
    super.dispose();
  }

  Future<void> _run(Future<LearningAlert> Function() call, String done) async {
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final a = await call();
      if (!mounted) return;
      toast.show(done);
      setState(() {
        _alert = a;
        _status = a.status;
        _changed = true;
        _caring = false;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(alertsRepositoryProvider);
    await _run(
      () => repo.update(
        widget.courseId,
        _alert,
        status: _status == _alert.status ? null : _status,
        note: _note.text.trim() == (_alert.note ?? '') ? null : _note.text.trim(),
      ),
      l10n.alertSaved,
    );
    if (mounted && _error == null) Navigator.of(context).pop(true);
  }

  Future<void> _sendCare() async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(alertsRepositoryProvider);
    await _run(() => repo.care(widget.courseId, _alert.id, _care.text.trim()), l10n.alertCareSent);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final a = _alert;
    return UDialog(
      title: Text(l10n.alertHandle),
      scrollable: true,
      maxWidth: 480,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ErrorBanner(error: _error),
          Text('${a.studentLabel} · ${alertRuleLabel(l10n, a.rule)}', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(alertValueText(l10n, a)),
          Text(l10n.alertTriggeredOn(_date(l10n, a.triggeredAt)), style: theme.textTheme.bodySmall?.copyWith(color: c.muted)),
          if (a.handledAt != null && a.handledByName != null)
            Text(
              l10n.alertHandledBy(a.handledByName!, _date(l10n, a.handledAt!)),
              style: theme.textTheme.bodySmall?.copyWith(color: c.muted),
            ),
          const SizedBox(height: 12),
          USegmented<String>(
            key: const ValueKey('alert-status'),
            showIcons: false,
            expand: true,
            selected: _status,
            onChanged: _busy ? null : (v) => setState(() => _status = v),
            segments: [
              for (final s in alertStatuses) USegment(key: ValueKey('alert-status-$s'), value: s, label: alertStatusLabel(l10n, s)),
            ],
          ),
          const SizedBox(height: 12),
          UTextField(
            key: const ValueKey('alert-note'),
            controller: _note,
            enabled: !_busy,
            label: l10n.alertNote,
            hint: l10n.alertNoteHint,
            maxLength: 1000,
            maxLines: 3,
          ),
          const SizedBox(height: 8),
          if (a.careSentAt != null)
            Text(l10n.alertCareSentOn(_date(l10n, a.careSentAt!)), key: const ValueKey('alert-care-sent'))
          else if (!_caring)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: UButton.quiet(
                key: const ValueKey('alert-care'),
                icon: AppIcons.messageCircle,
                label: Text(l10n.alertCareSend),
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _caring = true;
                        _care.text = l10n.alertCareDefault;
                      }),
              ),
            )
          else ...[
            UTextField(
              key: const ValueKey('alert-care-message'),
              controller: _care,
              enabled: !_busy,
              label: l10n.alertCareMessage,
              helper: l10n.alertCareHint,
              helperMaxLines: 3,
              maxLength: 200,
              maxLines: 3,
              onChanged: (_) => setState(() {}),
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: SubmitButton(
                key: const ValueKey('alert-care-send'),
                label: l10n.alertCareSendAction,
                busy: _busy,
                onPressed: _care.text.trim().isEmpty ? null : _sendCare,
              ),
            ),
          ],
        ],
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(_changed), label: Text(l10n.cancel)),
        SubmitButton(key: const ValueKey('alert-save'), label: l10n.save, busy: _busy, onPressed: _save),
      ],
    );
  }
}
