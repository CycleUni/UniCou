import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/paper/paper.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import '../auth/account_page.dart' show roleLabel;
import 'tas_repository.dart';

/// T-AUTH-02 (D-11): the course owner lists, invites (by email) and removes TAs.
class TasPage extends ConsumerWidget {
  const TasPage({super.key, required this.courseId});
  final String courseId;

  Future<void> _invite(BuildContext context, WidgetRef ref) async {
    final result = await showDialog<AddTaResult>(
      context: context,
      builder: (_) => _InviteTaDialog(courseId: courseId),
    );
    if (result == null || !context.mounted) return;
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.alreadyMember
              ? l10n.taAlreadyMember
              : result.createdAccount
              ? l10n.taInvitedNewAccount
              : l10n.taInvited,
        ),
      ),
    );
    ref.invalidate(tasProvider(courseId));
  }

  Future<void> _remove(BuildContext context, WidgetRef ref, Ta ta) async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(
      context,
      title: l10n.taRemove,
      message: l10n.taRemoveConfirm(ta.displayName),
      confirmLabel: l10n.taRemove,
      destructive: true,
    )) {
      return;
    }
    try {
      await ref.read(tasRepositoryProvider).remove(courseId, ta.userId);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.taRemoved)));
      ref.invalidate(tasProvider(courseId));
    } on Object catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ErrorCodeMapper.describe(context, e))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tas = ref.watch(tasProvider(courseId));
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(key: const ValueKey('tas-back'), onPressed: () => context.pop()),
        title: Text(l10n.tasTitle),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('invite-ta'),
        onPressed: () => _invite(context, ref),
        icon: const Icon(Icons.person_add_alt),
        label: Text(l10n.taInvite),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: AsyncView<List<Ta>>(
            value: tas,
            describeError: ErrorCodeMapper.describe,
            onRetry: () => ref.invalidate(tasProvider(courseId)),
            data: (list) => ListView(
              padding: const EdgeInsets.only(bottom: 88),
              children: [
                Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), child: Text(l10n.tasIntro)),
                if (list.isEmpty)
                  EmptyView(key: const ValueKey('tas-empty'), icon: Icons.supervisor_account_outlined, message: l10n.tasEmpty)
                else
                  for (final ta in list)
                    ListTile(
                      key: ValueKey('ta-${ta.userId}'),
                      leading: const SizedBox(width: 40, child: Icon(Icons.badge_outlined)),
                      title: Text(ta.displayName),
                      subtitle: Text('${ta.email} · ${roleLabel(l10n, roleFromWire(ta.globalRole))}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!ta.activated) PaperTag(l10n.memberNotActivated, variant: PaperTagVariant.muted),
                          IconButton(
                            key: ValueKey('remove-ta-${ta.userId}'),
                            tooltip: l10n.taRemove,
                            icon: const Icon(Icons.person_remove_outlined),
                            onPressed: () => _remove(context, ref, ta),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InviteTaDialog extends ConsumerStatefulWidget {
  const _InviteTaDialog({required this.courseId});
  final String courseId;

  @override
  ConsumerState<_InviteTaDialog> createState() => _InviteTaDialogState();
}

class _InviteTaDialogState extends ConsumerState<_InviteTaDialog> {
  final _email = TextEditingController();
  final _name = TextEditingController();
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ref.read(tasRepositoryProvider).add(widget.courseId, email: _email.text.trim(), displayName: _name.text.trim());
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
    return AlertDialog(
      title: Text(l10n.taInvite),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const ValueKey('ta-email'),
                controller: _email,
                enabled: !_busy,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(labelText: l10n.fieldEmail, errorText: err('email')),
              ),
              TextField(
                key: const ValueKey('ta-name'),
                controller: _name,
                enabled: !_busy,
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(labelText: l10n.fieldDisplayName, helperText: l10n.optional, errorText: err('display_name')),
              ),
              const SizedBox(height: 12),
              ErrorBanner(error: _error),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
        SubmitButton(key: const ValueKey('ta-save'), label: l10n.taInvite, busy: _busy, onPressed: _save),
      ],
    );
  }
}
