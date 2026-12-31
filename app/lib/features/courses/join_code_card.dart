import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/layout/theme.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/paper/paper.dart';
import '../../shared/projector/projector_qr.dart';
import '../../shared/projector/projector_shell.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/app_bar_action.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/projected_code.dart';
import '../friends/site_base.dart';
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
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      container.invalidate(courseProvider(widget.course.id));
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
                  child: USelectableText(
                    code,
                    key: const ValueKey('join-code-value'),
                    style: theme.textTheme.displaySmall?.numerals.copyWith(letterSpacing: 8, color: theme.colorScheme.primary),
                  ),
                ),
                UIconButton(
                  key: const ValueKey('copy-join-code'),
                  tooltip: l10n.copy,
                  icon: AppIcons.copy,
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: code));
                    showToast(context, l10n.copied);
                  },
                ),
                UIconButton(
                  key: const ValueKey('present-join-code'),
                  tooltip: l10n.joinCodePresent,
                  icon: AppIcons.maximize,
                  onPressed: () => showJoinCodeFullScreen(context, title: c.title, code: code),
                ),
              ],
            )
          else
            Text(l10n.joinCodeDisabled, key: const ValueKey('join-code-disabled')),
          const SizedBox(height: 8),
          Text(l10n.joinCodeHint, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              // The same link the projected QR holds: it opens the join page with the code filled in.
              if (code != null)
                UButton(
                  key: const ValueKey('copy-join-link'),
                  icon: AppIcons.copy,
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: joinCourseLink(ref.read(siteBaseProvider), code: code).toString()));
                    showToast(context, l10n.joinLinkCopied);
                  },
                  label: Text(l10n.joinLinkCopy),
                ),
              if (code == null)
                UButton(
                  key: const ValueKey('reset-join-code'),
                  // D31: re-enabling issues a new code; the old one stays invalid. Say so before it happens.
                  onPressed: _busy
                      ? null
                      : () async {
                          if (!await confirm(
                            context,
                            title: l10n.joinCodeEnable,
                            message: l10n.joinCodeEnableConfirm,
                            confirmLabel: l10n.joinCodeEnable,
                          )) {
                            return;
                          }
                          await _run(() => repo.resetJoinCode(c.id));
                        },
                  label: Text(l10n.joinCodeEnable),
                )
              else
                UButton.secondary(
                  key: const ValueKey('reset-join-code'),
                  onPressed: _busy
                      ? null
                      : () async {
                          if (!await confirm(context, title: l10n.joinCodeReset, message: l10n.joinCodeResetConfirm)) return;
                          await _run(() => repo.resetJoinCode(c.id));
                        },
                  label: Text(l10n.joinCodeReset),
                ),
              if (code != null)
                UButton.quiet(
                  key: const ValueKey('disable-join-code'),
                  // D31: disabling stops new joins at once; confirm with the consequence stated.
                  onPressed: _busy
                      ? null
                      : () async {
                          if (!await confirm(
                            context,
                            title: l10n.joinCodeDisable,
                            message: l10n.joinCodeDisableConfirm,
                            confirmLabel: l10n.joinCodeDisable,
                            destructive: true,
                          )) {
                            return;
                          }
                          await _run(() => repo.disableJoinCode(c.id));
                        },
                  label: Text(l10n.joinCodeDisable),
                ),
            ],
          ),
          ErrorBanner(error: _error),
        ],
      ),
    );
    return widget.elevated ? UCard(child: body) : body;
  }
}

/// The code alone, as large as the screen allows, for the classroom projector.
Future<void> showJoinCodeFullScreen(BuildContext context, {required String title, required String code}) {
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (context) => ProjectorMode(
        child: Consumer(
          builder: (context, ref, _) {
            final l10n = AppLocalizations.of(context);
            final theme = Theme.of(context);
            // Same look as the other projector pages: white on black, the code on underlines. No course id, so
            // no live connection to show.
            return ProjectorShell(
              key: const ValueKey('join-code-fullscreen'),
              title: title,
              // The QR opens the join page with the code filled in.
              child: ProjectorCodeLayout(
                qrData: joinCourseLink(ref.watch(siteBaseProvider), code: code).toString(),
                qrLabel: l10n.projectorQrJoinLabel(code),
                caption: l10n.projectorScanToJoin,
                main: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(l10n.joinCodeFullScreenHint, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
                      const SizedBox(height: 32),
                      ProjectedCode(code: code),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

/// "Invite students": the join code first, then the roster for adding people by hand or by CSV.
Future<void> showInviteStudentsSheet(BuildContext context, {required String courseId}) {
  return showUSheet<void>(
    context: context,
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
                  child: Center(child: USpinner()),
                )
              else
                JoinCodeCard(course: course, elevated: false),
              const RuleDivider(height: 16),
              URow(
                key: const ValueKey('invite-open-roster'),
                leading: const Icon(AppIcons.userPlus),
                title: Text(l10n.inviteByRoster),
                subtitle: Text(l10n.inviteByRosterHint),
                trailing: const Icon(AppIcons.chevronRight),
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
  const InviteStudentsButton({super.key, required this.courseId, this.enabled = true});
  final String courseId;

  /// False until the server has answered: the saved copy has no join code to show.
  final bool enabled;

  @override
  Widget build(BuildContext context) => AppBarAction(
    key: const ValueKey('invite-students'),
    label: AppLocalizations.of(context).inviteStudents,
    icon: AppIcons.userPlus,
    onPressed: enabled ? () => showInviteStudentsSheet(context, courseId: courseId) : null,
  );
}

/// Shown above every staff tab while the course has no students: the first thing a new course needs.
class EmptyCourseBanner extends StatelessWidget {
  const EmptyCourseBanner({super.key, required this.course});
  final CourseDetail course;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final code = course.joinCodeEnabled ? course.joinCode : null;
    return UNotice(
      key: const ValueKey('empty-course-banner'),
      atPageTop: true,
      icon: AppIcons.megaphone,
      message: Text(
        code == null ? l10n.emptyCourseBannerDisabled : l10n.emptyCourseBanner(code),
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      actions: [
        UButton(
          key: const ValueKey('empty-course-invite'),
          icon: AppIcons.userPlus,
          label: Text(l10n.inviteStudents),
          onPressed: () => showInviteStudentsSheet(context, courseId: course.id),
        ),
      ],
    );
  }
}
