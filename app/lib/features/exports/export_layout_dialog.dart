import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import 'export_models.dart';
import 'exports_repository.dart';

/// School export format (SDD §22.43): which columns a grade export has, in what order, under which headings and encoding.
/// Saved for this teacher or for the whole course. Pops the layout to export with, or null.
Future<ExportLayout?> showExportLayoutDialog(BuildContext context, {required String courseId, required String kind}) =>
    showUDialog<ExportLayout>(
      context: context,
      builder: (_) => _LayoutDialog(courseId: courseId, kind: kind),
    );

class _Column {
  _Column(this.key, {String? title, String? value})
    : title = TextEditingController(text: title ?? ''),
      value = TextEditingController(text: value ?? '');

  final String key;
  final TextEditingController title;
  final TextEditingController value;

  bool get isText => key == 'text';

  LayoutColumn toLayout() => LayoutColumn(key, title: title.text.isEmpty ? null : title.text, value: isText ? value.text : null);

  void dispose() {
    title.dispose();
    value.dispose();
  }
}

class _LayoutDialog extends ConsumerStatefulWidget {
  const _LayoutDialog({required this.courseId, required this.kind});
  final String courseId;
  final String kind;

  @override
  ConsumerState<_LayoutDialog> createState() => _LayoutDialogState();
}

class _LayoutDialogState extends ConsumerState<_LayoutDialog> {
  ExportLayoutOptions? _options;
  final _columns = <_Column>[];
  String _encoding = 'utf-8-bom';
  bool _header = true;
  String _scope = 'mine';
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _columns) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final o = await ref.read(exportsRepositoryProvider).layouts(widget.courseId, widget.kind);
      if (!mounted) return;
      setState(() {
        _options = o;
        final saved = o.mine ?? o.course;
        _scope = o.mine == null && o.course != null ? 'course' : 'mine';
        _encoding = saved?.encoding ?? 'utf-8-bom';
        _header = saved?.header ?? true;
        _columns.addAll(
          saved == null
              ? [for (final c in o.available) _Column(c.key)]
              : [for (final c in saved.columns) _Column(c.key, title: c.title, value: c.value)],
        );
      });
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  ExportLayout get _layout => ExportLayout(columns: [for (final c in _columns) c.toLayout()], encoding: _encoding, header: _header);

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(exportsRepositoryProvider).saveLayout(widget.courseId, widget.kind, scope: _scope, layout: _layout);
      if (mounted) toast.show(l10n.layoutSaved);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _move(int from, int to) => setState(() => _columns.insert(to, _columns.removeAt(from)));

  String _titleOf(AppLocalizations l10n, String key) =>
      key == 'text' ? l10n.layoutTextColumn : _options?.available.where((c) => c.key == key).firstOrNull?.title ?? l10n.layoutGoneColumn;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final o = _options;
    final used = {for (final c in _columns) c.key};
    return UDialog(
      title: Text(l10n.layoutTitle),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: o == null
            ? (_error == null ? const Center(child: USpinner()) : ErrorBanner(error: _error))
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < _columns.length; i++)
                    Row(
                      key: ObjectKey(_columns[i]),
                      children: [
                        Expanded(
                          child: Column(
                            children: [
                              UTextField(
                                key: ValueKey('layout-title-$i'),
                                controller: _columns[i].title,
                                label: '${i + 1}. ${_titleOf(l10n, _columns[i].key)}',
                                hint: _columns[i].isText ? l10n.layoutHeading : _titleOf(l10n, _columns[i].key),
                                dense: true,
                              ),
                              if (_columns[i].isText)
                                UTextField(
                                  key: ValueKey('layout-value-$i'),
                                  controller: _columns[i].value,
                                  label: l10n.layoutTextValue,
                                  dense: true,
                                ),
                            ],
                          ),
                        ),
                        UIconButton(
                          key: ValueKey('layout-up-$i'),
                          tooltip: l10n.seatMoveUp,
                          icon: AppIcons.arrowUp,
                          onPressed: i == 0 ? null : () => _move(i, i - 1),
                        ),
                        UIconButton(
                          key: ValueKey('layout-down-$i'),
                          tooltip: l10n.seatMoveDown,
                          icon: AppIcons.arrowDown,
                          onPressed: i == _columns.length - 1 ? null : () => _move(i, i + 1),
                        ),
                        UIconButton(
                          key: ValueKey('layout-remove-$i'),
                          tooltip: l10n.layoutRemoveColumn,
                          icon: AppIcons.x,
                          onPressed: _columns.length == 1 ? null : () => setState(() => _columns.removeAt(i).dispose()),
                        ),
                      ],
                    ),
                  const SizedBox(height: 8),
                  USelect<String>(
                    key: const ValueKey('layout-add'),
                    label: l10n.layoutAddColumn,
                    options: [
                      for (final c in o.available)
                        if (!used.contains(c.key)) USelectOption(c.key, c.title),
                      USelectOption('text', l10n.layoutTextColumn),
                    ],
                    value: null,
                    onChanged: _columns.length >= 60 ? null : (k) => setState(() => _columns.add(_Column(k))),
                  ),
                  USelect<String>(
                    key: const ValueKey('layout-encoding'),
                    label: l10n.layoutEncoding,
                    helper: l10n.layoutEncodingNote,
                    options: [
                      USelectOption('utf-8-bom', l10n.layoutUtf8Bom),
                      USelectOption('utf-8', l10n.layoutUtf8),
                      USelectOption('big5', l10n.layoutBig5),
                    ],
                    value: _encoding,
                    onChanged: (v) => setState(() => _encoding = v),
                  ),
                  USwitchRow(
                    key: const ValueKey('layout-header'),
                    padding: EdgeInsets.zero,
                    title: Text(l10n.layoutHeaderRow),
                    value: _header,
                    onChanged: (v) => setState(() => _header = v),
                  ),
                  USelect<String>(
                    key: const ValueKey('layout-scope'),
                    label: l10n.layoutScope,
                    options: [USelectOption('mine', l10n.layoutScopeMine), USelectOption('course', l10n.layoutScopeCourse)],
                    value: _scope,
                    onChanged: (v) => setState(() => _scope = v),
                  ),
                  if (_error != null) ErrorBanner(error: _error),
                ],
              ),
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton.secondary(key: const ValueKey('layout-save'), onPressed: o == null || _busy ? null : _save, label: Text(l10n.layoutSave)),
        UButton(
          key: const ValueKey('layout-export'),
          onPressed: o == null || _busy ? null : () => Navigator.of(context).pop(_layout),
          label: Text(l10n.layoutExport),
        ),
      ],
    );
  }
}
