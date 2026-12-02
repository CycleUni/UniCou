import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/widgets/confirm_dialog.dart';
import 'course_models.dart';
import 'courses_repository.dart';

/// Join code (T-CRS-03): show, copy, show full screen, reset, enable / disable. Used by the settings tab
/// and the "invite students" sheet that the course title bar opens (like Google Classroom's class code).
class JoinCodeCard extends ConsumerStatefulWidget {
  const JoinCodeCard({super.key, required this.course, this.elevated = true});
  final CourseDetail course;

  /// False inside the sheet, which already is a surface.
  final bool elevated;

  @override
  ConsumerState<JoinCodeCard> createState() => _JoinCodeCardState();
}

class _JoinCodeCardState extends ConsumerState<JoinCodeCard> {
  bool _busy = false;
  Object? _error;

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      ref.invalidate(courseProvider(widget.course.id));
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
    final repo = ref.read(coursesRepositoryProvider);
    final c = widget.course;
    final code = c.joinCodeEnabled ? c.joinCode : null;
    final body = Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.courseJoinCode, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          if (code != null)
            Row(
              children: [
                Flexible(
                  child: SelectableText(
                    code,
                    key: const ValueKey('join-code-value'),
                    style: theme.textTheme.displaySmall?.copyWith(letterSpacing: 8, color: theme.colorScheme.primary),
                  ),
                ),
                IconButton(
                  key: const ValueKey('copy-join-code'),
                  tooltip: l10n.copy,
                  icon: const Icon(Icons.copy),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: code));
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.copied)));
                  },
                ),
                IconButton(
                  key: const ValueKey('present-join-code'),
                  tooltip: l10n.joinCodePresent,
                  icon: const Icon(Icons.fullscreen),
                  onPressed: () => showJoinCodeFullScreen(context, title: c.title, code: code),
                ),
              ],
            )
          else
            Text(l10n.joinCodeDisabled, key: const ValueKey('join-code-disabled')),
          const SizedBox(height: 8),
          Text(l10n.joinCodeHint, style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              if (code == null)
                FilledButton(
                  key: const ValueKey('reset-join-code'),
                  onPressed: _busy ? null : () => _run(() => repo.resetJoinCode(c.id)),
                  child: Text(l10n.joinCodeEnable),
                )
              else
                OutlinedButton(
                  key: const ValueKey('reset-join-code'),
                  onPressed: _busy
                      ? null
                      : () async {
                          if (!await confirm(context, title: l10n.joinCodeReset, message: l10n.joinCodeResetConfirm)) return;
                          await _run(() => repo.resetJoinCode(c.id));
                        },
                  child: Text(l10n.joinCodeReset),
                ),
              if (code != null)
                TextButton(
                  key: const ValueKey('disable-join-code'),
                  onPressed: _busy ? null : () => _run(() => repo.disableJoinCode(c.id)),
                  child: Text(l10n.joinCodeDisable),
                ),
            ],
          ),
          ErrorBanner(error: _error),
        ],
      ),
    );
    return widget.elevated ? Card(child: body) : body;
  }
}

/// The code alone, as large as the screen allows, for the classroom projector.
Future<void> showJoinCodeFullScreen(BuildContext context, {required String title, required String code}) {
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (context) {
        final l10n = AppLocalizations.of(context);
        final theme = Theme.of(context);
        return Scaffold(
          key: const ValueKey('join-code-fullscreen'),
          appBar: AppBar(title: Text(title)),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(l10n.joinCodeFullScreenHint, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  FittedBox(
                    child: SelectableText(
                      code,
                      style: theme.textTheme.displayLarge?.copyWith(
                        fontSize: 120,
                        letterSpacing: 16,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

/// "Invite students": the join code first, then the roster for adding people by hand or by CSV.
Future<void> showInviteStudentsSheet(BuildContext context, {required String courseId}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) => Consumer(
      builder: (context, ref, _) {
        final l10n = AppLocalizations.of(context);
        final course = ref.watch(courseProvider(courseId)).value;
        return SingleChildScrollView(
          key: const ValueKey('invite-students-sheet'),
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(l10n.inviteStudents, style: Theme.of(context).textTheme.titleLarge),
              ),
              if (course == null)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                JoinCodeCard(course: course, elevated: false),
              const Divider(),
              ListTile(
                key: const ValueKey('invite-open-roster'),
                leading: const Icon(Icons.group_add_outlined),
                title: Text(l10n.inviteByRoster),
                subtitle: Text(l10n.inviteByRosterHint),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  context.go('/courses/$courseId/roster');
                },
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Title-bar button that opens [showInviteStudentsSheet]; staff only.
class InviteStudentsButton extends StatelessWidget {
  const InviteStudentsButton({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('invite-students'),
    tooltip: AppLocalizations.of(context).inviteStudents,
    icon: const Icon(Icons.person_add_alt_1_outlined),
    onPressed: () => showInviteStudentsSheet(context, courseId: courseId),
  );
}

/// Shown above every staff tab while the course has no students: the first thing a new course needs.
class EmptyCourseBanner extends StatelessWidget {
  const EmptyCourseBanner({super.key, required this.course});
  final CourseDetail course;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final code = course.joinCodeEnabled ? course.joinCode : null;
    return MaterialBanner(
      key: const ValueKey('empty-course-banner'),
      backgroundColor: scheme.primaryContainer,
      leading: Icon(Icons.campaign_outlined, color: scheme.onPrimaryContainer),
      content: Text(
        code == null ? l10n.emptyCourseBannerDisabled : l10n.emptyCourseBanner(code),
        style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w600),
      ),
      actions: [
        FilledButton.icon(
          key: const ValueKey('empty-course-invite'),
          icon: const Icon(Icons.person_add_alt_1_outlined),
          label: Text(l10n.inviteStudents),
          onPressed: () => showInviteStudentsSheet(context, courseId: course.id),
        ),
      ],
    );
  }
}
