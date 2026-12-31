import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/date_text.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';

/// One AI tool connected to the account (`GET /me/mcp-connections`, docs/11-mcp-server.md §2.4).
class McpConnectionItem {
  const McpConnectionItem({
    required this.id,
    required this.name,
    required this.connectedAt,
    required this.lastUsedAt,
    required this.permissions,
  });

  factory McpConnectionItem.fromJson(Map<String, dynamic> j) => McpConnectionItem(
    id: j['id'] as String,
    name: j['name'] as String,
    connectedAt: (j['connected_at'] as num).toInt(),
    lastUsedAt: (j['last_used_at'] as num?)?.toInt(),
    permissions: [for (final p in (j['permissions'] as List<dynamic>? ?? const [])) Map<String, String>.from((p as Map)['label'] as Map)],
  );

  final String id;

  /// As the tool registered itself: a stranger's text.
  final String name;

  /// Epoch milliseconds; [lastUsedAt] is null when the server cannot tell.
  final int connectedAt;
  final int? lastUsedAt;

  /// Each approved permission in the consent page's words, by language (`zh-TW`, `en`).
  final List<Map<String, String>> permissions;
}

class McpConnectionsRepository {
  McpConnectionsRepository(this._api);
  final ApiClient _api;

  Future<List<McpConnectionItem>> list() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/mcp-connections');
    return [
      for (final r in (res.data?['results'] as List<dynamic>? ?? const [])) McpConnectionItem.fromJson(Map<String, dynamic>.from(r as Map)),
    ];
  });

  Future<void> disconnect(String id) => apiCall(() => _api.dio.delete<void>('/me/mcp-connections/${Uri.encodeComponent(id)}'));
}

final mcpConnectionsRepositoryProvider = Provider((ref) => McpConnectionsRepository(ref.watch(apiClientProvider)));

final mcpConnectionsProvider = FutureProvider.autoDispose<List<McpConnectionItem>>(
  (ref) => ref.watch(mcpConnectionsRepositoryProvider).list(),
  retry: noRetry,
);

/// Settings › security: the account's AI tool connections, each with "disconnect". Nothing at all without one.
class McpConnectionsSection extends ConsumerStatefulWidget {
  const McpConnectionsSection({super.key});

  @override
  ConsumerState<McpConnectionsSection> createState() => _McpConnectionsSectionState();
}

class _McpConnectionsSectionState extends ConsumerState<McpConnectionsSection> {
  bool _busy = false;
  Object? _error;

  Future<void> _disconnect(McpConnectionItem c) async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(
      context,
      title: l10n.mcpDisconnect,
      message: l10n.mcpDisconnectConfirm(c.name),
      confirmLabel: l10n.mcpDisconnect,
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(mcpConnectionsRepositoryProvider).disconnect(c.id);
      if (mounted) showToast(context, l10n.mcpDisconnected);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) {
        ref.invalidate(mcpConnectionsProvider);
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final found = ref.watch(mcpConnectionsProvider);
    final list = found.value ?? const <McpConnectionItem>[];
    final failed = _error ?? (found.hasValue ? null : found.error);
    if (list.isEmpty && failed == null) return const SizedBox.shrink();
    final language = l10n.localeName.startsWith('zh') ? 'zh-TW' : 'en';
    String when(int ms) => dateText(l10n, DateTime.fromMillisecondsSinceEpoch(ms));
    return Padding(
      key: const ValueKey('mcp-connections'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(header: true, child: Text(l10n.mcpConnections, style: theme.textTheme.titleMedium)),
          for (final c in list)
            Padding(
              key: ValueKey('mcp-${c.id}'),
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.name, style: theme.textTheme.titleSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                  Text(
                    [l10n.mcpConnectedAt(when(c.connectedAt)), if (c.lastUsedAt != null) l10n.mcpLastUsed(when(c.lastUsedAt!))].join(' · '),
                    style: theme.textTheme.bodySmall!.copyWith(color: context.appColors.muted),
                  ),
                  for (final p in c.permissions) Text(p[language] ?? '', style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 4),
                  UButton.secondary(
                    key: ValueKey('mcp-disconnect-${c.id}'),
                    compact: true,
                    onPressed: _busy ? null : () => _disconnect(c),
                    label: Text(l10n.mcpDisconnect, semanticsLabel: l10n.mcpDisconnectItem(c.name)),
                  ),
                ],
              ),
            ),
          if (failed != null)
            ErrorBanner(
              error: failed,
              onRetry: () {
                setState(() => _error = null);
                ref.invalidate(mcpConnectionsProvider);
              },
            ),
        ],
      ),
    );
  }
}
