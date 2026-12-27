import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/date_text.dart';
import '../../core/platform/file_saver.dart';
import '../../core/realtime/course_changed.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/empty_view.dart';
import '../../shared/widgets/page_column.dart';
import '../../shared/widgets/skeleton.dart';
import 'alert_settings_dialog.dart';
import 'early_warning.dart';

String _num(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
String _date(AppLocalizations l10n, int ms) => dateText(l10n, DateTime.fromMillisecondsSinceEpoch(ms));

String _ruleLabel(AppLocalizations l10n, String rule) => rule == 'correct_rate' ? l10n.ewRuleCorrectRate : alertRuleLabel(l10n, rule);

String _reasonText(AppLocalizations l10n, WarningReason r) => switch (r.rule) {
  'consecutive_absence' => l10n.alertValueConsecutive(r.value.toInt()),
  'absence_rate' => l10n.alertValueAbsenceRate(_num(r.value), _num(r.threshold)),
  'answer_rate' => l10n.alertValueAnswerRate(_num(r.value), _num(r.threshold)),
  'correct_rate' => l10n.ewValueCorrectRate(_num(r.value), _num(r.threshold)),
  _ => l10n.alertValueOverdue(r.value.toInt()),
};

String _recordText(AppLocalizations l10n, EvidenceRecord r) {
  final kind = switch (r.type) {
    'attendance' => l10n.ewRecordAttendance,
    'assignment' => l10n.ewRecordAssignment,
    _ => l10n.ewRecordActivity,
  };
  return [_date(l10n, r.at), kind, if (r.title.isNotEmpty) r.title].join(' · ');
}

/// P1-28: the draft of who may need help early in the term. The teacher confirms or excludes each student, then
/// downloads the confirmed ones as the sheet to hand to the tutor. Nothing is sent to anyone from here.
class EarlyWarningPage extends ConsumerStatefulWidget {
  const EarlyWarningPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<EarlyWarningPage> createState() => _EarlyWarningPageState();
}

class _EarlyWarningPageState extends ConsumerState<EarlyWarningPage> {
  /// The decision shown: null = waiting.
  String? _tab;

  /// The student being saved, or '' while the sheet is downloading.
  String? _busy;

  Future<void> _run(String busy, Future<void> Function() action) async {
    final toast = UToaster.of(context);
    setState(() => _busy = busy);
    try {
      await action();
    } on Object catch (e) {
      if (mounted) toast.show(ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _decide(WarningStudent s, String? decision, {String? note}) =>
      _run(s.userId, () => ref.read(earlyWarningProvider(widget.courseId).notifier).decide(s, decision, note: note));

  /// Writing a note confirms the student with it.
  Future<void> _note(WarningStudent s) async {
    final note = await showUDialog<String>(
      context: context,
      builder: (_) => _NoteDialog(student: s),
    );
    if (note != null) await _decide(s, 'confirmed', note: note);
  }

  Future<void> _export() => _run('', () async {
    final toast = UToaster.of(context);
    final done = AppLocalizations.of(context).ewExported;
    final save = ref.read(fileSaverProvider);
    final bytes = await ref.read(earlyWarningRepositoryProvider).handoff(widget.courseId);
    await save('tutor-handoff.csv', bytes, 'text/csv');
    toast.show(done);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: context.appColors.muted);
    final draft = ref.watch(earlyWarningProvider(widget.courseId));
    // A co-teacher confirmed or dismissed a student: the draft is read once (my own decision already updated its card).
    listenCourseChanged(ref, widget.courseId, 'alerts', () => ref.invalidate(earlyWarningProvider(widget.courseId)), active: () => mounted);
    return UPage(
      title: Text(l10n.ewTitle),
      onRefresh: () => ref.refresh(earlyWarningProvider(widget.courseId).future),
      body: PageColumn(
        child: AsyncView(
          value: draft,
          loading: const SkeletonList(count: 4, itemHeight: 96),
          onRetry: () => ref.invalidate(earlyWarningProvider(widget.courseId)),
          describeError: ErrorCodeMapper.describe,
          data: (d) {
            List<WarningStudent> of(String? decision) => [
              for (final s in d.students)
                if (s.decision == decision) s,
            ];
            final shown = of(_tab);
            final confirmed = of('confirmed').length;
            return ListView(
              key: const ValueKey('ew-list'),
              padding: const EdgeInsets.all(16),
              children: [
                Text(l10n.ewIntro, style: muted),
                const SizedBox(height: 4),
                Text(switch (d.week) {
                  null => l10n.ewNoData,
                  < 4 => l10n.ewWeekEarly(d.week!),
                  _ => l10n.ewWeek(d.week!),
                }, style: muted),
                if (!d.enabled) ...[const SizedBox(height: 4), Text(l10n.alertsDisabled, key: const ValueKey('ew-disabled'))],
                const SizedBox(height: 12),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: USegmented<String?>(
                    showIcons: false,
                    selected: _tab,
                    onChanged: (v) => setState(() => _tab = v),
                    segments: [
                      USegment(key: const ValueKey('ew-tab-pending'), value: null, label: l10n.ewTabPending(of(null).length)),
                      USegment(key: const ValueKey('ew-tab-confirmed'), value: 'confirmed', label: l10n.ewTabConfirmed(confirmed)),
                      USegment(key: const ValueKey('ew-tab-excluded'), value: 'excluded', label: l10n.ewTabExcluded(of('excluded').length)),
                    ],
                  ),
                ),
                if (_tab == 'confirmed' && confirmed > 0) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: UButton(
                      key: const ValueKey('ew-export'),
                      icon: AppIcons.download,
                      label: Text(l10n.ewExport),
                      busy: _busy == '',
                      onPressed: _busy == null ? _export : null,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(l10n.ewExportHint, style: muted),
                ],
                const SizedBox(height: 12),
                if (shown.isEmpty)
                  EmptyView(
                    key: const ValueKey('ew-empty'),
                    icon: AppIcons.circleCheck,
                    kind: EmptyKind.ended,
                    message: switch (_tab) {
                      'confirmed' => l10n.ewEmptyConfirmed,
                      'excluded' => l10n.ewEmptyExcluded,
                      _ => l10n.ewEmptyPending,
                    },
                  ),
                for (final s in shown)
                  _StudentCard(
                    key: ValueKey('ew-${s.userId}'),
                    student: s,
                    busy: _busy != null,
                    onDecide: (decision) => _decide(s, decision),
                    onNote: () => _note(s),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _StudentCard extends StatelessWidget {
  const _StudentCard({super.key, required this.student, required this.busy, required this.onDecide, required this.onNote});

  final WarningStudent student;
  final bool busy;
  final ValueChanged<String?> onDecide;
  final VoidCallback onNote;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final muted = theme.textTheme.bodySmall?.copyWith(color: c.muted);
    final s = student;
    final id = s.userId;
    return UObjectCard(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.label, style: theme.textTheme.titleMedium),
                if (s.decidedByName != null && s.decidedAt != null)
                  Text(l10n.ewDecidedBy(s.decidedByName!, _date(l10n, s.decidedAt!)), style: muted),
                if (s.note != null) Text(s.note!),
                if (s.newRules.isNotEmpty)
                  Text(
                    l10n.ewNewRules(s.newRules.map((r) => _ruleLabel(l10n, r)).join(l10n.ewListSeparator)),
                    style: theme.textTheme.bodyMedium?.copyWith(color: c.danger),
                  ),
              ],
            ),
          ),
          for (final r in s.reasons)
            UExpander(
              key: ValueKey('ew-reason-$id-${r.rule}'),
              title: Text(_reasonText(l10n, r)),
              subtitle: Text(l10n.ewRecords(r.recordCount)),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(32, 0, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final record in r.records) Text(_recordText(l10n, record), style: theme.textTheme.bodyMedium),
                      if (r.recordCount > r.records.length) Text(l10n.ewMoreRecords(r.recordCount - r.records.length), style: muted),
                    ],
                  ),
                ),
              ],
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (s.decision == null) ...[
                  UButton(
                    key: ValueKey('ew-confirm-$id'),
                    compact: true,
                    label: Text(l10n.ewConfirm),
                    onPressed: busy ? null : () => onDecide('confirmed'),
                  ),
                  UButton.secondary(
                    key: ValueKey('ew-exclude-$id'),
                    compact: true,
                    label: Text(l10n.ewExclude),
                    onPressed: busy ? null : () => onDecide('excluded'),
                  ),
                ] else
                  UButton.secondary(
                    key: ValueKey('ew-undo-$id'),
                    compact: true,
                    label: Text(l10n.ewUndo),
                    onPressed: busy ? null : () => onDecide(null),
                  ),
                if (s.decision != 'excluded')
                  UButton.quiet(
                    key: ValueKey('ew-note-$id'),
                    compact: true,
                    label: Text(s.decision == null ? l10n.ewConfirmWithNote : l10n.ewEditNote),
                    onPressed: busy ? null : onNote,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The note for the tutor. Pops the text (empty = no note), or null when cancelled.
class _NoteDialog extends StatefulWidget {
  const _NoteDialog({required this.student});
  final WarningStudent student;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final _note = TextEditingController(text: widget.student.note ?? '');

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      title: Text(widget.student.label),
      scrollable: true,
      maxWidth: 480,
      content: UTextField(
        key: const ValueKey('ew-note-field'),
        controller: _note,
        label: l10n.ewNote,
        helper: l10n.ewNoteHelper,
        helperMaxLines: 3,
        maxLength: 500,
        maxLines: 3,
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('ew-note-save'),
          onPressed: () => Navigator.of(context).pop(_note.text.trim()),
          label: Text(widget.student.decision == null ? l10n.ewConfirm : l10n.save),
        ),
      ],
    );
  }
}
