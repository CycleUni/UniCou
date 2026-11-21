import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import 'csv_picker.dart';
import 'roster_repository.dart';

enum _Step { pick, preview, done }

/// T-ROS-02 wizard: choose a CSV → server preview with per-row errors → confirm → counts.
/// Pops `true` when something was imported so the roster reloads.
class RosterImportPage extends ConsumerStatefulWidget {
  const RosterImportPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<RosterImportPage> createState() => _RosterImportPageState();
}

class _RosterImportPageState extends ConsumerState<RosterImportPage> {
  _Step _step = _Step.pick;
  bool _busy = false;
  Object? _error;
  String? _fileName;
  ImportPreview? _preview;
  ImportResult? _result;

  RosterRepository get _repo => ref.read(rosterRepositoryProvider);

  Future<void> _guard(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick() => _guard(() async {
    final file = await ref.read(csvPickerProvider)();
    if (file == null) return;
    _fileName = file.name;
    final preview = await _repo.preview(widget.courseId, file.text);
    setState(() {
      _preview = preview;
      _step = _Step.preview;
    });
  });

  Future<void> _commit() => _guard(() async {
    final result = await _repo.commit(_preview!.importId);
    setState(() {
      _result = result;
      _step = _Step.done;
    });
  });

  void _restart() => setState(() {
    _step = _Step.pick;
    _preview = null;
    _error = null;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: () => context.pop(_step == _Step.done)),
        title: Text(l10n.rosterImport),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: switch (_step) {
            _Step.pick => _pickStep(l10n),
            _Step.preview => _previewStep(l10n, _preview!),
            _Step.done => _doneStep(l10n, _result!),
          },
        ),
      ),
    );
  }

  Widget _pickStep(AppLocalizations l10n) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Text(l10n.importIntro),
      const SizedBox(height: 8),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: SelectableText(
            'name,email,student_no\n王小明,s1@example.edu,B11200001',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
          ),
        ),
      ),
      const SizedBox(height: 16),
      ErrorBanner(error: _error),
      const SizedBox(height: 16),
      Align(
        child: _busy
            ? Column(children: [const CircularProgressIndicator(), const SizedBox(height: 8), Text(l10n.importParsing)])
            : FilledButton.icon(
                key: const ValueKey('pick-csv'),
                onPressed: _pick,
                icon: const Icon(Icons.upload_file),
                label: Text(l10n.importPick),
              ),
      ),
    ],
  );

  Widget _previewStep(AppLocalizations l10n, ImportPreview p) {
    final s = p.summary;
    final scheme = Theme.of(context).colorScheme;
    final errors = s['errors'] ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_fileName != null) Text(_fileName!, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Wrap(
                key: const ValueKey('import-summary'),
                spacing: 8,
                runSpacing: 8,
                children: [
                  Chip(label: Text(l10n.importTotal(s['total'] ?? 0))),
                  Chip(label: Text(l10n.importNew(s['new_accounts'] ?? 0))),
                  Chip(label: Text(l10n.importExisting(s['existing_accounts'] ?? 0))),
                  Chip(label: Text(l10n.importAlready(s['already_members'] ?? 0))),
                  Chip(backgroundColor: errors > 0 ? scheme.errorContainer : null, label: Text(l10n.importErrors(errors))),
                ],
              ),
              if (errors > 0) ...[const SizedBox(height: 8), Text(l10n.importErrorsSkipped)],
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: p.rows.length,
            itemBuilder: (context, i) {
              final r = p.rows[i];
              return ListTile(
                key: ValueKey('import-row-${r.line}'),
                tileColor: r.isError ? scheme.errorContainer.withValues(alpha: 0.5) : null,
                leading: Text('${r.line}'),
                title: Text([if (r.name != null && r.name!.isNotEmpty) r.name!, r.email].join(' · ')),
                subtitle: Text(
                  r.isError ? ErrorCodeMapper.field(l10n, r.error ?? '') : _statusLabel(l10n, r.status),
                  style: r.isError ? TextStyle(color: scheme.error) : null,
                ),
                trailing: r.studentNo == null ? null : Text(r.studentNo!),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ErrorBanner(error: _error),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: _busy ? null : _restart, child: Text(l10n.importChooseAnother)),
                  const SizedBox(width: 8),
                  SubmitButton(
                    key: const ValueKey('commit-import'),
                    label: l10n.importConfirm(p.importable),
                    busy: _busy,
                    onPressed: p.importable == 0 ? null : _commit,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _statusLabel(AppLocalizations l10n, String status) => switch (status) {
    'new_account' => l10n.importStatusNew,
    'existing_account' => l10n.importStatusExisting,
    'already_member' => l10n.importStatusAlready,
    _ => status,
  };

  Widget _doneStep(AppLocalizations l10n, ImportResult r) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      const Icon(Icons.check_circle_outline, size: 48),
      const SizedBox(height: 12),
      Text(l10n.importDone(r.added, r.createdAccounts), key: const ValueKey('import-done'), textAlign: TextAlign.center),
      if (r.activationEmails > 0) Text(l10n.importActivationSent(r.activationEmails), textAlign: TextAlign.center),
      const SizedBox(height: 16),
      Align(
        child: FilledButton(onPressed: () => context.pop(true), child: Text(l10n.importBackToRoster)),
      ),
    ],
  );
}
