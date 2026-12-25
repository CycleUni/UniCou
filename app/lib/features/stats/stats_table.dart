import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/error_view.dart';
import '../../shared/widgets/skeleton.dart';
import 'stats_controller.dart';

/// One sortable column: [sortKey] values of one column must be of one type (num or String).
class StatsColumn<T> {
  const StatsColumn(this.label, this.sortKey, this.cell, {this.numeric = true});
  final String label;
  final Comparable<Object> Function(T) sortKey;
  final String Function(T) cell;
  final bool numeric;
}

/// Sort key for a nullable rate: rows without a denominator sort below 0%.
num rateKey(double? r) => r ?? -1;

/// Table sorted on the client over every loaded row; ties keep the server order (seat number).
class SortableStatsTable<T> extends StatefulWidget {
  const SortableStatsTable({super.key, required this.columns, required this.rows, this.rowKey});
  final List<StatsColumn<T>> columns;
  final List<T> rows;
  final LocalKey Function(T)? rowKey;

  @override
  State<SortableStatsTable<T>> createState() => _SortableStatsTableState<T>();
}

class _SortableStatsTableState<T> extends State<SortableStatsTable<T>> {
  int? _column;
  bool _ascending = true;

  List<T> _sorted() {
    final c = _column;
    if (c == null) return widget.rows;
    final key = widget.columns[c].sortKey;
    final indexed = [for (var i = 0; i < widget.rows.length; i++) (i, widget.rows[i])];
    indexed.sort((a, b) {
      final byKey = key(a.$2).compareTo(key(b.$2));
      final r = _ascending ? byKey : -byKey;
      return r != 0 ? r : a.$1.compareTo(b.$1);
    });
    return [for (final e in indexed) e.$2];
  }

  @override
  Widget build(BuildContext context) {
    final compact = WindowSize.of(context).isCompact;
    void sort(int i, bool asc) => setState(() {
      _column = i;
      _ascending = asc;
    });
    return UTable(
      sortColumn: _column,
      sortAscending: _ascending,
      columnSpacing: compact ? 16 : 32,
      horizontalMargin: compact ? 8 : 24,
      columns: [for (final c in widget.columns) UColumn(label: c.label, numeric: c.numeric, onSort: sort)],
      rows: [
        for (final r in _sorted())
          URowData(
            cells: [
              for (var i = 0; i < widget.columns.length; i++)
                // Table rows are not widgets: the first cell carries the row key (tests find rows by it).
                i == 0
                    ? KeyedSubtree(key: widget.rowKey?.call(r), child: Text(widget.columns[i].cell(r)))
                    : ConstrainedBox(
                        // Phones: a long name wraps, so the numbers stay in sight.
                        constraints: BoxConstraints(maxWidth: compact && !widget.columns[i].numeric ? 120 : double.infinity),
                        child: Text(widget.columns[i].cell(r)),
                      ),
            ],
          ),
      ],
    );
  }
}

/// The four UI states of a stats table (SDD §16.10) plus the large-course 202 "computing" state.
class StatsStateView<T> extends StatelessWidget {
  const StatsStateView({
    super.key,
    required this.controller,
    required this.isEmpty,
    required this.empty,
    required this.data,
    this.onRefresh,
  });

  final StatsController<T> controller;

  /// The desktop refresh command; null: the controller's own.
  final Future<void> Function()? onRefresh;
  final bool Function(StatsController<T>) isEmpty;
  final Widget empty;
  final Widget Function(BuildContext, StatsController<T>) data;

  @override
  Widget build(BuildContext context) {
    return URefreshable(
      onRefresh: onRefresh ?? controller.refresh,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final c = controller;
          if (c.isComputing) return StatsComputingView(seconds: c.computingSeconds!, onRefresh: c.retryNow);
          if (c.items.isEmpty && c.error != null) {
            return ErrorView(error: c.error!, onRetry: c.retryNow, describe: ErrorCodeMapper.describe);
          }
          if (c.isInitialLoad) return const SkeletonList(count: 6, itemHeight: 48);
          if (c.done && isEmpty(c)) return empty;
          return data(context, c);
        },
      ),
    );
  }
}

/// 202: the backend computes in the background; the controller polls after [seconds] (0: it has stopped).
class StatsComputingView extends StatelessWidget {
  const StatsComputingView({super.key, required this.seconds, required this.onRefresh});
  final int seconds;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Center(
      key: const ValueKey('stats-computing'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.hourglass, size: 48, color: theme.colorScheme.primary),
            const SizedBox(height: 12),
            Text(l10n.statsComputing, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
            const SizedBox(height: 4),
            Text(
              seconds > 0 ? l10n.statsComputingRetry(seconds) : l10n.autoUpdateStopped,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            UButton.secondary(
              key: const ValueKey('stats-refresh'),
              onPressed: onRefresh,
              icon: AppIcons.refreshCw,
              label: Text(l10n.statsRefreshNow),
            ),
          ],
        ),
      ),
    );
  }
}

/// A later page failed: rows so far stay visible with a retry row.
class StatsPageError extends StatelessWidget {
  const StatsPageError({super.key, required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: UObjectRow(
      key: const ValueKey('stats-page-error'),
      leading: const Icon(AppIcons.circleAlert),
      title: Text(ErrorCodeMapper.describe(context, error)),
      trailing: UIconButton(icon: AppIcons.refreshCw, tooltip: AppLocalizations.of(context).retry, onPressed: onRetry),
    ),
  );
}
