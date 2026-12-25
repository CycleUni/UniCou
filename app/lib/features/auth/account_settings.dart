import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/push/push_messaging.dart';
import '../../core/push/push_service.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/auth/account_pages.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import '../friends/friends_repository.dart';
import '../friends/site_base.dart';
import '../notifications/notifications_repository.dart';
import '../safety/safety_widgets.dart';
import 'data_export.dart';

/// S-AUTH-02: display name and (students) the default student number, saved with `PATCH /me`. With UniAuth accounts
/// (an account center in `GET /config`) the name is changed there: the field is read-only and links to it.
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

  /// The account center (`GET /config`), as last built; empty when the name is changed here.
  String _center = '';

  bool get _showStudentNo => widget.me.canJoinCourses;

  /// The account changed underneath (an AI tool's change taken back): a field nobody typed in follows.
  @override
  void didUpdateWidget(ProfileSettings old) {
    super.didUpdateWidget(old);
    void follow(TextEditingController c, String was, String now) {
      if (was != now && c.text == was) c.text = now;
    }

    follow(_name, old.me.displayName, widget.me.displayName);
    follow(_studentNo, old.me.defaultStudentNo ?? '', widget.me.defaultStudentNo ?? '');
  }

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
    final nameChanged = _center.isEmpty && name != me.displayName;
    final noChanged = _showStudentNo && no != (me.defaultStudentNo ?? '');
    if (!nameChanged && !noChanged) {
      showToast(context, AppLocalizations.of(context).profileSaved);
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
      if (mounted) showToast(context, AppLocalizations.of(context).profileSaved);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final center = _center = ref.watch(appConfigProvider).accountCenterUrl;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showTitle) ...[Text(l10n.profileTitle, style: Theme.of(context).textTheme.titleMedium), const SizedBox(height: 8)],
          // Said once for the page: the name below, and the username under it once there is one, are read-only here.
          if (center.isNotEmpty) ...[
            UObjectRow(
              key: const ValueKey('profile-account-center'),
              leading: const Icon(AppIcons.circleUser),
              title: Text(l10n.accountCenterManage),
              subtitle: Text(widget.me.username == null ? l10n.profileNameInAccountCenter : l10n.profileNamesInAccountCenter),
              onTap: () => openAccountPage(context, ref, center),
            ),
            const SizedBox(height: 16),
          ],
          UTextField(
            key: const ValueKey('profile-name'),
            controller: _name,
            enabled: !_busy,
            readOnly: center.isNotEmpty,
            autofillHints: const [AutofillHints.name],
            label: l10n.fieldDisplayName,
            error: ErrorCodeMapper.fieldError(l10n, _error, 'display_name'),
          ),
          if (_showStudentNo) ...[
            const SizedBox(height: 8),
            UTextField(
              key: const ValueKey('profile-student-no'),
              controller: _studentNo,
              enabled: !_busy,
              label: l10n.fieldDefaultStudentNo,
              helper: l10n.defaultStudentNoHint,
              error: ErrorCodeMapper.fieldError(l10n, _error, 'default_student_no'),
            ),
          ],
          const SizedBox(height: 8),
          ErrorBanner(error: _error),
          // Only where something here can be changed: the name is kept in the account center (read-only here, like the
          // username), so without the student number field there is nothing to save.
          if (center.isEmpty || _showStudentNo) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: SubmitButton(key: const ValueKey('profile-save'), label: l10n.profileSave, busy: _busy, onPressed: _save),
            ),
          ],
        ],
      ),
    );
  }
}

