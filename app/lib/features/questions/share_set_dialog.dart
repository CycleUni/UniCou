import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/projector/projector_qr.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../friends/site_base.dart';
import 'question_sets_repository.dart';

/// The owner's share link of a set (SDD §22.82): on, a new one, off. Opened from the set's page, which holds the state.
Future<void> showShareSetDialog(BuildContext context, {required String setId}) => showUDialog<void>(
  context: context,
  builder: (_) => ShareSetDialog(setId: setId),
);

class ShareSetDialog extends ConsumerStatefulWidget {
  const ShareSetDialog({super.key, required this.setId});
  final String setId;

  @override
  ConsumerState<ShareSetDialog> createState() => _ShareSetDialogState();
}

class _ShareSetDialogState extends ConsumerState<ShareSetDialog> {
  bool _busy = false;
  Object? _error;

  QuestionSetNotifier get _set => ref.read(questionSetProvider(widget.setId).notifier);

  Future<void> _run(Future<void> Function() change, {String? done}) async {
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await change();
      if (done != null) toast.showSuccess(done);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _renew() async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.qsetShareRenew, message: l10n.qsetShareRenewConfirm) || !mounted) return;
    await _run(() => _set.share(renew: true), done: l10n.qsetShareRenewed);
  }

  Future<void> _stop() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: l10n.qsetShareStop,
      message: l10n.qsetShareStopConfirm,
      confirmLabel: l10n.qsetShareStop,
      destructive: true,
    );
    if (!ok || !mounted) return;
    await _run(() => _set.unshare(), done: l10n.qsetShareStopped);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final token = ref.watch(questionSetProvider(widget.setId).select((s) => s.value?.shareToken));
    final muted = theme.textTheme.bodyMedium?.copyWith(color: context.appColors.muted);
    return UDialog(
      key: const ValueKey('qset-share-dialog'),
      title: Text(l10n.qsetShareTitle),
      maxWidth: 420,
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (token != null) ..._link(l10n, theme, sharedSetLink(ref.watch(siteBaseProvider), token).toString()),
          Text(l10n.qsetShareIntro, style: token == null ? null : muted),
          const SizedBox(height: 8),
          Text(l10n.qsetShareCopies, style: muted),
          ErrorBanner(error: _error),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.close)),
        if (token == null)
          UButton(
            key: const ValueKey('qset-share-start'),
            busy: _busy,
            onPressed: _busy ? null : () => _run(() => _set.share()),
            label: Text(l10n.qsetShareStart),
          ),
      ],
    );
  }

  List<Widget> _link(AppLocalizations l10n, ThemeData theme, String link) => [
    Center(
      child: ProjectorQr(data: link, label: l10n.qsetShareQr, size: 216),
    ),
    const SizedBox(height: 12),
    USelectableText(
      link,
      key: const ValueKey('qset-share-link'),
      maxLines: 1,
      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.primary),
    ),
    const SizedBox(height: 8),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        UButton(
          key: const ValueKey('qset-share-copy'),
          icon: AppIcons.copy,
          onPressed: () {
            Clipboard.setData(ClipboardData(text: link));
            showToast(context, l10n.copied);
          },
          label: Text(l10n.friendsCopyLink),
        ),
        UButton.secondary(key: const ValueKey('qset-share-renew'), onPressed: _busy ? null : _renew, label: Text(l10n.qsetShareRenew)),
      ],
    ),
    const SizedBox(height: 16),
    // Ends the link for everyone who has it: apart from the button that copies it.
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: UButton(
        key: const ValueKey('qset-share-stop'),
        variant: UButtonVariant.dangerQuiet,
        onPressed: _busy ? null : _stop,
        label: Text(l10n.qsetShareStop),
      ),
    ),
    const SizedBox(height: 16),
  ];
}
