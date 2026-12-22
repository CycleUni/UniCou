import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/theme/ui_metrics.dart';
import 'surfaces.dart';
import 'tappable.dart';

/// A column of a [UTable]. [numeric] right-aligns it; [onSort] makes the heading a sort toggle
/// (called with the column index and the new direction).
class UColumn {
  const UColumn({required this.label, this.numeric = false, this.onSort, this.tooltip});

  final String label;
  final bool numeric;
  final void Function(int column, bool ascending)? onSort;
  final String? tooltip;
}

/// A row of a [UTable].
class URowData {
  const URowData({required this.cells, this.key, this.onTap, this.highlight = false});

  final List<Widget> cells;
  final LocalKey? key;
  final VoidCallback? onTap;

  /// Brick-soft ground (needs attention).
  final bool highlight;
}

/// A ruled table inside a rounded object-card frame: a bold heading row over hairline-separated
/// rows; wide tables scroll sideways inside the frame. Tabular data (grades, rosters) keeps its
/// grid — only the outer frame joins the object language.
class UTable extends StatelessWidget {
  const UTable({
    super.key,
    required this.columns,
    required this.rows,
    this.sortColumn,
    this.sortAscending = true,
    this.columnSpacing = 24,
    this.horizontalMargin = 16,
  });

  final List<UColumn> columns;
  final List<URowData> rows;
  final int? sortColumn;
  final bool sortAscending;
  final double columnSpacing;
  final double horizontalMargin;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final lw = context.ui.lineWidth;
    final text = Theme.of(context).textTheme;
    EdgeInsets pad(int i) => EdgeInsetsDirectional.only(
      start: i == 0 ? horizontalMargin : columnSpacing / 2,
      end: i == columns.length - 1 ? horizontalMargin : columnSpacing / 2,
    ).resolve(Directionality.of(context));
    Widget cell(int i, Widget child, {double? minHeight}) => ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight ?? context.ui.minTarget),
      child: Padding(
        padding: pad(i),
        child: Align(
          alignment: columns[i].numeric ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
          widthFactor: 1,
          child: child,
        ),
      ),
    );
    Widget heading(int i) {
      final col = columns[i];
      final sorted = sortColumn == i;
      final label = Text(col.label, style: text.labelLarge!.tinted(sorted ? c.accent : c.inkSoft));
      final arrow = Icon(
        sortAscending ? AppIcons.arrowUp : AppIcons.arrowDown,
        size: AppIconSize.xs,
        color: sorted ? c.accent : Colors.transparent,
      );
      final face = Row(
        mainAxisSize: MainAxisSize.min,
        children: col.numeric ? [arrow, const SizedBox(width: 2), label] : [label, const SizedBox(width: 2), arrow],
      );
      final body = col.onSort == null
          ? face
          : UTappable(
              onTap: () => col.onSort!(i, sorted ? !sortAscending : true),
              tooltip: col.tooltip,
              builder: (_, s) {
                final pressed = s.contains(WidgetState.pressed);
                final active = pressed || s.contains(WidgetState.hovered) || s.contains(WidgetState.focused);
                final ground = DecoratedBox(
                  decoration: BoxDecoration(
                    color: pressed ? uPressedGround(c.accentSoft, c.ink) : (active ? c.accentSoft : Colors.transparent),
                    borderRadius: BorderRadius.circular(AppRadius.button),
                  ),
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2), child: face),
                );
                return s.contains(WidgetState.focused) ? UFocusRing(child: ground) : ground;
              },
            );
      return cell(i, body);
    }

    return UObjectCard(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            TableRow(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: c.lineStrong, width: lw),
                ),
              ),
              children: [for (var i = 0; i < columns.length; i++) heading(i)],
            ),
            for (final r in rows)
              TableRow(
                key: r.key,
                decoration: BoxDecoration(
                  color: r.highlight ? c.brickSoft : null,
                  border: Border(
                    bottom: BorderSide(color: c.line, width: lw),
                  ),
                ),
                children: [
                  for (var i = 0; i < columns.length; i++)
                    r.onTap == null
                        ? DefaultTextStyle(style: text.bodyMedium!.tinted(c.ink), child: cell(i, r.cells[i]))
                        : TableRowInkless(
                            onTap: r.onTap!,
                            child: DefaultTextStyle(style: text.bodyMedium!.tinted(c.ink), child: cell(i, r.cells[i])),
                          ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// A tappable table cell without ink (each cell of a tappable row forwards to the row's action).
class TableRowInkless extends StatelessWidget {
  const TableRowInkless({super.key, required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => UTappable(onTap: onTap, builder: (_, _) => child);
}