/// S-AUTH-02 / D-18: the master push switch (`GET|PUT /notifications/preferences`) over one
/// switch per push kind; each change is saved right away and undone on failure. Turning the
/// master switch off stops push delivery and disables the kind switches without clearing them;
/// notices are still kept in the notification center.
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

  bool _savingPush = false;

  Future<void> _togglePush(bool value) async {
    setState(() => _savingPush = true);
    try {
      await ref.read(pushEnabledProvider(widget.me.userId).notifier).setEnabled(value);
    } on Object catch (e) {
      if (mounted) showToast(context, ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _savingPush = false);
    }
  }

  Future<void> _toggle(String key, bool value) async {
    final before = _pending ?? widget.me.notifyPrefs;
    setState(() => _pending = before.withValue(key, value));
    try {
      await ref.read(sessionProvider).updateMe(notifyPrefs: {key: value});
      if (mounted) setState(() => _pending = null);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _pending = null);
      showToast(context, ErrorCodeMapper.describe(context, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final prefs = _pending ?? widget.me.notifyPrefs;
    final push = ref.watch(pushEnabledProvider(widget.me.userId));
    final pushEnabled = push.value ?? true;
    String label(String key) => switch (key) {
      'announcement' => l10n.notifyAnnouncement,
      'exam_makeup' => l10n.notifyExamMakeup,
      'score_change' => l10n.notifyScoreChange,
      'teacher_application' => l10n.notifyTeacherApplication,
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
        USwitchRow(
          key: const ValueKey('notify-push-enabled'),
          title: Text(l10n.notifyPushEnabled),
          subtitle: Text(l10n.notifyPushEnabledHint),
          value: pushEnabled,
          onChanged: _savingPush || push.isLoading ? null : (v) => _togglePush(v),
        ),
        if (ref.watch(pushServiceProvider).webPushAvailable) const WebPushRow(),
        // The teacher application result only concerns students (a teacher has nothing to apply for).
        for (final key in NotifyPrefs.keys)
          if (key != 'teacher_application' || widget.me.role == GlobalRole.student)
            USwitchRow(
              key: ValueKey('notify-$key'),
              title: Text(label(key)),
              value: prefs[key],
              onChanged: _pending == null && pushEnabled ? (v) => _toggle(key, v) : null,
            ),
      ],
    );
  }
}

/// Web App only: turns on notifications for this browser. A browser asks for the permission only in answer to a click,
/// so this button is where it happens (the phone apps ask right after sign-in); the token is registered right after.
class WebPushRow extends ConsumerStatefulWidget {
  const WebPushRow({super.key});

  @override
  ConsumerState<WebPushRow> createState() => _WebPushRowState();
}

class _WebPushRowState extends ConsumerState<WebPushRow> {
  PushPermission? _state;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_read());
  }

  Future<void> _read() async {
    final s = await ref.read(pushServiceProvider).permissionState();
    if (mounted) setState(() => _state = s);
  }

  Future<void> _enable() async {
    setState(() => _busy = true);
    final ok = await ref.read(pushServiceProvider).enableWeb();
    if (!mounted) return;
    setState(() => _busy = false);
    await _read();
    if (!mounted) return;
    if (!ok && _state != PushPermission.denied) showToast(context, AppLocalizations.of(context).webPushFailed);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final state = _state;
    if (state == null) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('web-push'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.webPushTitle, style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          switch (state) {
            PushPermission.granted => Text(l10n.webPushOn, key: const ValueKey('web-push-on'), style: theme.textTheme.bodyMedium),
            PushPermission.denied => Text(
              l10n.webPushBlocked,
              key: const ValueKey('web-push-blocked'),
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
            ),
            PushPermission.undetermined => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.webPushHelp, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 8),
                UButton.secondary(
                  key: const ValueKey('web-push-enable'),
                  compact: true,
                  onPressed: _busy ? null : () => unawaited(_enable()),
                  label: Text(l10n.webPushEnable),
                ),
              ],
            ),
          },
        ],
      ),
    );
  }
}

/// `@username` (SDD §22.13): the name in the share link `<site>/@username`. Checked here with the server's rules;
/// taken and reserved names come back from `PATCH /me`. Empty clears it.
class UsernameSettings extends ConsumerStatefulWidget {
  const UsernameSettings({super.key, required this.me, this.showTitle = true});
  final SignedIn me;
  final bool showTitle;

  @override
  ConsumerState<UsernameSettings> createState() => _UsernameSettingsState();
}

