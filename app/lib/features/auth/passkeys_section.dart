import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/date_text.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';

/// One passkey of the account (`GET /me/passkeys`).
class PasskeyItem {
  const PasskeyItem({required this.id, required this.name, required this.createdAt, required this.lastUsedAt});

  factory PasskeyItem.fromJson(Map<String, dynamic> j) => PasskeyItem(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
    lastUsedAt: (j['last_used_at'] as num?)?.toInt(),
  );

  final String id;
  final String name;

  /// Epoch milliseconds.
  final int createdAt;
  final int? lastUsedAt;
}

/// Passkeys with UniAuth accounts: they live at CycleUni, UniCou lists, renames and removes them (as UniBooks does);
/// adding one needs a browser with Related Origin Requests, so the app sends the person to the account center.
class PasskeysRepository {
  PasskeysRepository(this._api);
  final ApiClient _api;

  Future<List<PasskeyItem>> list() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/passkeys');
    return [
      for (final r in (res.data?['results'] as List<dynamic>? ?? const [])) PasskeyItem.fromJson(Map<String, dynamic>.from(r as Map)),
    ];
  });

  Future<void> rename(String id, String name) =>
      apiCall(() => _api.dio.patch<void>('/me/passkeys/${Uri.encodeComponent(id)}', data: {'name': name}));

  Future<void> remove(String id) => apiCall(() => _api.dio.delete<void>('/me/passkeys/${Uri.encodeComponent(id)}'));
}

final passkeysRepositoryProvider = Provider((ref) => PasskeysRepository(ref.watch(apiClientProvider)));

final passkeysProvider = FutureProvider.autoDispose<List<PasskeyItem>>(
  (ref) => ref.watch(passkeysRepositoryProvider).list(),
  retry: noRetry,
);

/// Settings › security (UniAuth accounts): the passkey list. A failed load shows nothing (the account center row next to
/// it still leads to the passkeys).
class PasskeysSection extends ConsumerStatefulWidget {
  const PasskeysSection({super.key, required this.onAdd});

  /// Opens the account center, where passkeys are added.
  final VoidCallback onAdd;

  @override
  ConsumerState<PasskeysSection> createState() => _PasskeysSectionState();
}

class _PasskeysSectionState extends ConsumerState<PasskeysSection> {
  bool _busy = false;
  Object? _error;

  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      ref.invalidate(passkeysProvider);
      if (mounted) showToast(context, done);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rename(PasskeyItem p) async {
    final l10n = AppLocalizations.of(context);
    final name = await showUDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(initial: p.name),
    );
    if (name == null || name.isEmpty || name == p.name || !mounted) return;
    await _run(() => ref.read(passkeysRepositoryProvider).rename(p.id, name), l10n.passkeyRenamed);
  }

  Future<void> _remove(PasskeyItem p) async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: l10n.passkeyRemoveTitle,
      message: l10n.passkeyRemoveConfirm(p.name),
      confirmLabel: l10n.passkeyRemove,
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _run(() => ref.read(passkeysRepositoryProvider).remove(p.id), l10n.passkeyRemoved);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final passkeys = ref.watch(passkeysProvider);
    String when(int ms) => dateText(l10n, DateTime.fromMillisecondsSinceEpoch(ms));
    return Column(
      key: const ValueKey('passkeys'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(l10n.passkeysTitle, style: theme.textTheme.titleMedium),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Text(l10n.passkeysIntro, style: theme.textTheme.bodyMedium),
        ),
        if (passkeys.isLoading && !passkeys.hasValue)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: USpinner()),
          )
        else if (passkeys.hasError && !passkeys.hasValue)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: ErrorBanner(error: passkeys.error, onRetry: () => ref.invalidate(passkeysProvider)),
          )
        else if (passkeys.hasValue && passkeys.requireValue.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(key: const ValueKey('passkeys-empty'), l10n.passkeysEmpty, style: theme.textTheme.bodyMedium),
          )
        else
          for (final p in passkeys.value ?? const <PasskeyItem>[])
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: UObjectRow(
                key: ValueKey('passkey-${p.id}'),
                leading: const Icon(AppIcons.keyRound),
                title: Text(p.name),
                subtitle: Text(
                  '${l10n.passkeyCreated(when(p.createdAt))} · '
                  '${p.lastUsedAt == null ? l10n.passkeyNeverUsed : l10n.passkeyLastUsed(when(p.lastUsedAt!))}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    UIconButton(
                      key: ValueKey('passkey-rename-${p.id}'),
                      icon: AppIcons.pencil,
                      tooltip: l10n.rename,
                      onPressed: _busy ? null : () => _rename(p),
                    ),
                    UIconButton(
                      key: ValueKey('passkey-remove-${p.id}'),
                      icon: AppIcons.trash2,
                      tooltip: l10n.passkeyRemove,
                      color: theme.colorScheme.error,
                      onPressed: _busy ? null : () => _remove(p),
                    ),
                  ],
                ),
              ),
            ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: ErrorBanner(error: _error),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: UObjectRow(
            key: const ValueKey('passkey-add'),
            leading: const Icon(AppIcons.plus),
            title: Text(l10n.passkeyAddInCenter),
            onTap: widget.onAdd,
          ),
        ),
      ],
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initial});
  final String initial;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      title: Text(l10n.passkeyRenameTitle),
      content: UTextField(key: const ValueKey('passkey-rename-field'), controller: _controller, maxLength: 60, autofocus: true),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('passkey-rename-save'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          label: Text(l10n.save),
        ),
      ],
    );
  }
}
