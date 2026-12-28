import 'package:flutter/widgets.dart';

/// A page's one primary button: the full width of a phone, at most [maxWidth] on wider windows, where a
/// button stretched across the page reads as a banner.
class UWidePrimary extends StatelessWidget {
  const UWidePrimary({super.key, this.alignment = AlignmentDirectional.centerStart, required this.child});

  static const maxWidth = 360.0;

  final AlignmentGeometry alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.sizeOf(context).width <= 600) return child;
    return Align(
      alignment: alignment,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: maxWidth),
        child: SizedBox(width: double.infinity, child: child),
      ),
    );
  }
}
