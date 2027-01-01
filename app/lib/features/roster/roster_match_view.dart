import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import 'roster_name_edit.dart';
import 'roster_repository.dart';

/// Preview of a list that only has student numbers (SDD §22.88). Rows whose number and name both agree start selected;
/// a different name is for staff to judge, so it does not.
class RosterMatchView extends StatefulWidget {
  const RosterMatchView({
    super.key,
    required this.preview,
    required this.busy,
    required this.onRestart,
    required this.onConfirm,
    required this.kept,
    required this.onKeep,
    this.fileName,
    this.error,
    this.onEditName,
    this.corrected = const {},
  });

  final ImportPreview preview;
  final String? fileName;
  final bool busy;
  final Object? error;
  final VoidCallback onRestart;
  final void Function(List<String> userIds) onConfirm;

  /// The course has kept this list for students who join later (SDD §22.89); [onKeep] keeps it.
  final bool kept;
  final VoidCallback onKeep;

  /// Corrects an unreadable name; null when the preview cannot be edited. The new [preview] replaces the old in place.
  final Future<void> Function(ImportRow row)? onEditName;

  /// Lines whose name was corrected here.
  final Set<int> corrected;

  @override
  State<RosterMatchView> createState() => _RosterMatchViewState();
}

/// What staff have to look at comes first.
const _order = ['name_differs', 'confirm', 'conflict', 'error', 'not_joined', 'matched'];

/// Staff can tick this member.
bool _open(ImportRow r) => r.userId != null && (r.status == 'confirm' || r.status == 'name_differs');

class _RosterMatchViewState extends State<RosterMatchView> {
  late List<ImportRow> _rows;
  late Set<String> _chosen;
  late Set<String> _differs;
  late Set<String> _noNames;

  @override
  void initState() {
    super.initState();
    _read();
    _chosen = {
      for (final r in widget.preview.rows)
        if (_startsChosen(r)) ?r.userId,
    };
  }

  /// A corrected name brings a new preview: a tick stays where the row can still be ticked and says the same, any other
  /// row starts as it would in a first preview.
  @override
  void didUpdateWidget(RosterMatchView old) {
    super.didUpdateWidget(old);
    if (identical(old.preview, widget.preview)) return;
    final before = {
      for (final r in old.preview.rows)
        if (_open(r)) r.userId!: (r.status, r.noName),
    };
    _read();
    _chosen = {
      for (final r in widget.preview.rows)
        if (_open(r) && (before[r.userId] == (r.status, r.noName) ? _chosen.contains(r.userId) : _startsChosen(r))) r.userId!,
    };
  }

  static bool _startsChosen(ImportRow r) => r.status == 'confirm' && !r.noName;

  void _read() {
    final rows = widget.preview.rows;
    _rows = [
      ...rows.where((r) => r.status == 'name_differs' && !r.noName),
      ...rows.where((r) => r.noName),
      ...rows.where((r) => r.status == 'confirm' && !r.noName),
      for (final s in const ['conflict', 'error', 'not_joined', 'matched']) ...rows.where((r) => r.status == s && !r.noName),
      ...rows.where((r) => !_order.contains(r.status) && !r.noName),
    ];
    _differs = {
      for (final r in rows)
        if (r.status == 'name_differs' && !r.noName) ?r.userId,
    };
    _noNames = {
      for (final r in rows)
        if (r.noName && _open(r)) r.userId!,
    };
  }

