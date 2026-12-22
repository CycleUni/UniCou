import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import 'period_models.dart';
import 'period_table_editor.dart';
import 'periods_repository.dart';

/// Account page: the personal period table (SDD §22.10). It sets the rows of the user's own timetable and
/// serves as a template for course tables; it never changes a course's times.
class PersonalPeriodsSection extends ConsumerStatefulWidget {
  const PersonalPeriodsSection({super.key, required this.me, this.showTitle = true});
  final SignedIn me;

  /// false where the page already carries the section's name (a phone's app bar).
  final bool showTitle;

  @override
  ConsumerState<PersonalPeriodsSection> createState() => _PersonalPeriodsSectionState();
}

class _PersonalPeriodsSectionState extends ConsumerState<PersonalPeriodsSection> {
  bool _busy = false;
  Object? _error;

  void _apply(PeriodTable table) {
    final me = ref.read(authStateProvider);
    if (me is SignedIn) ref.read(authStateProvider.notifier).set(me.withPeriods(table));
  }

  Future<void> _customise() async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(periodsRepositoryProvider);
    final toast = UToaster.of(context);
    final saved = await showPeriodTableEditor(
      context,
      title: l10n.myPeriodsTitle,
      note: l10n.myPeriodsNote,
      initial: widget.me.periods.periods,
      templates: [
        PeriodTemplate(
          id: 'school',
          label: l10n.periodsFromSchool,
          load: () async => (await repo.school(schoolId: widget.me.school?.id)).periods,
        ),
      ],
      onSave: (periods) async {
        final table = await repo.setMine(periods);
        if (mounted) _apply(table);
      },
    );
    if (saved && mounted) toast.show(l10n.periodsSaved);
  }

  Future<void> _reset() async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.myPeriodsReset, message: l10n.myPeriodsResetConfirm)) return;
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final table = await ref.read(periodsRepositoryProvider).resetMine();
      if (!mounted) return;
      _apply(table);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final table = widget.me.periods;
    return Padding(
      key: const ValueKey('my-periods'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showTitle) ...[Text(l10n.myPeriodsTitle, style: theme.textTheme.titleMedium), const SizedBox(height: 4)],
          Text(l10n.myPeriodsNote, style: theme.textTheme.bodyMedium),
          PeriodTableOverview(table: table),
          ErrorBanner(error: _error),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              if (table.source == PeriodSource.user)
                UButton.quiet(key: const ValueKey('my-periods-reset'), onPressed: _busy ? null : _reset, label: Text(l10n.myPeriodsReset)),
              UButton.secondary(
                key: const ValueKey('my-periods-edit'),
                icon: AppIcons.calendarCog,
                label: Text(l10n.myPeriodsCustomize),
                onPressed: _busy ? null : _customise,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
