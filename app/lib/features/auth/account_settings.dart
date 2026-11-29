import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';

/// S-AUTH-02: display name and (students) the default student number, saved with `PATCH /me`.
class ProfileSettings extends ConsumerStatefulWidget {
  const ProfileSettings({super.key, required this.me, this.showTitle = true});
  final SignedIn me;

  /// false where the page already carries the section's name (a phone's app bar).
  final bool showTitle;

  @override
  ConsumerState<ProfileSettings> createState() => _ProfileSettingsState();
}

class _ProfileSettingsState extends ConsumerState<ProfileSettings> {
  late final _name = TextEditingController(text: widget.me.displayName);
  late final _studentNo = TextEditingController(text: widget.me.defaultStudentNo ?? '');
  bool _busy = false;
  Object? _error;

  bool get _showStudentNo => widget.me.canJoinCourses;

  @override
  void dispose() {
    _name.dispose();
    _studentNo.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final me = widget.me;
    final name = _name.text.trim();
    final no = _studentNo.text.trim();
    final nameChanged = name != me.displayName;
    final noChanged = _showStudentNo && no != (me.defaultStudentNo ?? '');
    if (!nameChanged && !noChanged) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).profileSaved)));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final session = ref.read(sessionProvider);
      if (noChanged) {
        await session.updateMe(displayName: nameChanged ? name : null, defaultStudentNo: no.isEmpty ? null : no);
      } else {
        await session.updateMe(displayName: name);
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).profileSaved)));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showTitle) ...[Text(l10n.profileTitle, style: Theme.of(context).textTheme.titleMedium), const SizedBox(height: 8)],
          TextField(
            key: const ValueKey('profile-name'),
            controller: _name,
            enabled: !_busy,
            autofillHints: const [AutofillHints.name],
            decoration: InputDecoration(
              labelText: l10n.fieldDisplayName,
              errorText: ErrorCodeMapper.fieldError(l10n, _error, 'display_name'),
            ),
          ),
          if (_showStudentNo) ...[
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('profile-student-no'),
              controller: _studentNo,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: l10n.fieldDefaultStudentNo,
                helperText: l10n.defaultStudentNoHint,
                errorText: ErrorCodeMapper.fieldError(l10n, _error, 'default_student_no'),
              ),
            ),
          ],
          const SizedBox(height: 8),
          ErrorBanner(error: _error),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: SubmitButton(key: const ValueKey('profile-save'), label: l10n.profileSave, busy: _busy, onPressed: _save),
          ),
        ],
      ),
    );
  }
}

/// S-AUTH-02 / D-18: one switch per push kind; each change is saved right away and undone on failure.
class NotifySettings extends ConsumerStatefulWidget {
  const NotifySettings({super.key, required this.me, this.showTitle = true});
  final SignedIn me;

  /// false where the page already carries the section's name (a phone's app bar).
  final bool showTitle;

  @override
  ConsumerState<NotifySettings> createState() => _NotifySettingsState();
}

class _NotifySettingsState extends ConsumerState<NotifySettings> {
  /// Shown while a save is in flight (optimistic); null → the account's value.
  NotifyPrefs? _pending;

  Future<void> _toggle(String key, bool value) async {
    final before = _pending ?? widget.me.notifyPrefs;
    setState(() => _pending = before.withValue(key, value));
    try {
      await ref.read(sessionProvider).updateMe(notifyPrefs: {key: value});
      if (mounted) setState(() => _pending = null);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _pending = null);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ErrorCodeMapper.describe(context, e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final prefs = _pending ?? widget.me.notifyPrefs;
    String label(String key) => switch (key) {
      'announcement' => l10n.notifyAnnouncement,
      _ => l10n.notifyActivityOpen,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showTitle)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(l10n.notifyTitle, style: Theme.of(context).textTheme.titleMedium),
          ),
        for (final key in NotifyPrefs.keys)
          SwitchListTile(
            key: ValueKey('notify-$key'),
            title: Text(label(key)),
            value: prefs[key],
            onChanged: _pending == null ? (v) => _toggle(key, v) : null,
          ),
      ],
    );
  }
}
