import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'roster_repository.dart';

/// [child], with a button beside it that corrects a name that could not be read (SDD §22.87). Beside, not inside: a tickable row
/// would otherwise toggle, and merge the button into its own semantics. [onEdit] null = the preview cannot be edited.
class UnclearNameRow extends StatelessWidget {
  const UnclearNameRow({
    super.key,
    required this.row,
    required this.busy,
    required this.onEdit,
    this.corrected = false,
    required this.child,
  });

  final ImportRow row;
  final bool busy;
  final Future<void> Function(ImportRow row)? onEdit;

  /// It was corrected here before, and can be again.
  final bool corrected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final edit = onEdit;
    if (edit == null || !(row.nameUnclear || corrected)) return child;
    return Row(
      children: [
        Expanded(child: child),
        UIconButton(
          key: ValueKey('edit-name-${row.line}'),
          icon: AppIcons.pencil,
          tooltip: AppLocalizations.of(context).importEditName,
          onPressed: busy ? null : () => edit(row),
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}

/// The corrected name, trimmed; null when cancelled.
Future<String?> askRosterName(BuildContext context, String initial) => showUDialog<String>(
  context: context,
  builder: (_) => _NameDialog(initial: initial),
);

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.initial});
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _name => _controller.text.trim();

  /// The API's limit (`roster.validation.nameTooLong`), counted as it counts: in UTF-16 units.
  bool get _tooLong => _name.length > 50;

  void _save() {
    if (_name.isNotEmpty && !_tooLong) Navigator.of(context).pop(_name);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      title: Text(l10n.importEditName),
      content: UTextField(
        key: const ValueKey('name-field'),
        controller: _controller,
        autofocus: true,
        maxLength: 50,
        label: l10n.fieldDisplayName,
        error: _tooLong ? l10n.v_roster_validation_nameTooLong : null,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _save(),
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(key: const ValueKey('name-save'), onPressed: _name.isEmpty || _tooLong ? null : _save, label: Text(l10n.save)),
      ],
    );
  }
}
