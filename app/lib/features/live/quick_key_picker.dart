import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// The four letters of a quick choice question (D-20).
const quickLabels = ['A', 'B', 'C', 'D'];

/// Asks for a quick question's answer key: one letter (single) or several (multi), or none.
///
/// Returns the chosen letters in A–D order — empty when the teacher leaves it for later (the key can be set
/// when revealing) — or null when the dialog is dismissed. [confirmLabel] names what happens next ("Start", "Reveal",
/// "Save").
Future<List<String>?> showQuickKeyPicker(
  BuildContext context, {
  required bool multi,
  required String confirmLabel,
  List<String> initial = const [],
  bool offerSkip = true,
}) => showUDialog<List<String>>(
  context: context,
  builder: (_) => _QuickKeyDialog(multi: multi, confirmLabel: confirmLabel, initial: initial, offerSkip: offerSkip),
);

class _QuickKeyDialog extends StatefulWidget {
  const _QuickKeyDialog({required this.multi, required this.confirmLabel, required this.initial, required this.offerSkip});
  final bool multi;
  final String confirmLabel;
  final List<String> initial;
  final bool offerSkip;

  @override
  State<_QuickKeyDialog> createState() => _QuickKeyDialogState();
}

class _QuickKeyDialogState extends State<_QuickKeyDialog> {
  late final Set<String> _picked = {...widget.initial};

  void _toggle(String l) => setState(() {
    if (_picked.contains(l)) {
      _picked.remove(l);
    } else {
      if (!widget.multi) _picked.clear();
      _picked.add(l);
    }
  });

  List<String> get _result => [
    for (final l in quickLabels)
      if (_picked.contains(l)) l,
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      key: const ValueKey('quick-key-dialog'),
      title: Text(l10n.liveQuickKeyTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.multi) ...[Text(l10n.liveQuickKeyHintMulti), const SizedBox(height: 16)],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final l in quickLabels)
                UChip(key: ValueKey('quick-key-$l'), label: l, selected: _picked.contains(l), onSelected: (_) => _toggle(l)),
            ],
          ),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        if (widget.offerSkip)
          UButton.quiet(
            key: const ValueKey('quick-key-skip'),
            onPressed: () => Navigator.of(context).pop(const <String>[]),
            label: Text(l10n.liveQuickKeySkip),
          ),
        UButton(
          key: const ValueKey('quick-key-confirm'),
          onPressed: () => Navigator.of(context).pop(_result),
          label: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
