import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/error_view.dart';
import '../attendance/attendance_labels.dart' show dateTime, isoDate;
import '../courses/meetings_editor.dart' show meetingLabel;
import 'personal_timetable.dart';

/// "Deleted and edited classes" (`GET /me/timetable/history`): the hand-added classes deleted or edited in the last 30 days, by hand or
/// by an AI tool, each of which can be put back.
Future<void> showTimetableHistory(BuildContext context) => showUSheet<void>(context: context, builder: (_) => const _HistorySheet());

class _HistorySheet extends ConsumerStatefulWidget {
  const _HistorySheet();

  @override
  ConsumerState<_HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends ConsumerState<_HistorySheet> {
  List<TimetableVersion>? _versions;
  Object? _error;

  /// The version being put back.
  String? _busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final found = await ref.read(personalTimetableRepositoryProvider).history();
      if (mounted) {
        setState(() {
          _versions = found;
          _error = null;
        });
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _restore(TimetableVersion v) async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    final repo = ref.read(personalTimetableRepositoryProvider);
    final when = meetingLabel(l10n, v.entry.meeting);
    final ok = await confirm(
      context,
      title: l10n.ttHistoryRestore,
      message: v.deleted ? l10n.ttHistoryRestoreDeleted(v.entry.title, when) : l10n.ttHistoryRestoreEdited(v.entry.title, when),
      confirmLabel: l10n.ttHistoryRestore,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = v.id);
    try {
      await repo.restore(v.id);
      container.invalidate(personalTimetableProvider);
      toast.showSuccess(l10n.ttHistoryRestored(v.entry.title));
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      final gone = e is AppError && e.status == 404;
      if (gone) container.invalidate(personalTimetableProvider);
      toast.showError(l10n, e, message: gone ? l10n.ttHistoryGone : personalEntryError(l10n, e));
      if (gone && mounted) await _load();
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final quiet = text.bodySmall!.copyWith(color: context.appColors.muted);
    final versions = _versions;
    return ListView(
      key: const ValueKey('timetable-history'),
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      children: [
        Semantics(header: true, child: Text(l10n.ttHistoryTitle, style: text.titleLarge)),
        const SizedBox(height: 4),
        Text(l10n.ttHistoryHint, style: quiet),
        const SizedBox(height: 8),
        if (versions == null)
          _error == null
              ? const Padding(padding: EdgeInsets.all(24), child: ULoading())
              : ErrorView(
                  error: _error!,
                  describe: ErrorCodeMapper.describe,
                  onRetry: () {
                    setState(() => _error = null);
                    _load();
                  },
                )
        else if (versions.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(l10n.ttHistoryEmpty, key: const ValueKey('timetable-history-empty')),
          )
        else
          for (final (i, v) in versions.indexed) ...[
            if (i > 0) const RuleDivider(),
            Padding(
              key: ValueKey('timetable-version-${v.id}'),
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(v.entry.title, style: text.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    [
                      meetingLabel(l10n, v.entry.meeting),
                      for (final s in [v.entry.meeting.location, v.entry.teacher])
                        if (s != null && s.isNotEmpty) s,
                    ].join(' · '),
                    style: text.bodyMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      v.deleted ? l10n.ttHistoryDeletedAt(dateTime(v.removedAt)) : l10n.ttHistoryEditedAt(dateTime(v.removedAt)),
                      l10n.ttHistoryUntil(isoDate(DateTime.fromMillisecondsSinceEpoch(v.restorableUntil))),
                    ].join(' · '),
                    style: quiet,
                  ),
                  const SizedBox(height: 4),
                  UButton.secondary(
                    key: ValueKey('timetable-restore-${v.id}'),
                    compact: true,
                    busy: _busy == v.id,
                    icon: AppIcons.rotateCcw,
                    onPressed: _busy != null ? null : () => _restore(v),
                    label: Text(l10n.ttHistoryRestore),
                  ),
                ],
              ),
            ),
          ],
      ],
    );
  }
}
