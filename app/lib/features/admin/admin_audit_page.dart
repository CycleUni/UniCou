import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/paging/paged.dart';
import '../../shared/widgets/empty_view.dart';
import 'admin_repository.dart';
import 'admin_scaffold.dart';

/// Audit log (SDD §9.2 平台管理), newest first, cursor scroll.
class AdminAuditPage extends ConsumerStatefulWidget {
  const AdminAuditPage({super.key});

  @override
  ConsumerState<AdminAuditPage> createState() => _AdminAuditPageState();
}

class _AdminAuditPageState extends ConsumerState<AdminAuditPage> {
  late final PagedController<AuditEvent> _paged = PagedController((cursor) => ref.read(adminRepositoryProvider).audit(cursor: cursor));

  @override
  void initState() {
    super.initState();
    _paged.loadMore();
  }

  @override
  void dispose() {
    _paged.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final fmt = DateFormat('yyyy-MM-dd HH:mm:ss');
    return AdminScaffold(
      selected: 1,
      body: PagedListView<AuditEvent>(
        controller: _paged,
        padding: EdgeInsets.zero,
        empty: EmptyView(icon: Icons.receipt_long_outlined, message: l10n.adminAuditEmpty),
        itemBuilder: (context, e) => ListTile(
          key: ValueKey('audit-${e.id}'),
          dense: true,
          leading: Text(fmt.format(DateTime.fromMillisecondsSinceEpoch(e.createdAt))),
          title: Text(e.action),
          subtitle: SelectableText(
            [
              if (e.actorId != null) l10n.adminAuditActor(e.actorId!),
              if (e.targetId != null) '${e.targetType ?? ''}:${e.targetId}',
              if (e.requestId != null) l10n.requestIdLabel(e.requestId!),
            ].join('  ·  '),
          ),
        ),
      ),
    );
  }
}
