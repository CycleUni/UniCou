import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/safe_launch.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// Links handed in for an assignment (SDD §22.101): https addresses, shown whole, opened outside the App.

const _maxLength = 2000;

/// [typed] as the server takes it, with `https://` added when no scheme was typed; null when it is no such link.
String? hwLinkOf(String typed) {
  final text = typed.trim();
  if (text.isEmpty || text.contains(RegExp(r'\s'))) return null;
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty || !uri.host.contains('.')) return null;
  final link = uri.toString();
  return link.length > _maxLength ? null : link;
}

/// Opens a link handed in; replaced in tests.
final openHwLinkProvider = Provider<Future<bool> Function(String link)>(
  (ref) =>
      (link) => launchAllowed(link, schemes: const {'https'}),
);

/// [openHwLinkProvider], saying so when it did not open.
Future<void> openHwLink(BuildContext context, WidgetRef ref, String link) async {
  final l10n = AppLocalizations.of(context);
  final toast = UToaster.of(context);
  var opened = false;
  try {
    opened = await ref.read(openHwLinkProvider)(link);
  } on Object {
    // Said below.
  }
  if (!opened) toast.show(l10n.hwLinkOpenFailed);
}

/// One link with its button: whoever opens it sees where it leads.
class HwLinkRow extends ConsumerWidget {
  const HwLinkRow({super.key, required this.link});
  final String link;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Row(
    children: [
      const Icon(AppIcons.link, size: 18),
      const SizedBox(width: 8),
      Expanded(child: Text(link, maxLines: 3, overflow: TextOverflow.ellipsis)),
      const SizedBox(width: 8),
      UButton.quiet(
        key: ValueKey('hw-link-open-$link'),
        compact: true,
        icon: AppIcons.link,
        semanticLabel: '${AppLocalizations.of(context).hwLinkOpen}, $link',
        onPressed: () => openHwLink(context, ref, link),
        label: Text(AppLocalizations.of(context).hwLinkOpen),
      ),
    ],
  );
}

/// Asks for a link; null when cancelled.
Future<String?> askHwLink(BuildContext context) => showUDialog<String>(context: context, builder: (_) => const _LinkDialog());

class _LinkDialog extends StatefulWidget {
  const _LinkDialog();

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  final _link = TextEditingController();
  bool _refused = false;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  void _add() {
    final link = hwLinkOf(_link.text);
    if (link == null) {
      setState(() => _refused = true);
    } else {
      Navigator.of(context).pop(link);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      scrollable: true,
      title: Text(l10n.hwAddLink),
      content: UTextField(
        key: const ValueKey('hw-link-field'),
        controller: _link,
        label: l10n.hwLinkLabel,
        hint: 'https://',
        helper: l10n.hwLinkHelp,
        helperMaxLines: 3,
        error: _refused ? l10n.v_hw_validation_link : null,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.done,
        onChanged: (_) {
          if (_refused) setState(() => _refused = false);
        },
        onSubmitted: (_) => _add(),
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(key: const ValueKey('hw-link-add'), onPressed: _add, label: Text(l10n.hwLinkAdd)),
      ],
    );
  }
}