class _UsernameSettingsState extends ConsumerState<UsernameSettings> {
  late final _name = TextEditingController(text: widget.me.username ?? '');
  bool _busy = false;
  Object? _error;
  bool _checked = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String get _value => normaliseUsername(_name.text);

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final value = _value;
    setState(() => _checked = true);
    if (value.isNotEmpty && !isValidUsername(value)) return;
    if (value == (widget.me.username ?? '')) {
      showToast(context, l10n.usernameSaved);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sessionProvider).updateMe(username: value.isEmpty ? null : value);
      _name.text = value;
      if (mounted) showToast(context, l10n.usernameSaved);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _fieldError(AppLocalizations l10n) {
    final e = _error;
    if (e is AppError && (e.code == 'users.errUsernameTaken' || e.code == 'users.errUsernameReserved')) {
      return ErrorCodeMapper.message(l10n, e.code);
    }
    final server = ErrorCodeMapper.fieldError(l10n, e, 'username');
    if (server != null) return server;
    final v = _value;
    return _checked && v.isNotEmpty && !isValidUsername(v) ? ErrorCodeMapper.field(l10n, 'users.validation.usernameFormat') : null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final current = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.username : null));
    final fieldError = _fieldError(l10n);
    final center = ref.watch(appConfigProvider).accountCenterUrl; // the username is kept there, like the name
    // The first one is typed here; once it exists, changing it is the account center's.
    final managed = center.isNotEmpty && current != null;
    final link = current == null ? null : profileLink(ref.watch(siteBaseProvider), current).toString();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // With an account center it is one more line of the profile above; its label is enough.
          if (widget.showTitle && center.isEmpty) ...[
            Text(l10n.usernameTitle, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
          ],
          UTextField(
            key: const ValueKey('username-field'),
            controller: _name,
            enabled: !_busy,
            readOnly: managed,
            autocorrect: false,
            enableSuggestions: false,
            maxLength: usernameMax + 1,
            showCounter: false,
            prefixText: '@',
            label: l10n.usernameTitle,
            helper: center.isEmpty
                ? l10n.usernameHelper
                : managed
                ? null // said once, above the name (ProfileSettings)
                : l10n.usernameFirstHint,
            error: fieldError,
            onChanged: (_) => setState(() {
              _error = null;
            }),
            onSubmitted: (_) => _save(),
          ),
          if (fieldError == null) ErrorBanner(error: _error),
          if (link != null) ...[
            const SizedBox(height: 12),
            UObjectRow(
              key: const ValueKey('username-link'),
              leading: const Icon(AppIcons.link),
              title: Text(l10n.usernameLink),
              subtitle: Text(link),
              trailing: UIconButton(
                tooltip: l10n.friendsCopyLink,
                icon: AppIcons.copy,
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: link));
                  showToast(context, l10n.copied);
                },
              ),
            ),
          ],
          if (!managed) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: SubmitButton(key: const ValueKey('username-save'), label: l10n.save, busy: _busy, onPressed: _save),
            ),
          ],
        ],
      ),
    );
  }
}

/// Privacy (SDD §22.13): who sees my week, and whether my link takes friend requests. Saved at once, undone on failure.
class PrivacySettings extends ConsumerStatefulWidget {
  const PrivacySettings({super.key, required this.me, this.showTitle = true});
  final SignedIn me;
  final bool showTitle;

  @override
  ConsumerState<PrivacySettings> createState() => _PrivacySettingsState();
}

class _PrivacySettingsState extends ConsumerState<PrivacySettings> {
  TimetableVisibility? _visibility;
  bool? _open;

  Future<void> _save({TimetableVisibility? visibility, bool? open}) async {
    setState(() {
      _visibility = visibility ?? _visibility;
      _open = open ?? _open;
    });
    try {
      await ref.read(sessionProvider).updateMe(timetableVisibility: visibility, friendRequestsOpen: open);
    } on Object catch (e) {
      if (mounted) showToast(context, ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) {
        setState(() {
          _visibility = null;
          _open = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final visibility = _visibility ?? widget.me.timetableVisibility;
    final open = _open ?? widget.me.friendRequestsOpen;
    final saving = _visibility != null || _open != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showTitle)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(l10n.privacyTitle, style: theme.textTheme.titleMedium),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(l10n.privacyTimetable, style: theme.textTheme.titleSmall),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: USegmented<TimetableVisibility>(
            key: const ValueKey('privacy-visibility'),
            expand: true,
            segments: [
              USegment(key: const ValueKey('privacy-private'), value: TimetableVisibility.private, label: l10n.visibilityPrivate),
              USegment(key: const ValueKey('privacy-friends'), value: TimetableVisibility.friends, label: l10n.visibilityFriends),
              USegment(key: const ValueKey('privacy-public'), value: TimetableVisibility.public, label: l10n.visibilityPublic),
            ],
            selected: visibility,
            onChanged: saving ? null : (v) => v == visibility ? null : _save(visibility: v),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
          child: Text(
            switch (visibility) {
              TimetableVisibility.private => l10n.visibilityHelpPrivate,
              TimetableVisibility.friends => l10n.visibilityHelpFriends,
              TimetableVisibility.public => l10n.visibilityHelpPublic,
            },
            key: const ValueKey('privacy-visibility-help'),
            style: theme.textTheme.bodyMedium?.copyWith(color: c.muted),
          ),
        ),
        USwitchRow(
          key: const ValueKey('privacy-requests-open'),
          title: Text(l10n.privacyRequestsOpen),
          subtitle: Text(open ? l10n.privacyRequestsOpenOn : l10n.privacyRequestsOpenOff),
          value: open,
          onChanged: saving ? null : (v) => _save(open: v),
        ),
        const SizedBox(height: 12),
        // Both rows are UObjectRows at the same level: same 16px page inset (DataExportRow carries
        // its own) and the 12px object gap, so neither reads wider or plainer than the other.
        const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: BlockedUsersRow()),
        const DataExportRow(),
      ],
    );
  }
}
