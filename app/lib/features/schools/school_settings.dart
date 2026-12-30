import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../courses/courses_repository.dart';
import '../home/home_repository.dart';
import 'schools_repository.dart';

/// Account page: the school the user belongs to (docs/04-admin.md §4.3), saved with `PATCH /me {school_id}`.
/// It chooses the school-level period table behind the user's own timetable; a teacher's courses use the table
/// of the teacher's school. Optional: "none" falls back to the platform default.
class SchoolSettings extends ConsumerStatefulWidget {
  const SchoolSettings({super.key, required this.me, this.showTitle = true});
  final SignedIn me;

  /// false where the page already carries the section's name (a phone's app bar).
  final bool showTitle;

  @override
  ConsumerState<SchoolSettings> createState() => _SchoolSettingsState();
}

/// Wraps the choice so that "none" (a null school) differs from a dismissed dialog (no result at all).
class _Choice {
  const _Choice(this.school);
  final SchoolRef? school;
}

class _SchoolSettingsState extends ConsumerState<SchoolSettings> {
  bool _busy = false;
  Object? _error;

  Future<void> _pick() async {
    final choice = await showUDialog<_Choice>(
      context: context,
      builder: (_) => _SchoolPickerDialog(selectedId: widget.me.school?.id),
    );
    if (choice == null || !mounted || choice.school?.id == widget.me.school?.id) return;
    await _save(choice.school);
  }

  Future<void> _save(SchoolRef? school) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final toast = UToaster.of(context);
    final saved = AppLocalizations.of(context).schoolSaved;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider).updateMe(schoolId: school?.id);
      // Course JSON carries times derived from the owner's school table, and the home page lists today's courses.
      container
        ..invalidate(coursesProvider)
        ..invalidate(archivedCoursesProvider)
        ..invalidate(homeProvider);
      if (mounted) toast.show(saved);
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
    final fieldError = ErrorCodeMapper.fieldError(l10n, _error, 'school_id');
    return Padding(
      key: const ValueKey('school-settings'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showTitle) ...[Text(l10n.schoolTitle, style: theme.textTheme.titleMedium), const SizedBox(height: 4)],
          // Advice on choosing one: nothing to say to a person who cannot.
          if (!widget.me.schoolManaged) ...[Text(l10n.schoolNote, style: theme.textTheme.bodyMedium), const SizedBox(height: 12)],
          // A UObjectRow like the other account objects (the parent already carries the 16px inset),
          // not a bare URow: same raised ground, radius and hover frame as its neighbours.
          UObjectRow(
            key: const ValueKey('school-tile'),
            leading: const Icon(AppIcons.landmark),
            title: Text(widget.me.school?.name ?? l10n.schoolNone),
            trailing: _busy
                ? const USpinner(size: 20, strokeWidth: 2)
                : widget.me.schoolManaged
                ? null
                : const Icon(AppIcons.chevronRight),
            enabled: !_busy,
            onTap: widget.me.schoolManaged ? null : _pick,
          ),
          if (fieldError != null)
            Text(
              fieldError,
              key: const ValueKey('school-error'),
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
            ),
          // Field errors are shown above; everything else (offline, 5xx…) goes into the banner.
          if (fieldError == null) ErrorBanner(error: _error),
        ],
      ),
    );
  }
}

class _SchoolPickerDialog extends ConsumerStatefulWidget {
  const _SchoolPickerDialog({required this.selectedId});
  final String? selectedId;

  @override
  ConsumerState<_SchoolPickerDialog> createState() => _SchoolPickerDialogState();
}

class _SchoolPickerDialogState extends ConsumerState<_SchoolPickerDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final schools = ref.watch(schoolsProvider);
    return UDialog(
      title: Text(l10n.schoolPickerTitle),
      content: SizedBox(
        width: 360,
        child: schools.when(
          loading: () => const SizedBox(height: 96, child: Center(child: USpinner())),
          error: (e, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(ErrorCodeMapper.describe(context, e)),
              const SizedBox(height: 8),
              UButton.quiet(onPressed: () => ref.invalidate(schoolsProvider), label: Text(l10n.retry)),
            ],
          ),
          data: (all) {
            final q = _query.trim().toLowerCase();
            final shown = q.isEmpty ? all : all.where((s) => s.name.toLowerCase().contains(q)).toList();
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (all.length > 8)
                  UTextField(
                    key: const ValueKey('school-search'),
                    prefixIcon: AppIcons.search,
                    hint: l10n.schoolSearch,
                    onChanged: (v) => setState(() => _query = v),
                  ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(top: 12),
                    children: [
                      UObjectRow(
                        key: const ValueKey('school-option-none'),
                        title: Text(l10n.schoolPickerNone),
                        selected: widget.selectedId == null,
                        trailing: widget.selectedId == null ? const Icon(AppIcons.check) : null,
                        onTap: () => Navigator.of(context).pop(const _Choice(null)),
                      ),
                      for (final s in shown) ...[
                        const SizedBox(height: 12),
                        UObjectRow(
                          key: ValueKey('school-option-${s.id}'),
                          title: Text(s.name),
                          selected: s.id == widget.selectedId,
                          trailing: s.id == widget.selectedId ? const Icon(AppIcons.check) : null,
                          onTap: () => Navigator.of(context).pop(_Choice(s)),
                        ),
                      ],
                      if (all.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(l10n.schoolsEmpty)),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
      actions: [UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel))],
    );
  }
}
