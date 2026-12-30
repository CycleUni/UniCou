import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import 'roster_repository.dart';

/// What staff can do with a student's number (SDD §22.69): settle a typed-in or conflicting one, or [change] (for a student
/// without one: set).
enum StudentNoAction { confirm, change, clear }

/// The menu entries for [action]s, for a member row's "more" menu. [run] performs one.
List<UMenuItem<VoidCallback>> studentNoMenuItems(AppLocalizations l10n, void Function(StudentNoAction) run) => [
  UMenuItem(
    key: const ValueKey('no-confirm'),
    value: () => run(StudentNoAction.confirm),
    icon: AppIcons.check,
    label: l10n.studentNoConfirm,
  ),
  UMenuItem(key: const ValueKey('no-change'), value: () => run(StudentNoAction.change), icon: AppIcons.pencil, label: l10n.studentNoChange),
  UMenuItem(
    key: const ValueKey('no-clear'),
    value: () => run(StudentNoAction.clear),
    icon: AppIcons.eraser,
    label: l10n.studentNoClear,
    destructive: true,
  ),
];

/// For a student without a number: the same dialog and request as changing one. A number that was taken when they joined can be
/// dismissed too, which is clearing it.
List<UMenuItem<VoidCallback>> studentNoSetMenuItems(AppLocalizations l10n, Member m, void Function(StudentNoAction) run) => [
  UMenuItem(key: const ValueKey('no-set'), value: () => run(StudentNoAction.change), icon: AppIcons.pencil, label: l10n.studentNoSet),
  if (m.studentNoTaken != null)
    UMenuItem(
      key: const ValueKey('no-dismiss'),
      value: () => run(StudentNoAction.clear),
      icon: AppIcons.eraser,
      label: l10n.studentNoTakenDismiss,
    ),
];

/// Runs one action, asking first where it takes a number away; true when the server changed it.
Future<bool> runStudentNoAction(BuildContext context, RosterRepository repo, String cid, Member m, StudentNoAction action) async {
  final l10n = AppLocalizations.of(context);
  try {
    switch (action) {
      case StudentNoAction.confirm:
        if (!await confirm(
          context,
          title: l10n.studentNoConfirm,
          message: l10n.studentNoConfirmMessage(m.displayName, m.studentNo ?? ''),
          confirmLabel: l10n.studentNoConfirm,
        )) {
          return false;
        }
        await repo.confirmStudentNo(cid, m.userId);
      case StudentNoAction.change:
        final no = await showUDialog<String>(
          context: context,
          builder: (_) => _ChangeDialog(courseId: cid, member: m),
        );
        if (no == null) return false;
      case StudentNoAction.clear:
        final taken = m.studentNoTaken;
        if (!await confirm(
          context,
          title: taken == null ? l10n.studentNoClear : l10n.studentNoTakenDismiss,
          message: taken == null ? l10n.studentNoClearMessage(m.displayName) : l10n.studentNoTakenDismissMessage(m.displayName, taken),
          confirmLabel: taken == null ? l10n.studentNoClear : l10n.studentNoTakenDismiss,
          destructive: taken == null,
        )) {
          return false;
        }
        await repo.clearStudentNo(cid, m.userId);
    }
    if (context.mounted) showToast(context, l10n.studentNoSaved);
    return true;
  } on Object catch (e) {
    if (context.mounted) showToast(context, ErrorCodeMapper.describe(context, e));
    return false;
  }
}

/// Another number for one member; pops it once the server took it.
class _ChangeDialog extends ConsumerStatefulWidget {
  const _ChangeDialog({required this.courseId, required this.member});
  final String courseId;
  final Member member;

  @override
  ConsumerState<_ChangeDialog> createState() => _ChangeDialogState();
}

class _ChangeDialogState extends ConsumerState<_ChangeDialog> {
  /// Starts with the number they joined with, which may be free by now.
  late final _no = TextEditingController(text: widget.member.studentNoTaken);
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _no.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final no = _no.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(rosterRepositoryProvider).setStudentNo(widget.courseId, widget.member.userId, no);
      if (mounted) Navigator.of(context).pop(no);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      title: Text(widget.member.studentNo == null ? l10n.studentNoSet : l10n.studentNoChange),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.member.displayName),
            UTextField(
              key: const ValueKey('change-student-no'),
              controller: _no,
              enabled: !_busy,
              autofocus: true,
              label: l10n.fieldStudentNo,
              error: ErrorCodeMapper.fieldError(l10n, _error, 'student_no'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            ErrorBanner(error: _error),
          ],
        ),
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        SubmitButton(
          key: const ValueKey('change-student-no-save'),
          label: l10n.save,
          busy: _busy,
          onPressed: _no.text.trim().isEmpty ? null : _save,
        ),
      ],
    );
  }
}
