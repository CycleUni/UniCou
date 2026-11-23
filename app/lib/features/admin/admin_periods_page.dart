import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/skeleton.dart';
import '../courses/courses_repository.dart';
import '../periods/period_models.dart';
import '../periods/period_table_editor.dart';
import '../periods/periods_repository.dart';
import 'admin_scaffold.dart';

/// Why a school table was refused: inheriting courses whose meetings would fall outside it (`course_count`).
String? schoolPeriodsConflict(AppLocalizations l10n, AppError e) =>
    e.fields['periods'] == 'courses.validation.periodsMeetingOutOfRange' ? l10n.adminPeriodsConflict(e.courseCount ?? 0) : null;

/// School default class-period table (SDD §22.10, platform admin): courses and users without their own table
/// use it; resetting falls back to the built-in table.
class AdminPeriodsPage extends ConsumerStatefulWidget {
  const AdminPeriodsPage({super.key});

  @override
  ConsumerState<AdminPeriodsPage> createState() => _AdminPeriodsPageState();
}

class _AdminPeriodsPageState extends ConsumerState<AdminPeriodsPage> {
  bool _busy = false;
  Object? _error;

  /// Everyone inheriting the school table sees the change: the public table, course tables and (unless they
  /// have their own) the admin's own timetable rows.
  void _applied(SchoolPeriods s) {
    ref
      ..invalidate(adminSchoolPeriodsProvider)
      ..invalidate(schoolPeriodsProvider)
      ..invalidate(coursesProvider);
    final me = ref.read(authStateProvider);
    if (me is SignedIn && me.periods.source != PeriodSource.user) ref.read(authStateProvider.notifier).set(me.withPeriods(s.table));
  }

  Future<void> _edit(SchoolPeriods current) async {
    final l10n = AppLocalizations.of(context);
    final repo = ref.read(periodsRepositoryProvider);
    final saved = await showPeriodTableEditor(
      context,
      title: l10n.adminPeriodsTitle,
      note: l10n.adminPeriodsHint,
      initial: current.table.periods,
      templates: [PeriodTemplate(id: 'builtin', label: l10n.periodsFromBuiltin, load: () async => builtinPeriods)],
      errorNote: schoolPeriodsConflict,
      onSave: (periods) async => _applied(await repo.adminSet(periods)),
    );
    if (saved && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.periodsSaved)));
  }

  Future<void> _reset() async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.adminPeriodsReset, message: l10n.adminPeriodsResetConfirm)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _applied(await ref.read(periodsRepositoryProvider).adminReset());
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
    final e = _error;
    final conflict = e is AppError ? schoolPeriodsConflict(l10n, e) : null;
    return AdminScaffold(
      selected: 2,
      body: AsyncView<SchoolPeriods>(
        value: ref.watch(adminSchoolPeriodsProvider),
        loading: const SkeletonList(count: 2),
        onRetry: () => ref.invalidate(adminSchoolPeriodsProvider),
        describeError: ErrorCodeMapper.describe,
        data: (s) => ListView(
          key: const ValueKey('admin-periods'),
          padding: const EdgeInsets.all(16),
          children: [
            Text(l10n.adminPeriodsTitle, style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(l10n.adminPeriodsHint, style: theme.textTheme.bodySmall),
            if (s.updatedAt != null)
              Text(
                l10n.adminPeriodsUpdated(DateFormat('yyyy-MM-dd HH:mm').format(DateTime.fromMillisecondsSinceEpoch(s.updatedAt!))),
                style: theme.textTheme.bodySmall,
              ),
            PeriodTableOverview(table: s.table),
            if (conflict != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  conflict,
                  key: const ValueKey('admin-periods-conflict'),
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
                ),
              )
            else
              ErrorBanner(error: _error),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                if (s.table.source == PeriodSource.school)
                  TextButton(
                    key: const ValueKey('admin-periods-reset'),
                    onPressed: _busy ? null : _reset,
                    child: Text(l10n.adminPeriodsReset),
                  ),
                FilledButton.icon(
                  key: const ValueKey('admin-periods-edit'),
                  icon: const Icon(Icons.edit_calendar_outlined),
                  label: Text(l10n.adminPeriodsEdit),
                  onPressed: _busy ? null : () => _edit(s),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
