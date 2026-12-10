import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/ui/ui.dart';
import 'roster_repository.dart';

/// T-ROS-01: add one student by email. Unknown emails get a pending invitation, claimed by a Google / Apple
/// sign-in with that e-mail within 14 days (nothing is mailed).
Future<AddMemberResult?> showAddMemberDialog(BuildContext context, {required String courseId}) => showUDialog<AddMemberResult>(
  context: context,
  builder: (_) => _AddMemberDialog(courseId: courseId),
);

class _AddMemberDialog extends ConsumerStatefulWidget {
  const _AddMemberDialog({required this.courseId});
  final String courseId;

  @override
  ConsumerState<_AddMemberDialog> createState() => _AddMemberDialogState();
}

class _AddMemberDialogState extends ConsumerState<_AddMemberDialog> {
  final _email = TextEditingController();
  final _name = TextEditingController();
  final _studentNo = TextEditingController();
  bool _busy = false;
  bool _auditing = false;
  Object? _error;

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    _studentNo.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ref
          .read(rosterRepositoryProvider)
          .add(
            widget.courseId,
            email: _email.text.trim(),
            displayName: _name.text.trim(),
            studentNo: _studentNo.text.trim(),
            auditing: _auditing,
          );
      if (mounted) Navigator.of(context).pop(r);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    String? err(String f) => ErrorCodeMapper.fieldError(l10n, _error, f);
    return UDialog(
      title: Text(l10n.memberAdd),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              UTextField(
                key: const ValueKey('member-email'),
                controller: _email,
                enabled: !_busy,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                label: l10n.fieldEmail,
                error: err('email'),
              ),
              UTextField(
                key: const ValueKey('member-name'),
                controller: _name,
                enabled: !_busy,
                label: l10n.fieldDisplayName,
                helper: l10n.optional,
                error: err('display_name'),
              ),
              UTextField(
                key: const ValueKey('member-student-no'),
                controller: _studentNo,
                enabled: !_busy,
                label: l10n.fieldStudentNo,
                helper: l10n.optional,
                error: err('student_no'),
              ),
              UCheckRow(
                key: const ValueKey('member-auditing'),
                padding: EdgeInsets.zero,
                title: Text(l10n.memberAddAuditing),
                value: _auditing,
                onChanged: _busy ? null : (v) => setState(() => _auditing = v),
              ),
              const SizedBox(height: 8),
              ErrorBanner(error: _error),
            ],
          ),
        ),
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        SubmitButton(label: l10n.memberAddAction, busy: _busy, onPressed: _save),
      ],
    );
  }
}