  void _set(Iterable<String> ids, bool on) => setState(() => on ? _chosen.addAll(ids) : _chosen.removeAll(ids));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final p = widget.preview;
    final s = p.summary;
    final errors = s['errors'] ?? 0;
    final conflicts = s['conflicts'] ?? 0;
    final noName = s['no_name'] ?? p.rows.where((r) => r.noName).length;
    final unclear = p.rows.where((r) => r.nameUnclear).length;
    final enabled = !widget.busy;
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              itemCount: _rows.length + 1,
              itemBuilder: (context, i) => i > 0
                  ? Padding(padding: const EdgeInsets.only(bottom: 12), child: _row(l10n, _rows[i - 1], enabled))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          liveRegion: true,
                          child: UCard(
                            key: const ValueKey('match-banner'),
                            color: context.appColors.cautionSoft,
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(AppIcons.circleAlert, size: 18, color: context.appColors.onCautionSoft),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(l10n.matchBanner, style: TextStyle(color: context.appColors.onCautionSoft)),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (widget.fileName != null) ...[
                          Text(widget.fileName!, style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: 8),
                        ],
                        Wrap(
                          key: const ValueKey('match-summary'),
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            PaperTag(l10n.importTotal(s['total'] ?? 0)),
                            PaperTag(l10n.matchTotalConfirm(s['confirm'] ?? 0)),
                            PaperTag(l10n.matchTotalNameDiffers(s['name_differs'] ?? 0)),
                            if (noName > 0) PaperTag(l10n.matchTotalNoName(noName), key: const ValueKey('match-total-no-name')),
                            PaperTag(l10n.matchTotalMatched(s['matched'] ?? 0)),
                            PaperTag(l10n.matchTotalNotJoined(s['not_joined'] ?? 0)),
                            if (conflicts > 0)
                              PaperTag(l10n.matchTotalConflicts(conflicts), variant: PaperTagVariant.brick, icon: AppIcons.circleAlert),
                            if (errors > 0) PaperTag(l10n.importErrors(errors), variant: PaperTagVariant.brick),
                          ],
                        ),
                        if (errors > 0) ...[const SizedBox(height: 8), Text(l10n.importErrorsSkipped)],
                        if (p.source == 'chihlee') ...[const SizedBox(height: 8), Text(l10n.importFromChihlee)],
                        if (p.source == 'zuvio_attendance') ...[const SizedBox(height: 8), Text(l10n.importFromZuvio)],
                        if (unclear > 0) ...[
                          const SizedBox(height: 8),
                          Text(
                            (widget.onEditName == null ? l10n.importUnclearNames : l10n.importUnclearNamesHere)(unclear),
                            key: const ValueKey('import-unclear-names'),
                          ),
                        ],
                        if (_rows.any((r) => !r.isError)) _keepCard(l10n, enabled),
                        if (p.missing.isNotEmpty)
                          UExpander(
                            key: const ValueKey('import-missing'),
                            title: Text(l10n.importMissing(p.missing.length)),
                            subtitle: Text(l10n.matchMissingNote),
                            children: [for (final m in p.missing) URow(dense: true, title: Text(m.label))],
                          ),
                        if (p.groups.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(l10n.importGroupsTitle, style: Theme.of(context).textTheme.titleSmall),
                          const SizedBox(height: 4),
                          Wrap(
                            key: const ValueKey('import-groups'),
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final g in p.groups)
                                PaperTag(
                                  [l10n.importGroupChip(g.name, g.rows), if (!g.exists) l10n.importGroupNew].join(' · '),
                                  icon: g.exists ? null : AppIcons.plus,
                                ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 12),
                        if (_differs.length > 1)
                          UCheckRow(
                            key: const ValueKey('match-select-differs'),
                            title: Text(l10n.matchSelectDiffers(_differs.length)),
                            value: _chosen.containsAll(_differs),
                            onChanged: enabled ? (v) => _set(_differs, v) : null,
                          ),
                        if (_noNames.length > 1)
                          UCheckRow(
                            key: const ValueKey('match-select-no-name'),
                            title: Text(l10n.matchSelectNoName(_noNames.length)),
                            value: _chosen.containsAll(_noNames),
                            onChanged: enabled ? (v) => _set(_noNames, v) : null,
                          ),
                      ],
                    ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ErrorBanner(error: widget.error),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    UButton.quiet(onPressed: enabled ? widget.onRestart : null, label: Text(l10n.importChooseAnother)),
                    SubmitButton(
                      key: const ValueKey('confirm-numbers'),
                      label: _chosen.isEmpty && p.groups.isNotEmpty ? l10n.matchGroupsButton : l10n.matchConfirmButton(_chosen.length),
                      busy: widget.busy,
                      onPressed: _chosen.isEmpty && p.groups.isEmpty ? null : () => widget.onConfirm(_chosen.toList()),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Its own action, not part of confirming: a list imported before anyone joined has nobody to confirm.
  Widget _keepCard(AppLocalizations l10n, bool enabled) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: UCard(
      key: const ValueKey('keep-roster-card'),
      padding: const EdgeInsets.all(12),
      child: Semantics(
        liveRegion: true,
        child: widget.kept
            ? Row(
                children: [
                  const Icon(AppIcons.circleCheck, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(l10n.savedRosterKept)),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.savedRosterKeepNote),
                  const SizedBox(height: 8),
                  UButton.secondary(
                    key: const ValueKey('keep-roster'),
                    onPressed: enabled ? widget.onKeep : null,
                    label: Text(l10n.savedRosterKeep),
                  ),
                ],
              ),
      ),
    ),
  );

  Widget _row(AppLocalizations l10n, ImportRow r, bool enabled) {
    final scheme = Theme.of(context).colorScheme;
    final id = r.userId;
    final title = Text([?r.studentNo, if (r.name != null && r.name!.isNotEmpty) r.name!, ?r.group].join(' · '));
    final statusText = r.noName
        ? l10n.matchStatusNoName
        : switch (r.status) {
            'matched' => l10n.matchStatusMatched,
            'confirm' => l10n.matchStatusConfirm,
            'name_differs' => l10n.matchStatusNameDiffers(r.displayName ?? ''),
            'conflict' => l10n.matchStatusConflict,
            'not_joined' => l10n.matchStatusNotJoined,
            _ => r.status,
          };
    final account = [if (r.noName && (r.displayName ?? '').isNotEmpty) r.displayName!, if (r.email.isNotEmpty) r.email].join(' · ');
    final detail = Text(
      r.isError
          ? ErrorCodeMapper.field(l10n, r.error ?? '')
          : [statusText, if (account.isNotEmpty) account, if (r.nameUnclear) l10n.importNameUnclear].join('\n'),
      style: r.isError ? TextStyle(color: scheme.error) : null,
    );
    return UObjectCard(
      key: ValueKey('match-row-${r.line}'),
      frame: r.isError ? scheme.error : null,
      child: UnclearNameRow(
        row: r,
        busy: widget.busy,
        onEdit: widget.onEditName,
        corrected: widget.corrected.contains(r.line),
        child: _open(r)
            ? UCheckRow(title: title, subtitle: detail, value: _chosen.contains(id), onChanged: enabled ? (v) => _set([id!], v) : null)
            : URow(title: title, subtitle: detail),
      ),
    );
  }
}
