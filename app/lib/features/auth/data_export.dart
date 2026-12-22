import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/platform/file_saver.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// Download my data (SDD §22.50.1): `POST /me/data-export` saved as a JSON file. A sign-in older than 15 minutes is
/// confirmed first (ReauthInterceptor, which needs the JSON error body: so no bytes response type here).
class DataExportRow extends ConsumerStatefulWidget {
  const DataExportRow({super.key});

  @override
  ConsumerState<DataExportRow> createState() => _DataExportRowState();
}

class _DataExportRowState extends ConsumerState<DataExportRow> {
  bool _busy = false;

  Future<void> _download() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final api = ref.read(apiClientProvider);
    final save = ref.read(fileSaverProvider);
    setState(() => _busy = true);
    try {
      final data = await apiCall(() async => (await api.dio.post<Map<String, dynamic>>('/me/data-export')).data!);
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final name = 'unicou-my-data-$day.json';
      await save(name, utf8.encode(const JsonEncoder.withIndent('  ').convert(data)), 'application/json');
      toast.show(l10n.uploadSaved(name));
    } on Object catch (e) {
      if (mounted) toast.show(ErrorCodeMapper.describe(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: UObjectRow(
        key: const ValueKey('data-export'),
        leading: const Icon(AppIcons.download),
        title: Text(l10n.dataExportTitle),
        subtitle: Text(l10n.dataExportHint),
        trailing: _busy ? const USpinner() : null,
        onTap: _busy ? null : _download,
      ),
    );
  }
}
