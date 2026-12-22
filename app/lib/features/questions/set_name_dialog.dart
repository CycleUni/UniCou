import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import 'question_set_models.dart';

/// Asks for the name of a set and saves it with [onSave]; a failure stays in the dialog. Resolves to what [onSave]
/// returned, or null when dismissed.
Future<T?> showSetNameDialog<T>(
  BuildContext context, {
  required String title,
  required Future<T> Function(String name) onSave,
  String initial = '',
}) => showUDialog<T>(
  context: context,
  builder: (_) => _SetNameDialog<T>(title: title, initial: initial, onSave: onSave),
);

class _SetNameDialog<T> extends StatefulWidget {
  const _SetNameDialog({required this.title, required this.initial, required this.onSave});
  final String title;
  final String initial;
  final Future<T> Function(String name) onSave;

  @override
  State<_SetNameDialog<T>> createState() => _SetNameDialogState<T>();
}

class _SetNameDialogState<T> extends State<_SetNameDialog<T>> {
  late final _name = TextEditingController(text: widget.initial);
  bool _missing = false;
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (_busy) return;
    if (name.isEmpty) return setState(() => _missing = true);
    setState(() {
      _missing = false;
      _busy = true;
      _error = null;
    });
    try {
      final saved = await widget.onSave(name);
      if (mounted) Navigator.of(context).pop(saved);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          UTextField(
            key: const ValueKey('qset-name'),
            controller: _name,
            autofocus: true,
            maxLength: questionSetTitleMax,
            label: l10n.qsetName,
            error: _missing ? l10n.qsetNameRequired : ErrorCodeMapper.fieldError(l10n, _error, 'title'),
            onSubmitted: (_) => _save(),
          ),
          ErrorBanner(error: _error),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(key: const ValueKey('qset-name-save'), busy: _busy, onPressed: _save, label: Text(l10n.save)),
      ],
    );
  }
}
