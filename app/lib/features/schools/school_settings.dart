import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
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
    final choice = await showDialog<_Choice>(
      context: context,
      builder: (_) => _SchoolPickerDialog(selectedId: widget.me.school?.id),
    );
    if (choice == null || !mounted || choice.school?.id == widget.me.school?.id) return;
    await _save(choice.school);
  }

  Future<void> _save(SchoolRef? school) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider).updateMe(schoolId: school?.id);
      // Course JSON carries times derived from the owner's school table, and the home page lists today's courses.
      ref
        ..invalidate(coursesProvider)
        ..invalidate(archivedCoursesProvider)
        ..invalidate(homeProvider);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).schoolSaved)));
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
          Text(l10n.schoolNote, style: theme.textTheme.bodySmall),
          ListTile(
            key: const ValueKey('school-tile'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.school_outlined),
            title: Text(widget.me.school?.name ?? l10n.schoolNone),
            trailing: _busy
                ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.chevron_right),
            enabled: !_busy,
            onTap: _pick,
          ),
          if (fieldError != null)
            Text(
              fieldError,
              key: const ValueKey('school-error'),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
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
    return AlertDialog(
      title: Text(l10n.schoolPickerTitle),
      content: SizedBox(
        width: 360,
        child: schools.when(
          loading: () => const SizedBox(height: 96, child: Center(child: CircularProgressIndicator())),
          error: (e, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(ErrorCodeMapper.describe(context, e)),
              const SizedBox(height: 8),
              TextButton(onPressed: () => ref.invalidate(schoolsProvider), child: Text(l10n.retry)),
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
                  TextField(
                    key: const ValueKey('school-search'),
                    decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: l10n.schoolSearch),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      ListTile(
                        key: const ValueKey('school-option-none'),
                        title: Text(l10n.schoolPickerNone),
                        selected: widget.selectedId == null,
                        trailing: widget.selectedId == null ? const Icon(Icons.check) : null,
                        onTap: () => Navigator.of(context).pop(const _Choice(null)),
                      ),
                      for (final s in shown)
                        ListTile(
                          key: ValueKey('school-option-${s.id}'),
                          title: Text(s.name),
                          selected: s.id == widget.selectedId,
                          trailing: s.id == widget.selectedId ? const Icon(Icons.check) : null,
                          onTap: () => Navigator.of(context).pop(_Choice(s)),
                        ),
                      if (all.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(l10n.schoolsEmpty)),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel))],
    );
  }
}
