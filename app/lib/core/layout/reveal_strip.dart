import 'package:material_ui/material_ui.dart';

/// A row of navigation entries that scrolls sideways when it does not fit: the selected one is brought into sight, and an edge
/// with more beyond it fades.
class RevealStrip extends StatefulWidget {
  const RevealStrip({super.key, required this.count, required this.selectedIndex, required this.itemBuilder});

  final int count;

  /// Null: none of them.
  final int? selectedIndex;
  final IndexedWidgetBuilder itemBuilder;

  /// Width of the fade on an edge with more entries beyond it.
  static const fade = 16.0;

  @override
  State<RevealStrip> createState() => _RevealStripState();
}

class _RevealStripState extends State<RevealStrip> {
  final _scroll = ScrollController();
  final _keys = <int, GlobalKey>{};
  var _more = (start: false, end: false);

  GlobalKey _key(int i) => _keys.putIfAbsent(i, GlobalKey.new);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_measure);
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(animate: false));
  }

  @override
  void didUpdateWidget(RevealStrip old) {
    super.didUpdateWidget(old);
    if (old.selectedIndex != widget.selectedIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(animate: true));
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _reveal({required bool animate}) {
    if (!mounted) return;
    final target = (widget.selectedIndex == null ? null : _keys[widget.selectedIndex])?.currentContext;
    final box = target?.findRenderObject();
    // Not laid out while its route is offstage (a page under the one on top): nothing to reveal yet.
    if (target != null && box is RenderBox && box.attached && box.hasSize) {
      Scrollable.ensureVisible(
        target,
        alignment: 0.5,
        duration: animate && !MediaQuery.disableAnimationsOf(context) ? const Duration(milliseconds: 200) : Duration.zero,
      );
    }
    _measure();
  }

  void _measure() {
    if (!_scroll.hasClients || !_scroll.position.hasContentDimensions) return;
    final pos = _scroll.position;
    final more = (start: pos.pixels > pos.minScrollExtent + 1, end: pos.pixels < pos.maxScrollExtent - 1);
    if (more != _more) setState(() => _more = more);
  }

  @override
  Widget build(BuildContext context) {
    final strip = NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
        return false;
      },
      // Every entry is built (a handful), so the selected one can always be scrolled to.
      child: SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (var i = 0; i < widget.count; i++) KeyedSubtree(key: _key(i), child: widget.itemBuilder(context, i))],
        ),
      ),
    );
    // A mask, not a painted gradient: the entries themselves thin out towards an edge that has more. Always in the
    // tree (opaque when nothing is hidden), so the list keeps its scroll position when the fade comes and goes.
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (r) {
        final f = (RevealStrip.fade / r.width).clamp(0.0, 0.5);
        return LinearGradient(
          colors: [
            _more.start ? Colors.transparent : Colors.black,
            Colors.black,
            Colors.black,
            _more.end ? Colors.transparent : Colors.black,
          ],
          stops: [0, f, 1 - f, 1],
        ).createShader(r);
      },
      child: strip,
    );
  }
}
